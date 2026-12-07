import AppKit
import ClipFlowCore
import Combine

enum PanelFilter: String, CaseIterable, Identifiable {
    case all, text, links, images, files, pinned, snippets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .text: String(localized: "Text")
        case .links: String(localized: "Links")
        case .images: String(localized: "Images")
        case .files: String(localized: "Files")
        case .pinned: String(localized: "Pinned")
        case .snippets: String(localized: "Snippets")
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .text: "text.alignleft"
        case .links: "link"
        case .images: "photo"
        case .files: "doc"
        case .pinned: "pin"
        case .snippets: "text.badge.plus"
        }
    }

    func includes(_ item: ClipItem) -> Bool {
        switch self {
        case .all: true
        case .text: item.kind == .text
        case .links: item.kind == .link
        case .images: item.kind == .image
        case .files: item.kind == .file
        case .pinned: item.metadata.isPinned
        case .snippets: false // snippets are listed from the SnippetStore, not the history
        }
    }
}

enum ActivationMode: Sendable {
    /// Put on the pasteboard, then paste into the previous app.
    case paste
    /// Same, but plain text only (no RTF/HTML, URLs as text).
    case pastePlainText
    /// Only put on the pasteboard; do not paste.
    case copyOnly
}

/// State and keyboard-driven behavior of the clipboard panel. Views render it; the controller acts on it.
@MainActor
final class PanelViewModel: ObservableObject {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            recompute(resetSelection: true)
            announceResultCount()
        }
    }
    @Published var filter: PanelFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            if filter == .snippets { exitSelectMode() } // snippets are managed in Settings
            recompute(resetSelection: true)
        }
    }

    /// Pinned overlay (⌥P): the panel floats over other apps and stays open after pasting.
    /// Session-only: every launch starts unpinned.
    @Published private(set) var isPinnedOverlay = false
    var onPinnedOverlayChanged: ((Bool) -> Void)?

    func togglePinnedOverlay() {
        isPinnedOverlay.toggle()
        onPinnedOverlayChanged?(isPinnedOverlay)
    }

    /// The pinned panel is collapsed into the floating bubble.
    @Published var isMinimized = false
    var onRequestMinimize: (() -> Void)?

    var onRequestCloseCompletely: (() -> Void)?

    /// ⌥M / minimize button (pinned or not).
    func requestMinimize() {
        onRequestMinimize?()
    }

    /// × button: closes the panel completely (no bubble).
    func requestCloseCompletely() {
        onRequestCloseCompletely?()
    }

    /// Moves keyboard focus to the search field.
    func requestSearchFocus() {
        focusRequest += 1
    }

    // MARK: Bulk selection state
    /// Select mode: rows show checkboxes and clicks check them instead of pasting.
    @Published private(set) var isSelecting = false
    /// Checked items (always a subset of the visible results).
    @Published private(set) var checked: Set<UUID> = []
    /// The bulk bar is asking "Delete N items permanently?".
    @Published private(set) var isConfirmingBulkDelete = false
    @Published private(set) var results: [ClipItem] = []
    @Published private(set) var selectedID: UUID?
    @Published var isPreviewExpanded = false
    /// Incremented to ask the search field to take focus.
    @Published private(set) var focusRequest = 0
    /// Set when the keyboard moved the selection, so the list scrolls to it.
    @Published private(set) var scrollTarget: UUID?

    let history: HistoryController
    let settings: AppSettings
    let shortcuts = ShortcutStore.shared
    private var index = SearchIndex()
    private var cancellables: Set<AnyCancellable> = []
    private var lastKeyboardMove = Date.distantPast
    private var announcement: Task<Void, Never>?

    /// Wired by the panel controller.
    var onActivate: ((ClipItem, ActivationMode) -> Void)?
    var onRequestClose: (() -> Void)?
    var onRequestClearAll: (() -> Void)?
    var onRequestSettings: (() -> Void)?
    var onRequestSnippetSettings: (() -> Void)?

    let snippets: SnippetStore
    /// Snippets currently shown (Snippets filter), by the ID of their list row.
    private(set) var snippetRows: [UUID: Snippet] = [:]

    init(history: HistoryController, settings: AppSettings, snippets: SnippetStore) {
        self.history = history
        self.settings = settings
        self.snippets = snippets
        snippets.$snippets
            .dropFirst()
            .sink { [weak self] list in
                guard let self, filter == .snippets else { return }
                recompute(resetSelection: false, snippets: list)
            }
            .store(in: &cancellables)
        history.$items
            .sink { [weak self] items in
                guard let self else { return }
                index.update(with: items)
                recompute(resetSelection: false, items: items)
            }
            .store(in: &cancellables)
        settings.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if !availableFilters.contains(filter) { filter = .all }
                recompute(resetSelection: false)
            }
            .store(in: &cancellables)
    }

    var searchQuery: SearchQuery { SearchQuery(query) }

    var selectedItem: ClipItem? {
        guard let selectedID else { return nil }
        return results.first { $0.id == selectedID }
    }

    var selectedIndex: Int? {
        guard let selectedID else { return nil }
        return results.firstIndex { $0.id == selectedID }
    }

    var availableFilters: [PanelFilter] {
        PanelFilter.allCases.filter { filter in
            switch filter {
            case .pinned: settings.pinnedEnabled
            case .snippets: settings.snippetsEnabled
            default: true
            }
        }
    }

    var hasAnyHistory: Bool { !history.items.isEmpty }

    func snippet(forRow id: UUID) -> Snippet? { snippetRows[id] }

    /// Saves a copied text or link as a snippet.
    func saveAsSnippet(_ item: ClipItem) {
        guard settings.snippetsEnabled, let text = item.content.plainText ?? item.content.url else { return }
        snippets.add(Snippet.from(text: text))
        Toast.show(String(localized: "Saved as snippet"), symbol: "text.badge.plus")
    }

    // MARK: Lifecycle

    func prepareForShow() {
        exitSelectMode()
        query = ""
        filter = .all
        isPreviewExpanded = false
        recompute(resetSelection: true)
        focusRequest += 1
    }

    // MARK: Selection

    func select(_ id: UUID?, scroll: Bool = false) {
        selectedID = id
        if scroll { scrollTarget = id }
    }

    /// Mouse hover selects, except right after keyboard navigation (rows scrolling under a resting
    /// pointer must not steal the selection).
    func hoverSelect(_ id: UUID) {
        guard Date().timeIntervalSince(lastKeyboardMove) > 0.4, selectedID != id else { return }
        selectedID = id
    }

    func move(by offset: Int) {
        guard !results.isEmpty else { return }
        let current = selectedIndex ?? (offset > 0 ? -1 : results.count)
        let next = min(max(current + offset, 0), results.count - 1)
        lastKeyboardMove = Date()
        select(results[next].id, scroll: true)
        announceSelection()
    }

    func selectFirst() {
        guard let first = results.first else { return }
        lastKeyboardMove = Date()
        select(first.id, scroll: true)
        announceSelection()
    }

    func selectLast() {
        guard let last = results.last else { return }
        lastKeyboardMove = Date()
        select(last.id, scroll: true)
        announceSelection()
    }

    // MARK: VoiceOver

    /// Keyboard focus stays in the search field while ↑↓ move the selection, so VoiceOver would not
    /// otherwise notice the change. Speak the newly selected item.
    private func announceSelection() {
        guard DisplayAccessibility.voiceOverRunning, let item = selectedItem, let index = selectedIndex else { return }
        let text: String
        if let snippet = snippetRows[item.id] {
            text = String(localized: "Snippet \(snippet.title)")
        } else if settings.maskPreviews {
            text = item.kind.spokenName
        } else {
            text = "\(item.kind.spokenName), \(ClipItem.singleLine(item.previewLine, limit: 120))"
        }
        AccessibilityAnnouncer.announce(String(localized: "\(text), \(index + 1) of \(results.count)"))
    }

    /// After typing pauses, say how many items match.
    private func announceResultCount() {
        guard DisplayAccessibility.voiceOverRunning else { return }
        announcement?.cancel()
        announcement = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            let count = results.count
            AccessibilityAnnouncer.announce(
                count == 0 ? String(localized: "No results") : String(localized: "\(count) result(s)"),
                priority: .medium
            )
        }
    }

    func cycleFilter(forward: Bool) {
        let filters = availableFilters
        guard let current = filters.firstIndex(of: filter) else { filter = .all; return }
        let next = (current + (forward ? 1 : -1) + filters.count) % filters.count
        filter = filters[next]
    }

    // MARK: Actions

    func activateSelected(_ mode: ActivationMode) {
        guard let item = selectedItem else { return }
        onActivate?(item, mode)
    }

    func activate(_ item: ClipItem, _ mode: ActivationMode) {
        onActivate?(item, mode)
    }

    /// Cmd+1…9: the n-th visible item (0-based).
    func activate(number: Int, _ mode: ActivationMode) {
        guard settings.quickPasteNumbers, results.indices.contains(number) else { return }
        onActivate?(results[number], mode)
    }

    func togglePin(_ item: ClipItem? = nil) {
        guard settings.pinnedEnabled, let item = item ?? selectedItem, snippetRows[item.id] == nil else { return }
        let pinned = !item.metadata.isPinned
        history.setPinned(id: item.id, pinned)
        AccessibilityAnnouncer.announce(pinned ? String(localized: "Pinned") : String(localized: "Unpinned"))
    }

    func delete(_ item: ClipItem? = nil) {
        guard let item = item ?? selectedItem else { return }
        // Snippets are deliberately managed in Settings, so a stray Delete key can't remove one.
        guard snippetRows[item.id] == nil else { NSSound.beep(); return }
        let position = results.firstIndex { $0.id == item.id } ?? 0
        history.delete(id: item.id)
        // Keep the selection at the same position.
        if !results.isEmpty {
            select(results[min(position, results.count - 1)].id, scroll: true)
        }
        AccessibilityAnnouncer.announce(String(localized: "Item deleted"))
    }

    func togglePreviewExpanded() {
        guard selectedItem != nil else { return }
        isPreviewExpanded.toggle()
    }

    // MARK: Filtering

    private func recompute(resetSelection: Bool, items: [ClipItem]? = nil, snippets list: [Snippet]? = nil) {
        if filter == .snippets {
            let rows = (list ?? snippets.snippets).map { ($0, Self.row(for: $0)) }
            snippetRows = Dictionary(uniqueKeysWithValues: rows.map { ($0.1.id, $0.0) })
            let query = searchQuery
            results = rows.filter { snippet, _ in
                query.isEmpty || SearchEngine.matches(haystack: SearchEngine.fold(
                    [snippet.title, snippet.content, snippet.abbreviation ?? "", snippet.folder ?? ""].joined(separator: "\n")
                ), query: query)
            }.map(\.1)
        } else {
            snippetRows = [:]
            let all = items ?? history.items
            let filtered = all.filter(filter.includes)
            results = index.filter(filtered, query: searchQuery)
        }
        if resetSelection || selectedID.map({ id in !results.contains { $0.id == id } }) ?? true {
            selectedID = results.first?.id
            scrollTarget = selectedID
        }
        // Only what is visible can be checked, so a bulk delete never touches hidden items.
        if !checked.isEmpty {
            let visible = Set(results.map(\.id))
            let pruned = checked.intersection(visible)
            if pruned != checked { checked = pruned }
        }
        if checked.isEmpty { isConfirmingBulkDelete = false }
    }

    // MARK: Bulk select and delete

    var canSelect: Bool { filter != .snippets && !results.isEmpty }
    var checkedCount: Int { checked.count }
    var checkedPinnedCount: Int { results.filter { checked.contains($0.id) && $0.metadata.isPinned }.count }
    var allVisibleChecked: Bool { !results.isEmpty && checked.count == results.count }

    func enterSelectMode(checking id: UUID? = nil) {
        guard canSelect else { return }
        if !isSelecting {
            isSelecting = true
            isPreviewExpanded = false
            AccessibilityAnnouncer.announce(String(localized: "Select mode. Space checks an item. Escape to finish."))
        }
        if let id { checked.insert(id) }
    }

    func exitSelectMode() {
        isSelecting = false
        isConfirmingBulkDelete = false
        if !checked.isEmpty { checked = [] }
    }

    func toggleCheck(_ id: UUID? = nil) {
        guard let id = id ?? selectedID, canSelect else { return }
        enterSelectMode()
        if checked.contains(id) { checked.remove(id) } else { checked.insert(id) }
        isConfirmingBulkDelete = false
        if DisplayAccessibility.voiceOverRunning {
            AccessibilityAnnouncer.announce(checked.contains(id)
                ? String(localized: "Checked, \(checked.count) selected")
                : String(localized: "Unchecked, \(checked.count) selected"))
        }
    }

    func isChecked(_ id: UUID) -> Bool { checked.contains(id) }

    func checkAllVisible() {
        guard canSelect else { return }
        enterSelectMode()
        checked = Set(results.map(\.id))
        isConfirmingBulkDelete = false
        AccessibilityAnnouncer.announce(String(localized: "\(checked.count) selected"))
    }

    func uncheckAll() {
        checked = []
        isConfirmingBulkDelete = false
    }

    /// ⇧↑ / ⇧↓: extend the checked range like in Finder.
    func extendSelection(by offset: Int) {
        guard canSelect, let current = selectedID else { return }
        enterSelectMode(checking: current)
        move(by: offset)
        if let next = selectedID { checked.insert(next) }
        isConfirmingBulkDelete = false
    }

    /// First step: the bulk bar asks for confirmation.
    func requestBulkDelete() {
        guard isSelecting, !checked.isEmpty else { NSSound.beep(); return }
        isConfirmingBulkDelete = true
        AccessibilityAnnouncer.announce(String(localized: "Delete \(checked.count) item(s) permanently? Press Return to delete or Escape to cancel."))
    }

    func cancelBulkDelete() {
        isConfirmingBulkDelete = false
    }

    /// Second step: deletes the checked items (pinned ones included, since the user chose them).
    func confirmBulkDelete() {
        guard isConfirmingBulkDelete, !checked.isEmpty else { return }
        let ids = checked
        let firstIndex = results.firstIndex { ids.contains($0.id) } ?? 0
        history.delete(ids: ids)
        exitSelectMode()
        if !results.isEmpty {
            select(results[min(firstIndex, results.count - 1)].id, scroll: true)
        }
        AccessibilityAnnouncer.announce(String(localized: "\(ids.count) item(s) deleted"))
    }

    /// A snippet shown as a pasteable text row. Its ID is the snippet's ID.
    private static func row(for snippet: Snippet) -> ClipItem {
        let metadata = ClipMetadata(id: snippet.id, kind: .text, createdAt: snippet.createdAt, lastUsedAt: snippet.updatedAt,
                                    source: nil, byteCount: snippet.content.utf8.count)
        return ClipItem(metadata: metadata, content: ClipContent(plainText: snippet.content), contentHash: "snippet-\(snippet.id)")
    }
}
