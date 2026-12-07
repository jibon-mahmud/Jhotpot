import Foundation

/// A saved text block that can be pasted from the panel or expanded by typing its abbreviation.
public struct Snippet: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var content: String
    /// Optional grouping, e.g. "Email".
    public var folder: String?
    /// Optional trigger such as ";mail". No whitespace, at least 2 characters.
    public var abbreviation: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), title: String, content: String, folder: String? = nil,
        abbreviation: String? = nil, createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.folder = folder
        self.abbreviation = abbreviation
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Builds a snippet from copied text, titled with its first line.
    public static func from(text: String, now: Date = .now) -> Snippet {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        var title = firstLine.trimmingCharacters(in: .whitespaces)
        if title.count > 40 { title = String(title.prefix(40)) + "…" }
        if title.isEmpty { title = String(localized: "Untitled snippet") }
        return Snippet(title: title, content: text, createdAt: now, updatedAt: now)
    }

    public var trimmedFolder: String? {
        let value = folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty ?? true) ? nil : value
    }

    /// The abbreviation if it is valid for text expansion.
    public var validAbbreviation: String? {
        guard let abbreviation, Snippet.isValidAbbreviation(abbreviation) else { return nil }
        return abbreviation
    }

    public static func isValidAbbreviation(_ value: String) -> Bool {
        value.count >= 2 && value.count <= 32 && !value.contains(where: { $0.isWhitespace || $0.isNewline })
    }
}

/// JSON import and export of snippets (never includes clipboard history).
public enum SnippetIO {
    private struct File: Codable {
        var format = "ClipFlow Snippets"
        var version = 1
        var snippets: [Snippet]
    }

    public enum ImportError: Error, Equatable {
        case notASnippetFile
    }

    public static func exportJSON(_ snippets: [Snippet]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(File(snippets: snippets))
    }

    public static func importJSON(_ data: Data) throws -> [Snippet] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file = try? decoder.decode(File.self, from: data) { return file.snippets }
        if let list = try? decoder.decode([Snippet].self, from: data) { return list }
        throw ImportError.notASnippetFile
    }

    public struct MergeResult: Equatable, Sendable {
        public var snippets: [Snippet]
        public var added: Int
        public var skippedDuplicates: Int
        /// Imported snippets whose abbreviation was already taken (their abbreviation was cleared).
        public var clearedAbbreviations: Int
    }

    /// Appends imported snippets. Exact duplicates (same title and content) are skipped; imported
    /// items always get fresh IDs; abbreviation clashes keep the existing snippet's abbreviation.
    public static func merge(existing: [Snippet], imported: [Snippet], now: Date = .now) -> MergeResult {
        var result = existing
        var added = 0, skipped = 0, cleared = 0
        var signatures = Set(existing.map { $0.title + "\u{0}" + $0.content })
        var abbreviations = Set(existing.compactMap { $0.validAbbreviation?.lowercased() })
        for var snippet in imported {
            let signature = snippet.title + "\u{0}" + snippet.content
            guard signatures.insert(signature).inserted else { skipped += 1; continue }
            snippet.id = UUID()
            snippet.updatedAt = now
            if let abbreviation = snippet.abbreviation {
                if !Snippet.isValidAbbreviation(abbreviation) || !abbreviations.insert(abbreviation.lowercased()).inserted {
                    snippet.abbreviation = nil
                    cleared += 1
                }
            }
            result.append(snippet)
            added += 1
        }
        return MergeResult(snippets: result, added: added, skippedDuplicates: skipped, clearedAbbreviations: cleared)
    }
}

/// Decides when a typed abbreviation should expand. Pure logic: the app feeds it keyboard events
/// from a listen-only event tap; the typed characters exist only in this small in-memory buffer.
///
/// Reset rules: the buffer is cleared on Return, Tab, Esc, arrow and navigation keys, any
/// Command/Control shortcut, mouse clicks, switching apps, and whenever secure input is active.
public struct ExpansionEngine: Sendable {
    public struct Key: Sendable {
        public var characters: String?
        public var keyCode: UInt16
        public var hasCommandOrControl: Bool

        public init(characters: String?, keyCode: UInt16, hasCommandOrControl: Bool = false) {
            self.characters = characters
            self.keyCode = keyCode
            self.hasCommandOrControl = hasCommandOrControl
        }
    }

    public enum Event: Sendable {
        case key(Key)
        case mouseDown
        case appSwitched
    }

    public struct Match: Equatable, Sendable {
        public var snippetID: UUID
        public var abbreviation: String
        /// How many characters to delete (the typed abbreviation).
        public var deleteCount: Int
    }

    /// Maximum characters kept. Only long enough to hold the longest abbreviation.
    public static let capacity = 48

    // Virtual key codes (Carbon kVK_*), duplicated here so the core has no Carbon dependency.
    static let returnKey: UInt16 = 36, tab: UInt16 = 48, escape: UInt16 = 53, delete: UInt16 = 51
    static let forwardDelete: UInt16 = 117, keypadEnter: UInt16 = 76
    static let navigation: Set<UInt16> = [123, 124, 125, 126, 115, 119, 116, 121] // arrows, home, end, page up/down

    public private(set) var buffer = ""
    private var abbreviations: [(text: String, id: UUID)] = []

    public init(snippets: [Snippet] = []) {
        update(snippets: snippets)
    }

    /// Longest abbreviations first, so ";mailx" wins over ";mail".
    public mutating func update(snippets: [Snippet]) {
        abbreviations = snippets.compactMap { snippet in snippet.validAbbreviation.map { ($0, snippet.id) } }
            .sorted { $0.text.count > $1.text.count }
    }

    public var hasAbbreviations: Bool { !abbreviations.isEmpty }

    public mutating func reset() {
        buffer = ""
    }

    public mutating func handle(_ event: Event, secureInputActive: Bool) -> Match? {
        // Never keep anything typed into a password field.
        if secureInputActive { reset(); return nil }

        switch event {
        case .mouseDown, .appSwitched:
            reset()
            return nil
        case .key(let key):
            if key.hasCommandOrControl { reset(); return nil }
            switch key.keyCode {
            case Self.returnKey, Self.keypadEnter, Self.tab, Self.escape, Self.forwardDelete:
                reset()
                return nil
            case Self.delete:
                if !buffer.isEmpty { buffer.removeLast() }
                return nil
            case let code where Self.navigation.contains(code):
                reset()
                return nil
            default:
                break
            }
            guard let characters = key.characters, !characters.isEmpty else { return nil }
            if characters.contains(where: { $0.isNewline || $0 == "\t" }) { reset(); return nil }
            buffer.append(characters)
            if buffer.count > Self.capacity { buffer.removeFirst(buffer.count - Self.capacity) }
            return matchSuffix()
        }
    }

    private mutating func matchSuffix() -> Match? {
        for (text, id) in abbreviations where buffer.hasSuffix(text) {
            // Only expand at a word boundary: the abbreviation starts the buffer or follows
            // a non-alphanumeric character. "x;mail" inside a word does not expand.
            let start = buffer.index(buffer.endIndex, offsetBy: -text.count)
            if start > buffer.startIndex {
                let before = buffer[buffer.index(before: start)]
                if before.isLetter || before.isNumber { continue }
            }
            reset()
            return Match(snippetID: id, abbreviation: text, deleteCount: text.count)
        }
        return nil
    }
}
