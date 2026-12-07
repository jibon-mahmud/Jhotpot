import Foundation

/// A parsed search query: case-, diacritic- and width-insensitive; every word must match (AND).
public struct SearchQuery: Sendable, Equatable {
    public let raw: String
    public let tokens: [String]

    public init(_ raw: String) {
        self.raw = raw
        tokens = SearchEngine.fold(raw)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    public var isEmpty: Bool { tokens.isEmpty }
}

/// In-memory search over decrypted items. Nothing here is ever written to disk or logged.
public enum SearchEngine {
    /// Upper bound of characters indexed per item, so a few huge copies can't make typing sluggish.
    public static let maxIndexedCharacters = 200_000

    static let foldOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    public static func fold(_ text: String) -> String {
        text.folding(options: foldOptions, locale: nil)
    }

    /// Everything searchable about an item: text, URL, file names and paths, and the source app name.
    public static func haystack(for item: ClipItem) -> String {
        var parts: [String] = []
        if let text = item.content.plainText { parts.append(String(text.prefix(maxIndexedCharacters))) }
        if let url = item.content.url { parts.append(url) }
        for file in item.content.files {
            parts.append(file.name)
            parts.append(file.path)
        }
        if let name = item.metadata.source?.name { parts.append(name) }
        return fold(parts.joined(separator: "\n"))
    }

    public static func matches(haystack: String, query: SearchQuery) -> Bool {
        query.tokens.allSatisfy { haystack.range(of: $0, options: .literal) != nil }
    }

    /// Ranges in `text` that match any query word, for highlighting. Non-overlapping, in order.
    public static func highlightRanges(in text: String, query: SearchQuery) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        for token in query.tokens {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let found = text.range(of: token, options: foldOptions, range: searchStart..<text.endIndex) {
                ranges.append(found)
                searchStart = found.upperBound
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

/// Caches each item's folded haystack as UTF-8 bytes so typing only does fast byte searches (memmem).
///
/// Haystack and query words are folded the same way (case, diacritics, width), so a byte-level
/// substring match is equivalent to a folded string match, without re-bridging large strings on
/// every keystroke.
public struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        var signature: String
        var bytes: [UInt8]
    }

    private var entries: [UUID: Entry] = [:]

    public init() {}

    /// Re-indexes new or changed items and drops removed ones.
    public mutating func update(with items: [ClipItem]) {
        var next: [UUID: Entry] = [:]
        next.reserveCapacity(items.count)
        for item in items {
            let signature = item.contentHash + "|" + (item.metadata.source?.name ?? "")
            if let existing = entries[item.id], existing.signature == signature {
                next[item.id] = existing
            } else {
                next[item.id] = Entry(signature: signature, bytes: Array(SearchEngine.haystack(for: item).utf8))
            }
        }
        entries = next
    }

    public func filter(_ items: [ClipItem], query: SearchQuery) -> [ClipItem] {
        guard !query.isEmpty else { return items }
        let needles = query.tokens.map { Array($0.utf8) }
        return items.filter { item in
            if let entry = entries[item.id] {
                return needles.allSatisfy { Self.contains(entry.bytes, $0) }
            }
            return SearchEngine.matches(haystack: SearchEngine.haystack(for: item), query: query)
        }
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard haystack.count >= needle.count else { return false }
        return haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { nee in
                memmem(hay.baseAddress, hay.count, nee.baseAddress, nee.count) != nil
            }
        }
    }
}
