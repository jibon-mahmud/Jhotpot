import Foundation

public enum ClipKind: String, Codable, Sendable, CaseIterable {
    case text, link, image, file
}

/// The app that owned the pasteboard when something was copied.
/// The icon is resolved from the bundle identifier at display time, so it is not stored.
public struct SourceApp: Codable, Hashable, Sendable {
    public var bundleIdentifier: String?
    public var name: String?

    public init(bundleIdentifier: String?, name: String?) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// A file or folder that was copied. Only the reference is stored, never the file's contents.
public struct FileReference: Codable, Hashable, Sendable {
    public var path: String
    public var name: String
    public var byteCount: Int64?
    public var isDirectory: Bool

    public init(path: String, name: String, byteCount: Int64?, isDirectory: Bool) {
        self.path = path
        self.name = name
        self.byteCount = byteCount
        self.isDirectory = isDirectory
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

/// Everything that is sensitive about an item. Encrypted at rest.
/// Image bytes are not part of this; they are stored as a separate encrypted blob and loaded lazily.
public struct ClipContent: Codable, Hashable, Sendable {
    public var plainText: String?
    public var rtf: Data?
    public var html: Data?
    public var url: String?
    public var files: [FileReference]
    /// Pasteboard type of the image blob, e.g. "public.png".
    public var imageType: String?
    public var imagePixelWidth: Int?
    public var imagePixelHeight: Int?

    public init(
        plainText: String? = nil, rtf: Data? = nil, html: Data? = nil, url: String? = nil,
        files: [FileReference] = [], imageType: String? = nil,
        imagePixelWidth: Int? = nil, imagePixelHeight: Int? = nil
    ) {
        self.plainText = plainText
        self.rtf = rtf
        self.html = html
        self.url = url
        self.files = files
        self.imageType = imageType
        self.imagePixelWidth = imagePixelWidth
        self.imagePixelHeight = imagePixelHeight
    }
}

/// Non-sensitive data needed to list items without decrypting them. Stored unencrypted.
public struct ClipMetadata: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: ClipKind
    public var createdAt: Date
    /// Last time the item was copied or pasted. Drives ordering and retention.
    public var lastUsedAt: Date
    public var source: SourceApp?
    public var isPinned: Bool
    /// Size of the content (text bytes, image bytes, or total file size).
    public var byteCount: Int
    /// Looks like a secret (token, card number). Eligible for auto-delete.
    public var isSensitive: Bool
    /// Whether an encrypted image blob exists for this item.
    public var hasBlob: Bool

    public init(
        id: UUID = UUID(), kind: ClipKind, createdAt: Date, lastUsedAt: Date, source: SourceApp?,
        isPinned: Bool = false, byteCount: Int, isSensitive: Bool = false, hasBlob: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.source = source
        self.isPinned = isPinned
        self.byteCount = byteCount
        self.isSensitive = isSensitive
        self.hasBlob = hasBlob
    }
}

/// A history entry held in memory (metadata + decrypted content).
public struct ClipItem: Hashable, Sendable, Identifiable {
    public var metadata: ClipMetadata
    public var content: ClipContent
    /// SHA-256 of the normalized content, used for de-duplication. Stored encrypted.
    public var contentHash: String

    public var id: UUID { metadata.id }
    public var kind: ClipKind { metadata.kind }

    public init(metadata: ClipMetadata, content: ClipContent, contentHash: String) {
        self.metadata = metadata
        self.content = content
        self.contentHash = contentHash
    }

    /// A one-line, length-capped preview for list rows. Never used for logging.
    public var previewLine: String {
        switch kind {
        case .text:
            return Self.singleLine(content.plainText ?? "", limit: 300)
        case .link:
            return content.plainText ?? content.url ?? ""
        case .image:
            if let w = content.imagePixelWidth, let h = content.imagePixelHeight {
                return String(localized: "Image \(w) × \(h)")
            }
            return String(localized: "Image")
        case .file:
            let names = content.files.map(\.name)
            switch names.count {
            case 0: return ""
            case 1: return names[0]
            default: return String(localized: "\(names[0]) and \(names.count - 1) more")
            }
        }
    }

    public static func singleLine(_ text: String, limit: Int) -> String {
        var result = ""
        var count = 0
        var lastWasSpace = false
        for ch in text {
            if ch.isWhitespace || ch.isNewline {
                if !lastWasSpace && count > 0 { result.append(" "); count += 1 }
                lastWasSpace = true
            } else {
                result.append(ch)
                count += 1
                lastWasSpace = false
            }
            if count >= limit { result.append("…"); break }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
