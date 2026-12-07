import CryptoKit
import Foundation
import Testing
@testable import ClipFlowCore

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-store-\(UUID().uuidString)", isDirectory: true)
}

private func textItem(_ text: String, at date: Date = .now) -> ClipItem {
    let clip = decide(FakePasteboard().set(string: text)).clip!
    var history = ClipHistory()
    return history.upsert(clip, now: date).item
}

private func allBytes(in dir: URL) throws -> [Data] {
    let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
    return try (enumerator?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }.map { try Data(contentsOf: $0) }
}

@Suite("Encrypted store")
struct EncryptedStoreTests {
    @Test func roundTrip() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = StaticKeyProvider()
        let item = textItem("The quick brown fox")

        let store = try EncryptedStore(directory: dir, keyProvider: keys)
        try await store.save(item)

        let reopened = try EncryptedStore(directory: dir, keyProvider: keys)
        let loaded = await reopened.loadAll()
        #expect(loaded == [item])
    }

    @Test func contentIsNotStoredInPlaintext() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        let secret = "correct horse battery staple"
        let link = decide(FakePasteboard().set(string: "https://private.example.org/token")).clip!
        var history = ClipHistory()
        try await store.save(history.upsert(decide(FakePasteboard().set(string: secret)).clip!).item)
        try await store.save(history.upsert(link).item)
        let image = decide(FakePasteboard().set(extra: [PasteboardTypes.png: onePixelPNG])).clip!
        try await store.save(history.upsert(image).item, imageData: image.imageData)

        let needles = [Data(secret.utf8), Data("private.example.org".utf8), onePixelPNG]
        for bytes in try allBytes(in: dir) {
            for needle in needles {
                #expect(bytes.range(of: needle) == nil)
            }
        }
    }

    @Test func imageBlobRoundTrip() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        let image = decide(FakePasteboard().set(extra: [PasteboardTypes.png: onePixelPNG])).clip!
        var history = ClipHistory()
        let item = history.upsert(image).item
        try await store.save(item, imageData: image.imageData)
        #expect(try await store.loadImageData(id: item.id) == onePixelPNG)
        #expect(item.metadata.hasBlob)
    }

    @Test func wrongKeyCannotReadAndUnreadableItemsAreRemoved() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        try await store.save(textItem("secret"))

        let other = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        #expect(await other.loadAll().isEmpty)
        #expect(try allBytes(in: dir).isEmpty)
    }

    @Test func tamperedCiphertextIsRejected() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = StaticKeyProvider()
        let store = try EncryptedStore(directory: dir, keyProvider: keys)
        let item = textItem("integrity")
        try await store.save(item)

        let payload = dir.appendingPathComponent("items/\(item.id.uuidString).payload")
        var bytes = try Data(contentsOf: payload)
        bytes[bytes.count - 1] ^= 0xFF
        try bytes.write(to: payload)
        #expect(await store.loadAll().isEmpty)
    }

    @Test func ownerOnlyPermissions() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        try await store.save(textItem("perm"))

        func mode(_ url: URL) throws -> Int {
            try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
        }
        #expect(try mode(dir) == 0o700)
        #expect(try mode(dir.appendingPathComponent("items")) == 0o700)
        let files = try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("items"), includingPropertiesForKeys: nil)
        #expect(files.count == 2)
        for file in files { #expect(try mode(file) == 0o600) }
    }

    @Test func deleteRemovesAllFilesOfAnItem() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        let image = decide(FakePasteboard().set(extra: [PasteboardTypes.png: onePixelPNG])).clip!
        var history = ClipHistory()
        let imageItem = history.upsert(image).item
        let keep = textItem("keep")
        try await store.save(imageItem, imageData: image.imageData)
        try await store.save(keep)

        try await store.delete(id: imageItem.id)
        #expect(try allBytes(in: dir).count == 2) // only `keep`'s meta + payload
        #expect(await store.loadAll().map(\.id) == [keep.id])
    }

    @Test func deleteAllRemovesEverything() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        for i in 0..<5 { try await store.save(textItem("item \(i)")) }
        try await store.deleteAll()
        #expect(try allBytes(in: dir).isEmpty)
        #expect(await store.loadAll().isEmpty)
    }

    @Test func metadataUpdateKeepsContent() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        var item = textItem("pin me")
        try await store.save(item)
        item.metadata.isPinned = true
        try await store.saveMetadata(item.metadata)
        let loaded = await store.loadAll()
        #expect(loaded.first?.metadata.isPinned == true)
        #expect(loaded.first?.content.plainText == "pin me")
    }

    @Test func freshNoncePerWrite() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        let item = textItem("same")
        let payload = dir.appendingPathComponent("items/\(item.id.uuidString).payload")
        try await store.save(item)
        let first = try Data(contentsOf: payload)
        try await store.save(item)
        let second = try Data(contentsOf: payload)
        #expect(first != second)
    }
}

