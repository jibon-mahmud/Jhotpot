import AppKit
import ClipFlowCore
import Combine
import os

/// Owns the in-memory history and keeps it in sync with the pasteboard monitor and the encrypted store.
/// All UI reads `items` from here; nothing else touches the store.
@MainActor
final class HistoryController: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var isLoaded = false
    /// Set when the encrypted store is unavailable; history then lives in memory only.
    @Published private(set) var storageProblem: String?

    private let settings: AppSettings
    private let frontmost: FrontmostAppTracker
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "history")
    private var history = ClipHistory()
    private(set) var store: EncryptedStore?
    private(set) var monitor: PasteboardMonitor?
    private var cancellables: Set<AnyCancellable> = []
    private var sensitiveTimer: Timer?
    /// Store operations run strictly in order (save before delete, etc.).
    private var persistence: Task<Void, Never>?

    init(settings: AppSettings, frontmost: FrontmostAppTracker) {
        self.settings = settings
        self.frontmost = frontmost
    }

    func start() async {
        if let store = await openStore() {
            self.store = store
            history = ClipHistory(items: await store.loadAll())
        } else {
            storageProblem = String(localized: "History could not be opened (for example, the Keychain was locked), so new items are kept in memory until it can be opened.")
        }
        applyRetention()
        publish()
        isLoaded = true

        let latest = frontmost.latestSource
        let monitor = PasteboardMonitor(
            source: SystemPasteboardSource(),
            sourceApp: { latest.withLock { $0 } },
            handler: { [weak self] clip in
                Task { @MainActor in self?.ingest(clip) }
            }
        )
        self.monitor = monitor
        pushSettings()
        settings.objectWillChange
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.pushSettings() }
            .store(in: &cancellables)
        monitor.start()
    }

    /// Opens the encrypted store off the main thread (the Keychain may show an access prompt).
    private func openStore() async -> EncryptedStore? {
        do {
            return try await Task.detached(priority: .userInitiated) {
                try EncryptedStore(keyProvider: KeychainKeyProvider())
            }.value
        } catch {
            log.error("store unavailable: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }

    /// If the store could not be opened at launch (e.g. the Keychain was locked), try again, then merge
    /// what was captured in memory meanwhile with what is on disk. Returns true when the store just opened.
    @discardableResult
    func retryStoreIfNeeded() async -> Bool {
        guard store == nil, isLoaded, let store = await openStore() else { return false }
        self.store = store
        let inMemory = history.items
        var merged = ClipHistory(items: await store.loadAll())
        for item in inMemory where !merged.items.contains(where: { $0.contentHash == item.contentHash && $0.kind == item.kind }) {
            merged.insert(item)
            persist { try await $0.save(item) }
        }
        history = merged
        storageProblem = nil
        applyRetention()
        publish()
        log.info("store opened after retry")
        return true
    }

    // MARK: Capture

    /// Adds a clip that did not come from the pasteboard (e.g. a new screenshot file). Returns the item.
    @discardableResult
    func add(_ clip: CapturedClip) -> ClipItem {
        ingest(clip)
    }

    @discardableResult
    private func ingest(_ clip: CapturedClip) -> ClipItem {
        let result = history.upsert(clip)
        switch result {
        case .inserted(let item):
            persist { try await $0.save(item, imageData: clip.imageData) }
        case .updated(let item):
            persist { try await $0.save(item) }
        }
        applyRetention()
        publish()
        return result.item
    }

    // MARK: Actions used by the panel and menus

    func item(id: UUID) -> ClipItem? { history.item(id: id) }

    /// Marks an item as just used (after pasting or copying it) and moves it to the top.
    func markUsed(id: UUID) {
        guard let item = history.touch(id: id) else { return }
        persist { try await $0.saveMetadata(item.metadata) }
        publish()
    }

    func setPinned(id: UUID, _ pinned: Bool) {
        guard let item = history.setPinned(id: id, pinned) else { return }
        persist { try await $0.saveMetadata(item.metadata) }
        if !pinned { applyRetention() }
        publish()
    }

    func delete(id: UUID) {
        guard history.remove(id: id) != nil else { return }
        persist { try await $0.delete(id: id) }
        publish()
    }

    /// Bulk delete: removes the items, then their encrypted files, in one step.
    func delete(ids: Set<UUID>) {
        let removed = history.remove(ids: ids)
        guard !removed.isEmpty else { return }
        let removedIDs = removed.map(\.id)
        persist { await $0.delete(ids: removedIDs) }
        publish()
        log.info("bulk deleted count=\(removed.count, privacy: .public)")
    }

    func clearAll(keepPinned: Bool) {
        let removed = history.removeAll(keepPinned: keepPinned)
        if keepPinned {
            let ids = removed.map(\.id)
            persist { await $0.delete(ids: ids) }
        } else {
            persist { try await $0.deleteAll() }
        }
        ThumbnailCache.shared.removeAll()
        publish()
        log.info("cleared count=\(removed.count, privacy: .public)")
    }

    /// Decrypts an image blob on demand.
    func imageData(for id: UUID) async -> Data? {
        guard let store else { return nil }
        return try? await store.loadImageData(id: id)
    }

    /// Waits for pending writes (used before quitting).
    func flush() async {
        await persistence?.value
    }

    #if DEBUG || CLIPFLOW_BENCHMARK
    /// Debug snapshots only: show sample items without touching the store or the pasteboard.
    func debugInject(_ items: [ClipItem]) {
        history = ClipHistory(items: items)
        isLoaded = true
        publish()
    }
    #endif

    // MARK: Internals

    private func pushSettings() {
        monitor?.update(settings: settings.captureSettings)
        monitor?.setPaused(settings.isPaused)
        applyRetention()
        publish()
    }

    private func applyRetention() {
        let removed = history.enforce(settings.retentionPolicy)
        if settings.autoDeleteSensitive {
            let expired = history.expireSensitive(after: TimeInterval(settings.sensitiveDeleteSeconds))
            deleteFromStore(removed + expired)
        } else {
            deleteFromStore(removed)
        }
        scheduleSensitiveExpiry()
    }

    private func deleteFromStore(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        let ids = items.map(\.id)
        persist { await $0.delete(ids: ids) }
    }

    private func scheduleSensitiveExpiry() {
        sensitiveTimer?.invalidate()
        sensitiveTimer = nil
        guard settings.autoDeleteSensitive,
              let next = history.nextSensitiveExpiry(after: TimeInterval(settings.sensitiveDeleteSeconds)) else { return }
        let timer = Timer(fire: max(next, .now.addingTimeInterval(0.5)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyRetention()
                self?.publish()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        sensitiveTimer = timer
    }

    /// Publishes the current list. (No deep equality check: comparing every item's full content
    /// on each change would cost more than letting SwiftUI diff by ID.)
    private func publish() {
        items = history.items
    }

    private func persist(_ operation: @escaping @Sendable (EncryptedStore) async throws -> Void) {
        guard let store else { return }
        let previous = persistence
        let log = self.log
        persistence = Task {
            await previous?.value
            do {
                try await operation(store)
            } catch {
                log.error("store write failed: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
    }
}
