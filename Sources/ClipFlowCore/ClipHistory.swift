import Foundation

/// The ordered, de-duplicated history (pure value type; persistence is handled by `EncryptedStore`).
///
/// Ordering: pinned items first, then everything by most recent use.
/// Pinned items are exempt from the item limit, the retention period and sensitive auto-delete.
public struct ClipHistory: Sendable {
    public private(set) var items: [ClipItem]

    public init(items: [ClipItem] = []) {
        self.items = items
        sort()
    }

    public enum UpsertResult: Sendable, Equatable {
        /// A new item was added.
        case inserted(ClipItem)
        /// The same content already existed; it was moved to the top and refreshed.
        case updated(ClipItem)

        public var item: ClipItem {
            switch self {
            case .inserted(let item), .updated(let item): item
            }
        }
    }

    public func item(id: UUID) -> ClipItem? {
        items.first { $0.id == id }
    }

    /// Adds a captured clip, or moves an existing identical one to the top.
    @discardableResult
    public mutating func upsert(_ clip: CapturedClip, now: Date = .now) -> UpsertResult {
        if let index = items.firstIndex(where: { $0.kind == clip.kind && $0.contentHash == clip.contentHash }) {
            var item = items[index]
            item.metadata.lastUsedAt = now
            item.metadata.source = clip.source ?? item.metadata.source
            item.metadata.byteCount = clip.byteCount
            item.metadata.isSensitive = clip.isSensitive
            // Same normalized content; keep the newest flavors (e.g. a later copy that also carries RTF).
            item.content = clip.content
            items[index] = item
            sort()
            return .updated(item)
        }
        let metadata = ClipMetadata(
            kind: clip.kind, createdAt: now, lastUsedAt: now, source: clip.source,
            byteCount: clip.byteCount, isSensitive: clip.isSensitive, hasBlob: clip.imageData != nil
        )
        let item = ClipItem(metadata: metadata, content: clip.content, contentHash: clip.contentHash)
        items.append(item)
        sort()
        return .inserted(item)
    }

    /// Inserts an already-built item (used when loading from disk).
    public mutating func insert(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        items.append(item)
        sort()
    }

    /// Marks an item as just used (pasted or copied from ClipFlow) and moves it to the top.
    @discardableResult
    public mutating func touch(id: UUID, now: Date = .now) -> ClipItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        items[index].metadata.lastUsedAt = now
        let item = items[index]
        sort()
        return item
    }

    @discardableResult
    public mutating func setPinned(id: UUID, _ pinned: Bool) -> ClipItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        items[index].metadata.isPinned = pinned
        let item = items[index]
        sort()
        return item
    }

    @discardableResult
    public mutating func remove(id: UUID) -> ClipItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    /// Removes several items at once (bulk delete). Returns what was removed.
    @discardableResult
    public mutating func remove(ids: Set<UUID>) -> [ClipItem] {
        let removed = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        return removed
    }

    /// Removes everything (optionally keeping pinned items). Returns what was removed.
    @discardableResult
    public mutating func removeAll(keepPinned: Bool) -> [ClipItem] {
        let removed = items.filter { !keepPinned || !$0.metadata.isPinned }
        items.removeAll { !keepPinned || !$0.metadata.isPinned }
        return removed
    }

    /// Applies the retention period and item limit. Returns the removed items.
    @discardableResult
    public mutating func enforce(_ policy: RetentionPolicy, now: Date = .now) -> [ClipItem] {
        var removed: [ClipItem] = []

        if policy.retentionDays > 0 {
            let cutoff = now.addingTimeInterval(-Double(policy.retentionDays) * 86_400)
            removed += items.filter { !$0.metadata.isPinned && $0.metadata.lastUsedAt < cutoff }
            items.removeAll { !$0.metadata.isPinned && $0.metadata.lastUsedAt < cutoff }
        }

        let limit = max(0, policy.maxItems)
        let unpinned = items.filter { !$0.metadata.isPinned } // already newest first
        if unpinned.count > limit {
            let excess = Set(unpinned[limit...].map(\.id))
            removed += items.filter { excess.contains($0.id) }
            items.removeAll { excess.contains($0.id) }
        }
        return removed
    }

    /// Removes unpinned items flagged as sensitive once they are older than `seconds`.
    @discardableResult
    public mutating func expireSensitive(after seconds: TimeInterval, now: Date = .now) -> [ClipItem] {
        let cutoff = now.addingTimeInterval(-seconds)
        let expired = items.filter { Self.isExpiredSensitive($0, cutoff: cutoff) }
        items.removeAll { Self.isExpiredSensitive($0, cutoff: cutoff) }
        return expired
    }

    /// The next moment a sensitive item will expire, for scheduling a timer.
    public func nextSensitiveExpiry(after seconds: TimeInterval) -> Date? {
        items.lazy
            .filter { $0.metadata.isSensitive && !$0.metadata.isPinned }
            .map { $0.metadata.lastUsedAt.addingTimeInterval(seconds) }
            .min()
    }

    private static func isExpiredSensitive(_ item: ClipItem, cutoff: Date) -> Bool {
        item.metadata.isSensitive && !item.metadata.isPinned && item.metadata.lastUsedAt <= cutoff
    }

    private mutating func sort() {
        items.sort { a, b in
            if a.metadata.isPinned != b.metadata.isPinned { return a.metadata.isPinned }
            if a.metadata.lastUsedAt != b.metadata.lastUsedAt { return a.metadata.lastUsedAt > b.metadata.lastUsedAt }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