@Suite("Keychain key", .enabled(if: ProcessInfo.processInfo.environment["CLIPFLOW_KEYCHAIN_TESTS"] == "1",
                                 "Set CLIPFLOW_KEYCHAIN_TESTS=1 to run (may show a Keychain prompt)"))
struct KeychainTests {
    @Test func createsOnceThenReturnsTheSameKey() throws {
        let provider = KeychainKeyProvider(service: "dev.clipflow.ClipFlow.tests", account: UUID().uuidString)
        defer { try? provider.deleteKey() }
        let first = try provider.loadOrCreateKey()
        let second = try provider.loadOrCreateKey()
        #expect(first.withUnsafeBytes { Data($0) } == second.withUnsafeBytes { Data($0) })
        #expect(first.bitCount == 256)
        try provider.deleteKey()
        let third = try provider.loadOrCreateKey()
        #expect(first.withUnsafeBytes { Data($0) } != third.withUnsafeBytes { Data($0) })
    }
}

@Suite("Retention and limits")
struct RetentionTests {
    private func history(count: Int, start: Date = Date(timeIntervalSince1970: 0)) -> ClipHistory {
        var history = ClipHistory()
        for i in 0..<count {
            history.upsert(decide(FakePasteboard().set(string: "item \(i)")).clip!, now: start + Double(i))
        }
        return history
    }

    @Test func maxItemsDropsTheOldest() {
        var h = history(count: 10)
        let removed = h.enforce(RetentionPolicy(maxItems: 3))
        #expect(h.items.map(\.content.plainText) == ["item 9", "item 8", "item 7"])
        #expect(removed.count == 7)
    }

    @Test func pinnedItemsAreExemptFromTheLimit() {
        var h = history(count: 5)
        let oldest = h.items.last!.id
        h.setPinned(id: oldest, true)
        h.enforce(RetentionPolicy(maxItems: 2))
        #expect(h.items.count == 3)
        #expect(h.items.first?.id == oldest) // pinned float to the top
    }

    @Test func retentionDaysRemovesOldUnpinnedItems() {
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        var h = ClipHistory()
        let old = h.upsert(decide(FakePasteboard().set(string: "old")).clip!, now: now - 10 * 86_400).item
        let oldPinned = h.upsert(decide(FakePasteboard().set(string: "old pinned")).clip!, now: now - 10 * 86_400).item
        h.setPinned(id: oldPinned.id, true)
        h.upsert(decide(FakePasteboard().set(string: "new")).clip!, now: now - 86_400)

        let removed = h.enforce(RetentionPolicy(maxItems: 200, retentionDays: 7), now: now)
        #expect(removed.map(\.id) == [old.id])
        #expect(h.items.count == 2)
    }

    @Test func zeroRetentionDaysKeepsForever() {
        var h = history(count: 3, start: Date(timeIntervalSince1970: 0))
        h.enforce(RetentionPolicy(maxItems: 200, retentionDays: 0), now: Date())
        #expect(h.items.count == 3)
    }

    @Test func reusingAnItemRefreshesItsRetention() {
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        var h = ClipHistory()
        let item = h.upsert(decide(FakePasteboard().set(string: "reused")).clip!, now: now - 10 * 86_400).item
        h.touch(id: item.id, now: now)
        h.enforce(RetentionPolicy(maxItems: 200, retentionDays: 7), now: now)
        #expect(h.items.count == 1)
    }

    @Test func sensitiveItemsExpire() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var h = ClipHistory()
        let card = h.upsert(decide(FakePasteboard().set(string: "4111 1111 1111 1111")).clip!, now: t0).item
        h.upsert(decide(FakePasteboard().set(string: "normal")).clip!, now: t0)
        #expect(h.nextSensitiveExpiry(after: 60) == t0 + 60)
        #expect(h.expireSensitive(after: 60, now: t0 + 59).isEmpty)
        #expect(h.expireSensitive(after: 60, now: t0 + 60).map(\.id) == [card.id])
        #expect(h.items.count == 1)
        #expect(h.nextSensitiveExpiry(after: 60) == nil)
    }

    @Test func pinnedSensitiveItemsAreKept() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var h = ClipHistory()
        let card = h.upsert(decide(FakePasteboard().set(string: "4111 1111 1111 1111")).clip!, now: t0).item
        h.setPinned(id: card.id, true)
        #expect(h.expireSensitive(after: 60, now: t0 + 3_600).isEmpty)
    }

    @Test func clearAllKeepsPinnedUnlessAsked() {
        var h = history(count: 4)
        h.setPinned(id: h.items[2].id, true)
        #expect(h.removeAll(keepPinned: true).count == 3)
        #expect(h.items.count == 1)
        #expect(h.removeAll(keepPinned: false).count == 1)
        #expect(h.items.isEmpty)
    }
}
