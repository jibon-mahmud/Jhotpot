import Foundation
import os

/// Watches the pasteboard by polling `changeCount` on a background queue.
///
/// macOS has no pasteboard-change notification, so polling is the standard approach. Reading
/// `changeCount` is a cheap integer read; the timer runs every 0.4 s with generous leeway so the
/// system can coalesce wake-ups, keeping idle CPU near zero. Content is only read after a change.
public final class PasteboardMonitor: @unchecked Sendable {
    public typealias Handler = @Sendable (CapturedClip) -> Void

    private struct State {
        var settings = CaptureSettings()
        var isPaused = false
        var lastChangeCount: Int?
        /// Change counts produced by ClipFlow's own writes (belt and braces next to the marker type).
        /// Ordered so the oldest is dropped first when the cap is reached.
        var ownChangeCounts: [Int] = []
    }

    public let interval: TimeInterval
    private let queue = DispatchQueue(label: "dev.clipflow.pasteboard-monitor", qos: .utility)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let log = Logger(subsystem: "dev.clipflow.ClipFlow", category: "monitor")
    // Accessed only on `queue`.
    private let source: any PasteboardSource
    private let sourceApp: @Sendable () -> SourceApp?
    private let handler: Handler
    private var timer: DispatchSourceTimer?

    /// - Parameters:
    ///   - source: the pasteboard to watch. Only touched on the monitor's private queue.
    ///   - sourceApp: returns the app that was frontmost when the copy happened.
    ///   - handler: called on the monitor's queue for each new clip.
    public init(
        source: any PasteboardSource,
        interval: TimeInterval = 0.4,
        sourceApp: @escaping @Sendable () -> SourceApp?,
        handler: @escaping Handler
    ) {
        self.source = source
        self.interval = interval
        self.sourceApp = sourceApp
        self.handler = handler
    }

    deinit { timer?.cancel() }

    public func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            // Whatever is on the pasteboard at launch was copied before we started; don't capture it.
            let current = source.changeCount
            state.withLock { $0.lastChangeCount = current }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(150))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
            log.info("monitor started")
        }
    }

    public func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            log.info("monitor stopped")
        }
    }

    public func update(settings: CaptureSettings) {
        state.withLock { $0.settings = settings }
    }

    public func setPaused(_ paused: Bool) {
        state.withLock { $0.isPaused = paused }
    }

    /// Tells the monitor that ClipFlow itself produced this change count (after writing to the pasteboard).
    public func markOwnChange(_ changeCount: Int) {
        state.withLock { state in
            state.ownChangeCounts.append(changeCount)
            if state.ownChangeCounts.count > 32 { state.ownChangeCounts.removeFirst(state.ownChangeCounts.count - 32) }
        }
    }

    /// Runs one check synchronously and returns the decision (nil when nothing changed). For tests.
    @discardableResult
    public func pollNow() -> CaptureDecision? {
        queue.sync { poll() }
    }

    @discardableResult
    private func poll() -> CaptureDecision? {
        let changeCount = source.changeCount
        let snapshot = state.withLock { state -> (State, Bool) in
            let changed = state.lastChangeCount != changeCount
            state.lastChangeCount = changeCount
            return (state, changed)
        }
        guard snapshot.1 else { return nil }
        let current = snapshot.0

        // Paused: advance the change count without reading anything, so resuming doesn't capture old content.
        if current.isPaused { return .skip(.paused) }
        if current.ownChangeCounts.contains(changeCount) { return .skip(.ownWrite) }

        let decision = ClipCapturer.decide(pasteboard: source, source: sourceApp(), settings: current.settings)
        switch decision {
        case .capture(let clip):
            log.debug("captured kind=\(clip.kind.rawValue, privacy: .public) bytes=\(clip.byteCount, privacy: .public)")
            handler(clip)
        case .skip(let reason):
            log.debug("skipped reason=\(reason.rawValue, privacy: .public)")
        }
        return decision
    }
}
