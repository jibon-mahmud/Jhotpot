import CryptoKit
import Foundation

/// SHA-256 over normalized content. Two copies of "the same thing" produce the same hash, so the
/// history moves the existing item to the top instead of storing a duplicate.
public enum ContentHasher {
    /// Text is trimmed and Unicode-normalized (NFC), so "café" typed two different ways and
    /// trailing newlines from a terminal copy do not create duplicates.
    public static func normalizedText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }

    public static func hash(kind: ClipKind, content: ClipContent, imageData: Data?) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0]))
        switch kind {
        case .text:
            hasher.update(data: Data(normalizedText(content.plainText ?? "").utf8))
        case .link:
            hasher.update(data: Data(normalizedText(content.url ?? "").utf8))
        case .image:
            hasher.update(data: imageData ?? Data())
        case .file:
            let paths = content.files.map(\.path).sorted().joined(separator: "\n")
            hasher.update(data: Data(paths.utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
