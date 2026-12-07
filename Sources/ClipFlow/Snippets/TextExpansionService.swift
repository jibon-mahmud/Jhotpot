import AppKit
import Carbon.HIToolbox
import ClipFlowCore
import Combine
import os

/// Opt-in text expansion: typing a snippet's abbreviation (e.g. ";mail") anywhere replaces it with the
/// snippet. Off by default.
///
/// Privacy design:
/// - A *listen-only* event tap (it can observe keystrokes, never change or block them). macOS requires
///   the Input Monitoring permission for it.
/// - Typed characters live only in `ExpansionEngine`'s 48-character in-memory buffer. They are never
///   written to disk or logged, and the buffer is cleared on Return/Tab/Esc, clicks, app switches and shortcuts.
/// - Nothing is observed while secure input is on (password fields): the buffer is cleared and ignored.
/// - Replacing the abbreviation posts Backspace + Cmd+V, which needs Accessibility (same as auto-paste).
@MainActor
final class TextExpansionService: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var inputMonitoringGranted = CGPreflightListenEventAccess()

    private let settings: AppSettings
    private let snippets: SnippetStore
    private let pasteService: PasteService
    private let history: HistoryController
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "expansion")
    private var engine = ExpansionEngine()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var appObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var isExpanding = false
    /// The running service, reached from the C tap callback (there is only ever one).
    fileprivate static weak var active: TextExpansionService?

    init(settings: AppSettings, snippets: SnippetStore, pasteService: PasteService, history: HistoryController) {
        self.settings = settings
        self.snippets = snippets
        self.pasteService = pasteService
        self.history = history
    }

    /// Starts watching settings; runs the tap only while the feature is on and permitted.
    func start() {
        snippets.$snippets
            .sink { [weak self] list in self?.engine.update(snippets: list) }
            .store(in: &cancellables)
        settings.objectWillChange
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)
        reconcile()
    }

    var isEnabledInSettings: Bool { settings.snippetsEnabled && settings.textExpansionEnabled }

    /// Shows the system prompt (first time) and opens Privacy & Security › Input Monitoring.
    func requestInputMonitoring() {
        if !CGRequestListenEventAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
        refreshPermission()
    }

    func refreshPermission() {
        inputMonitoringGranted = CGPreflightListenEventAccess()
        reconcile()
    }

    func reconcile() {
        inputMonitoringGranted = CGPreflightListenEventAccess()
        if isEnabledInSettings && inputMonitoringGranted {
            startTap()
        } else {
            stopTap()
        }
    }

    /// Clears the typed-characters buffer (screen locked, sleep, user switch).
    func resetBuffer() {
        engine.reset()
    }

    /// Re-creates the event tap (macOS can silently invalidate taps across sleep).
    func restart() {
        stopTap()
        reconcile()
    }

    // MARK: Event tap

    private func startTap() {
        guard tap == nil else { return }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        Self.active = self
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: textExpansionTapCallback, userInfo: nil
        ) else {
            log.error("event tap could not be created")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source

        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.engine.handle(.appSwitched, secureInputActive: false) }
        }
        isRunning = true
        log.info("text expansion on")
    }

    private func stopTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        runLoopSource = nil
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        appObserver = nil
        engine.reset()
        isRunning = false
        log.info("text expansion off")
    }

    /// The parts of an observed event that expansion needs (plain values, safe to hand to the main actor).
    struct ObservedEvent: Sendable {
        var type: CGEventType
        var keyCode: UInt16
        var characters: String?
        var hasCommandOrControl: Bool
        var isSynthetic: Bool

        init(type: CGEventType, event: CGEvent) {
            self.type = type
            keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            hasCommandOrControl = event.flags.contains(.maskCommand) || event.flags.contains(.maskControl)
            isSynthetic = event.getIntegerValueField(.eventSourceUserData) == PasteService.syntheticEventMarker
            characters = type == .keyDown ? TextExpansionService.characters(of: event) : nil
        }
    }

    /// Called on the main run loop for every observed event.
    fileprivate func handle(_ event: ObservedEvent) {
        let type = event.type
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            engine.reset()
            return
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            _ = engine.handle(.mouseDown, secureInputActive: false)
            return
        case .keyDown:
            break
        default:
            return
        }
        // Ignore our own synthetic keystrokes (Backspace / Cmd+V) and anything while expanding.
        if isExpanding || event.isSynthetic { return }
        guard engine.hasAbbreviations else { return }

        let key = ExpansionEngine.Key(
            characters: event.characters,
            keyCode: event.keyCode,
            hasCommandOrControl: event.hasCommandOrControl
        )
        guard let match = engine.handle(.key(key), secureInputActive: IsSecureEventInputEnabled()) else { return }
        guard let snippet = snippets.snippet(id: match.snippetID) else { return }
        expand(snippet, deleting: match.deleteCount)
    }

    nonisolated static func characters(of event: CGEvent) -> String? {
        var length = 0
        var buffer = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: buffer.count, actualStringLength: &length, unicodeString: &buffer)
        guard length > 0 else { return nil }
        return String(utf16CodeUnits: buffer, count: length)
    }

    // MARK: Expansion

    /// Deletes the typed abbreviation, pastes the snippet, then restores the previous clipboard.
    private func expand(_ snippet: Snippet, deleting count: Int) {
        guard pasteService.isTrusted else {
            Toast.show(String(localized: "Text expansion needs the Accessibility permission to type the snippet."),
                       symbol: "exclamationmark.triangle", duration: 3, essential: true)
            return
        }
        isExpanding = true
        Task {
            defer { isExpanding = false }
            // Let the abbreviation's last keystroke reach the app first.
            try? await Task.sleep(for: .milliseconds(30))
            let previous = pasteService.snapshotPasteboard()
            pasteService.postBackspaces(count)

            let pasteboard = NSPasteboard.general
            let item = NSPasteboardItem()
            item.setString(snippet.content, forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.ownMarker))
            item.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.transient))
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            history.monitor?.markOwnChange(pasteboard.changeCount)

            try? await Task.sleep(for: .milliseconds(40))
            pasteService.postCommandV()
            // Restore what the user had copied; the expansion should not clobber their clipboard.
            try? await Task.sleep(for: .milliseconds(500))
            if let changeCount = pasteService.restore(previous) { history.monitor?.markOwnChange(changeCount) }
            log.info("expanded")
        }
    }
}

/// C callback for the event tap. The tap's run loop source is on the main run loop.
private func textExpansionTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    let observed = TextExpansionService.ObservedEvent(type: type, event: event)
    MainActor.assumeIsolated {
        TextExpansionService.active?.handle(observed)
    }
    return Unmanaged.passUnretained(event)
}
