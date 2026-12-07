import ClipFlowCore
import Foundation
import SwiftUI

/// Builds search-highlighted text in a single pass.
///
/// Matches are found with NSString (UTF-16 ranges, no repeated bridging) and the AttributedString
/// is assembled from consecutive segments, so cost grows linearly with text length instead of
/// once per match. Matches are bold and underlined (never color alone), with an optional tint.
enum Highlighter {
    static func attributed(_ text: String, query: SearchQuery, tint: Bool, maxMatches: Int = 300) -> AttributedString {
        guard !query.isEmpty, !text.isEmpty else { return AttributedString(text) }
        let ns = text as NSString
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

        var ranges: [NSRange] = []
        for token in query.tokens {
            var search = NSRange(location: 0, length: ns.length)
            while ranges.count < maxMatches, search.length > 0 {
                let found = ns.range(of: token, options: options, range: search)
                guard found.location != NSNotFound, found.length > 0 else { break }
                ranges.append(found)
                let next = found.location + found.length
                search = NSRange(location: next, length: ns.length - next)
            }
        }
        guard !ranges.isEmpty else { return AttributedString(text) }

        // Sort and merge overlapping matches from different words.
        ranges.sort { $0.location < $1.location }
        var merged: [NSRange] = []
        for range in ranges {
            if let last = merged.last, range.location <= last.location + last.length {
                let end = max(last.location + last.length, range.location + range.length)
                merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                merged.append(range)
            }
        }

        var result = AttributedString()
        var cursor = 0
        for range in merged {
            if range.location > cursor {
                result += AttributedString(ns.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            }
            var match = AttributedString(ns.substring(with: range))
            match.font = .body.bold()
            match.underlineStyle = .single
            if tint { match.backgroundColor = Color.yellow.opacity(0.35) }
            result += match
            cursor = range.location + range.length
        }
        if cursor < ns.length {
            result += AttributedString(ns.substring(from: cursor))
        }
        return result
    }
}

/// Character and line counts for the preview footer, cached per content so a 1 MB text isn't
/// re-counted on every keystroke.
@MainActor
enum TextStats {
    private static var cache: [String: (characters: Int, lines: Int)] = [:]

    static func stats(for item: ClipItem) -> (characters: Int, lines: Int) {
        if let cached = cache[item.contentHash] { return cached }
        let text = item.content.plainText ?? ""
        var lines = 1
        for byte in text.utf8 where byte == 10 { lines += 1 }
        let value = (text.count, lines)
        if cache.count > 2_000 { cache.removeAll() }
        cache[item.contentHash] = value
        return value
    }
}
