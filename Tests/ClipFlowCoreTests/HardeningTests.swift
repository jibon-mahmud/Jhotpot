import Foundation
import Testing
@testable import ClipFlowCore

@Suite("Hardening")
struct HardeningTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-hard-\(UUID().uuidString)")
    }

    @Test func unreadableSnippetFileIsSetAsideNotOverwritten() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        try await original.saveSnippets([Snippet(title: "Keep me", content: "precious")])

        // A different key (e.g. the Keychain item was reset) can't read it.
        let other = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        #expect(await other.loadSnippets().isEmpty)
        try await other.saveSnippets([])

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.contains { $0.hasPrefix("snippets.unreadable-") })
    }

    @Test func clearingHistoryKeepsSnippets() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        try await store.saveSnippets([Snippet(title: "S", content: "body")])
        var history = ClipHistory()
        try await store.save(history.upsert(decide(FakePasteboard().set(string: "x")).clip!).item)
        try await store.deleteAll()
        #expect(await store.loadAll().isEmpty)
        #expect(await store.loadSnippets().count == 1)
    }

    @Test func orphanedPayloadsAreCleanedUpOnLoad() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        var history = ClipHistory()
        let item = history.upsert(decide(FakePasteboard().set(string: "orphan")).clip!).item
        try await store.save(item)
        // Simulate a crash between deleting the metadata and the payload.
        try FileManager.default.removeItem(at: dir.appendingPathComponent("items/\(item.id.uuidString).meta"))
        #expect(await store.loadAll().isEmpty)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("items").path)
        #expect(remaining.isEmpty)
    }

    @Test(arguments: [
        ("emoji 🎉 party", "🎉", true),
        ("日本語のテキスト", "テキスト", true),
        ("Crème brûlée", "CREME BRULEE", true),
        ("ｆｕｌｌｗｉｄｔｈ", "fullwidth", true),
        ("straße", "strasse", true),
        ("abc", "abcd", false),
    ])
    func unicodeSearch(text: String, query: String, expected: Bool) {
        var history = ClipHistory()
        history.upsert(decide(FakePasteboard().set(string: text)).clip!)
        var index = SearchIndex()
        index.update(with: history.items)
        #expect(!index.filter(history.items, query: SearchQuery(query)).isEmpty == expected)
    }

    @Test func fileHashIgnoresOrder() {
        let a = FileReference(path: "/a", name: "a", byteCount: nil, isDirectory: false)
        let b = FileReference(path: "/b", name: "b", byteCount: nil, isDirectory: false)
        #expect(ContentHasher.hash(kind: .file, content: ClipContent(files: [a, b]), imageData: nil)
                == ContentHasher.hash(kind: .file, content: ClipContent(files: [b, a]), imageData: nil))
    }

    @Test func operationsOnUnknownIDsAreHarmless() {
        var history = ClipHistory()
        #expect(history.touch(id: UUID()) == nil)
        #expect(history.setPinned(id: UUID(), true) == nil)
        #expect(history.remove(id: UUID()) == nil)
    }

    @Test func richTextFlavorOverSizeLimitIsDroppedButTextKept() throws {
        var settings = CaptureSettings()
        settings.maxTextBytes = 20
        let bigRTF = Data(repeating: 65, count: 100)
        let clip = try #require(decide(FakePasteboard().set(string: "short", extra: [PasteboardTypes.rtf: bigRTF]), settings: settings).clip)
        #expect(clip.content.plainText == "short")
        #expect(clip.content.rtf == nil)
    }

    @Test func ownChangeCountMemoryIsBounded() {
        let pb = FakePasteboard()
        let monitor = PasteboardMonitor(source: pb, sourceApp: { nil }) { _ in }
        for i in 0..<1_000 { monitor.markOwnChange(i) }
        // No crash or unbounded growth; the most recent own change is still recognised.
        monitor.pollNow()
        pb.set(string: "mine")
        monitor.markOwnChange(pb.changeCount)
        #expect(monitor.pollNow()?.skipReason == .ownWrite)
    }

    @Test func emptyPasteboardIsSkipped() {
        #expect(decide(FakePasteboard().set()).clip == nil)
    }
}

@Suite("Bulk delete")
struct BulkDeleteTests {
    @Test func removesOnlyTheChosenItemsIncludingPinned() {
        var history = ClipHistory()
        let a = history.upsert(decide(FakePasteboard().set(string: "a")).clip!).item
        let b = history.upsert(decide(FakePasteboard().set(string: "b")).clip!).item
        let c = history.upsert(decide(FakePasteboard().set(string: "c")).clip!).item
        history.setPinned(id: b.id, true)
        let removed = history.remove(ids: [a.id, b.id, UUID()])
        #expect(Set(removed.map(\.id)) == [a.id, b.id])
        #expect(history.items.map(\.id) == [c.id])
    }

    @Test func emptySelectionRemovesNothing() {
        var history = ClipHistory()
        history.upsert(decide(FakePasteboard().set(string: "a")).clip!)
        #expect(history.remove(ids: []).isEmpty)
        #expect(history.items.count == 1)
    }

    @Test func bulkDeleteRemovesFilesFromTheStore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-bulk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        var history = ClipHistory()
        var ids: [UUID] = []
        for i in 0..<5 {
            let item = history.upsert(decide(FakePasteboard().set(string: "item \(i)")).clip!).item
            try await store.save(item)
            ids.append(item.id)
        }
        await store.delete(ids: ids.prefix(3))
        #expect(await store.loadAll().count == 2)
    }
}

@Suite("E-mail addresses")
struct EmailTests {
    @Test(arguments: ["someone@example.com", "  someone.name+tag@example.co.uk\n"])
    func plainEmailIsTextAndKeepsExactText(email: String) throws {
        let clip = try #require(decide(FakePasteboard().set(string: email)).clip)
        #expect(clip.kind == .text)
        #expect(clip.content.plainText == email)
        #expect(clip.content.url == nil)
    }

    @Test func explicitMailtoIsStillALink() throws {
        let clip = try #require(decide(FakePasteboard().set(string: "mailto:someone@example.com")).clip)
        #expect(clip.kind == .link)
        #expect(clip.content.plainText == "mailto:someone@example.com")
    }

    @Test func linkPreviewShowsTheCopiedText() {
        let meta = ClipMetadata(kind: .link, createdAt: .now, lastUsedAt: .now, source: nil, byteCount: 10)
        let item = ClipItem(metadata: meta, content: ClipContent(plainText: "someone@example.com", url: "mailto:someone@example.com"), contentHash: "h")
        #expect(item.previewLine == "someone@example.com")
    }
}

@Suite("Screenshot clips")
struct ScreenshotClipTests {
    @Test func imageClipFromFileData() {
        let clip = ClipCapturer.imageClip(data: onePixelPNG, type: PasteboardTypes.png,
                                          source: SourceApp(bundleIdentifier: "com.apple.screencaptureui", name: "Screenshot"))
        #expect(clip.kind == .image)
        #expect(clip.content.imagePixelWidth == 1)
        #expect(clip.source?.name == "Screenshot")
        var history = ClipHistory()
        history.upsert(clip)
        history.upsert(clip) // the same screenshot twice is one item
        #expect(history.items.count == 1)
    }
}
