import AppKit
import ClipFlowCore
import ImageIO

/// Source-app icons, resolved from the bundle identifier and cached in memory.
@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for bundleIdentifier: String?) -> NSImage? {
        guard let id = bundleIdentifier else { return nil }
        if let cached = cache[id] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        cache[id] = icon
        return icon
    }
}

/// File icons and existence checks, cached briefly so list redraws never hit the disk.
/// Entries expire after a few seconds so a file deleted or moved meanwhile shows its warning.
@MainActor
final class FileIconCache {
    static let shared = FileIconCache()
    private struct Entry {
        var icon: NSImage?
        var checkedAt: Date
    }
    private var entries: [String: Entry] = [:]
    private let lifetime: TimeInterval = 5

    /// The file's icon, or nil if it no longer exists.
    func icon(for path: String) -> NSImage? {
        if let entry = entries[path], Date().timeIntervalSince(entry.checkedAt) < lifetime { return entry.icon }
        var icon: NSImage?
        if FileManager.default.fileExists(atPath: path) {
            icon = NSWorkspace.shared.icon(forFile: path)
            icon?.size = NSSize(width: 32, height: 32)
        }
        if entries.count > 500 { entries.removeAll() }
        entries[path] = Entry(icon: icon, checkedAt: Date())
        return icon
    }

    func exists(_ path: String) -> Bool { icon(for: path) != nil }
}

/// Downsampled images decoded off the main thread from decrypted blobs. Memory only, never written to disk.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 24 * 1024 * 1024 // ~24 MB of decoded pixels, keeps idle memory low
        return cache
    }()
    private var inFlight: [NSString: Task<NSImage?, Never>] = [:]

    func cached(id: UUID, maxPixel: Int) -> NSImage? {
        cache.object(forKey: key(id, maxPixel))
    }

    func image(id: UUID, maxPixel: Int, data: @escaping @MainActor () async -> Data?) async -> NSImage? {
        let key = key(id, maxPixel)
        if let cached = cache.object(forKey: key) { return cached }
        if let task = inFlight[key] { return await task.value }
        let task = Task<NSImage?, Never> {
            guard let bytes = await data() else { return nil }
            let decoded = await Task.detached(priority: .userInitiated) {
                Self.downsample(bytes, maxPixel: maxPixel)
            }.value
            guard let decoded else { return nil }
            return NSImage(cgImage: decoded.image, size: NSSize(width: decoded.width, height: decoded.height))
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    private func key(_ id: UUID, _ maxPixel: Int) -> NSString { "\(id.uuidString)-\(maxPixel)" as NSString }

    private struct Decoded: @unchecked Sendable {
        let image: CGImage
        let width: Int
        let height: Int
    }

    /// ImageIO thumbnailing decodes only what is needed for the target size, so huge images stay cheap.
    private nonisolated static func downsample(_ data: Data, maxPixel: Int) -> Decoded? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return Decoded(image: image, width: image.width, height: image.height)
    }
}

enum RelativeTime {
    /// Compact relative time: "now", "2m ago", "3h ago", "5d ago", then a short date.
    static func short(_ date: Date, now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<45: return String(localized: "now")
        case ..<3_600: return String(localized: "\(max(1, seconds / 60))m ago")
        case ..<86_400: return String(localized: "\(seconds / 3_600)h ago")
        case ..<(7 * 86_400): return String(localized: "\(seconds / 86_400)d ago")
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    /// Spoken form for VoiceOver, e.g. "2 minutes ago".
    static func spoken(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 45 { return String(localized: "just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
