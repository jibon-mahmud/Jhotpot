import AppKit
import ClipFlowCore
import os

/// The user's snippets, kept in their chosen order and saved encrypted (debounced) in the same store
/// as the history.
@MainActor
final class SnippetStore: ObservableObject {
    @Published private(set) var snippets: [Snippet] = []
    @Published private(set) var isLoaded = false

    private var store: EncryptedStore?
    private var saveTask: Task<Void, Never>?
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "snippets")

    func attach(_ store: EncryptedStore?) async {
        self.store = store
        if let store {
            snippets = await store.loadSnippets()
        }
        isLoaded = true
        log.info("snippets loaded count=\(self.snippets.count, privacy: .public)")
    }

    func snippet(id: UUID) -> Snippet? { snippets.first { $0.id == id } }

    var folders: [String] {
        Array(Set(snippets.compactMap(\.trimmedFolder))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: Editing

    @discardableResult
    func add(_ snippet: Snippet) -> Snippet {
        snippets.append(snippet)
        scheduleSave()
        return snippet
    }

    @discardableResult
    func addNew(folder: String? = nil) -> Snippet {
        add(Snippet(title: String(localized: "New snippet"), content: "", folder: folder))
    }

    func update(_ id: UUID, _ change: (inout Snippet) -> Void) {
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        var snippet = snippets[index]
        change(&snippet)
        snippet.updatedAt = .now
        snippets[index] = snippet
        scheduleSave()
    }

    func delete(_ id: UUID) {
        snippets.removeAll { $0.id == id }
        scheduleSave()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var copy = snippets
        let moving = source.map { copy[$0] }
        for index in source.sorted(by: >) { copy.remove(at: index) }
        let adjusted = destination - source.filter { $0 < destination }.count
        copy.insert(contentsOf: moving, at: min(max(adjusted, 0), copy.count))
        snippets = copy
        scheduleSave()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard snippets.indices.contains(target) else { return }
        snippets.swapAt(index, target)
        scheduleSave()
    }

    /// Another snippet already uses this abbreviation (case-insensitive)?
    func abbreviationConflict(_ abbreviation: String, excluding id: UUID) -> Snippet? {
        let key = abbreviation.lowercased()
        return snippets.first { $0.id != id && $0.validAbbreviation?.lowercased() == key }
    }

    func importSnippets(_ imported: [Snippet]) -> SnippetIO.MergeResult {
        let result = SnippetIO.merge(existing: snippets, imported: imported)
        snippets = result.snippets
        scheduleSave()
        return result
    }

    // MARK: Persistence

    /// Writes at most every half second while typing in the editor; flushed on quit.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    func saveNow() async {
        guard let store else { return }
        do {
            try await store.saveSnippets(snippets)
        } catch {
            log.error("snippet save failed")
        }
    }
}
