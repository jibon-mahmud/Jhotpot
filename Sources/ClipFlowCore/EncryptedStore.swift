import CryptoKit
import Foundation
import os

public enum StoreError: Error {
    case decryptionFailed
    case corrupt
}

/// Persists the history in Application Support, encrypting all content with AES-256-GCM.
///
/// Layout (directory 0700, files 0600):
///
///     ClipFlow/
///       items/<uuid>.meta     JSON ClipMetadata (kind, dates, source app, pinned) - not sensitive
///       items/<uuid>.payload  AES-GCM sealed JSON: text, rich text, URL, file paths, content hash
///       blobs/<uuid>.blob     AES-GCM sealed image bytes, loaded only when needed
///       snippets.sealed       AES-GCM sealed JSON of all snippets (in their user-defined order)
///
/// Each item lives in its own small files so updating a pin or a timestamp never rewrites other items.
/// Deleting an item overwrites its encrypted files with random bytes before removing them.
public actor EncryptedStore {
    public nonisolated let directory: URL
    private let key: SymmetricKey
    private let log = Logger(subsystem: "dev.clipflow.ClipFlow", category: "store")
    private var fm: FileManager { FileManager.default }

    private nonisolated var itemsDir: URL { directory.appendingPathComponent("items", isDirectory: true) }
    private nonisolated var blobsDir: URL { directory.appendingPathComponent("blobs", isDirectory: true) }

    private struct Payload: Codable {
        var version = 1
        var contentHash: String
        var content: ClipContent
    }

    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ClipFlow", isDirectory: true)
    }

    public init(directory: URL = EncryptedStore.defaultDirectory, keyProvider: some KeyProvider) throws {
        self.directory = directory
        self.key = try keyProvider.loadOrCreateKey()
        for dir in [directory, itemsDir, blobsDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Tighten permissions even if the folder already existed with looser ones.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
    }

    // MARK: Loading

    /// Loads and decrypts every item. Items that cannot be decrypted with the current key
    /// (e.g. the Keychain key was reset) are unrecoverable and are removed.
    public func loadAll() -> [ClipItem] {
        let metaFiles = (try? fm.contentsOfDirectory(at: itemsDir, includingPropertiesForKeys: nil)) ?? []
        var items: [ClipItem] = []
        var unreadable = 0
        let decoder = JSONDecoder()
        for metaURL in metaFiles where metaURL.pathExtension == "meta" {
            guard let id = UUID(uuidString: metaURL.deletingPathExtension().lastPathComponent) else { continue }
            do {
                let metadata = try decoder.decode(ClipMetadata.self, from: Data(contentsOf: metaURL))
                let sealed = try Data(contentsOf: payloadURL(id))
                let payload = try decoder.decode(Payload.self, from: open(sealed))
                items.append(ClipItem(metadata: metadata, content: payload.content, contentHash: payload.contentHash))
            } catch {
                unreadable += 1
                try? delete(id: id)
            }
        }
        if unreadable > 0 { log.error("removed unreadable items count=\(unreadable, privacy: .public)") }
        removeOrphans(validIDs: Set(items.map(\.id)))
        log.info("loaded items count=\(items.count, privacy: .public)")
        return items
    }

    public func loadImageData(id: UUID) throws -> Data? {
        let url = blobURL(id)
        guard fm.fileExists(atPath: url.path) else { return nil }
        return try open(Data(contentsOf: url))
    }

    // MARK: Saving

    /// Writes metadata, encrypted content and (if given) the encrypted image blob.
    public func save(_ item: ClipItem, imageData: Data? = nil) throws {
        if let imageData {
            try write(seal(imageData), to: blobURL(item.id))
        }
        let payload = Payload(contentHash: item.contentHash, content: item.content)
        try write(seal(JSONEncoder().encode(payload)), to: payloadURL(item.id))
        try saveMetadata(item.metadata)
    }

    /// Updates only the unencrypted metadata (pin state, last-used time).
    public func saveMetadata(_ metadata: ClipMetadata) throws {
        try write(JSONEncoder().encode(metadata), to: metaURL(metadata.id))
    }

    // MARK: Snippets

    private nonisolated var snippetsURL: URL { directory.appendingPathComponent("snippets.sealed") }

    /// Loads the snippets. A file that can't be read (e.g. the Keychain key changed) is renamed to
    /// `snippets.unreadable-<date>.sealed` rather than being overwritten by the next save, so the user's
    /// snippets are never silently destroyed.
    public func loadSnippets() -> [Snippet] {
        guard fm.fileExists(atPath: snippetsURL.path) else { return [] }
        do {
            return try JSONDecoder().decode([Snippet].self, from: open(Data(contentsOf: snippetsURL)))
        } catch {
            let stamp = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
            let aside = directory.appendingPathComponent("snippets.unreadable-\(stamp).sealed")
            try? fm.moveItem(at: snippetsURL, to: aside)
            log.error("snippets file unreadable, set aside")
            return []
        }
    }

    public func saveSnippets(_ snippets: [Snippet]) throws {
        try write(seal(JSONEncoder().encode(snippets)), to: snippetsURL)
    }

    // MARK: Deleting

    /// Overwrites the item's encrypted files with random bytes, then removes all of its files.
    public func delete(id: UUID) throws {
        for url in [blobURL(id), payloadURL(id)] { shred(url) }
        if fm.fileExists(atPath: metaURL(id).path) { try fm.removeItem(at: metaURL(id)) }
    }

    public func delete(ids: some Sequence<UUID>) {
        for id in ids { try? delete(id: id) }
    }

    /// Removes the entire history, including all blobs.
    public func deleteAll() throws {
        for dir in [itemsDir, blobsDir] {
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                if url.pathExtension == "meta" { try? fm.removeItem(at: url) } else { shred(url) }
            }
        }
        log.info("cleared all items")
    }

    // MARK: Crypto

    private func seal(_ plaintext: Data) throws -> Data {
        // Combined representation = 12-byte nonce + ciphertext + 16-byte tag. A fresh random nonce per write.
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw StoreError.corrupt }
        return combined
    }

    private func open(_ sealed: Data) throws -> Data {
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
        } catch {
            throw StoreError.decryptionFailed
        }
    }

    // MARK: Files

    private func metaURL(_ id: UUID) -> URL { itemsDir.appendingPathComponent("\(id.uuidString).meta") }
    private func payloadURL(_ id: UUID) -> URL { itemsDir.appendingPathComponent("\(id.uuidString).payload") }
    private func blobURL(_ id: UUID) -> URL { blobsDir.appendingPathComponent("\(id.uuidString).blob") }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Best-effort overwrite before removal. On SSDs (copy-on-write APFS) an overwrite cannot guarantee
    /// the old blocks are gone, which is why the content is also encrypted: without the Keychain key the
    /// remaining blocks are unreadable.
    private func shred(_ url: URL) {
        guard let attributes = try? fm.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue else { return }
        if size > 0, let handle = try? FileHandle(forWritingTo: url) {
            var remaining = size
            let chunk = 64 * 1024
            while remaining > 0 {
                let count = min(chunk, remaining)
                var noise = Data(count: count)
                _ = noise.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
                try? handle.write(contentsOf: noise)
                remaining -= count
            }
            try? handle.synchronize()
            try? handle.close()
        }
        try? fm.removeItem(at: url)
    }

    /// Removes payloads/blobs whose metadata is gone (e.g. after a crash mid-delete).
    private func removeOrphans(validIDs: Set<UUID>) {
        for dir in [itemsDir, blobsDir] {
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else {
                    // Atomic-write temp files or anything unexpected.
                    if url.lastPathComponent.hasPrefix(".") { try? fm.removeItem(at: url) }
                    continue
                }
                if !validIDs.contains(id) { shred(url) }
            }
        }
    }
}
