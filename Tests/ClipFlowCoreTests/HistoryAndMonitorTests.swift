import Foundation
import os
import Testing
@testable import ClipFlowCore

@Suite("De-duplication")
struct DeduplicationTests {
    private func clip(_ text: String, source: String? = nil) -> CapturedClip {
        decide(FakePasteboard().set(string: text), source: source.map { SourceApp(bundleIdentifier: $0, name: $0) }).clip!
    }

    @Test func copyingTheSameTextAgainMovesItToTheTop() {
        var history = ClipHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let first = history.upsert(clip("alpha"), now: t0).item
        history.upsert(clip("beta"), now: t0 + 1)
        let again = history.upsert(clip("alpha", source: "com.apple.Notes"), now: t0 + 2)

        guard case .updated(let item) = again else { Issue.record("expected update"); return }
        #expect(item.id == first.id)
        #expect(history.items.count == 2)
        #expect(history.items.first?.id == first.id)
        #expect(history.items.first?.metadata.lastUsedAt == t0 + 2)
        #expect(history.items.first?.metadata.createdAt == t0)
        #expect(history.items.first?.metadata.source?.bundleIdentifier == "com.apple.Notes")
    }

    @Test func normalizationCatchesWhitespaceAndUnicodeVariants() {
        var history = ClipHistory()
        history.upsert(clip("café"))
        history.upsert(clip("cafe\u{301}\n"))   // decomposed é + trailing newline
        history.upsert(clip("  café  "))
        #expect(history.items.count == 1)
    }

    @Test func differentContentIsNotMerged() {
        var history = ClipHistory()
        history.upsert(clip("Alpha"))
        history.upsert(clip("alpha"))
        #expect(history.items.count == 2)
    }

    @Test func textAndLinkWithSameCharactersStaySeparateKinds() {
        let a = ContentHasher.hash(kind: .text, content: ClipContent(plainText: "x"), imageData: nil)
        let b = ContentHasher.hash(kind: .link, content: ClipContent(url: "x"), imageData: nil)
        #expect(a != b)
    }

    @Test func identicalImagesDeduplicate() {
        var history = ClipHistory()
        let image = decide(FakePasteboard().set(extra: [PasteboardTypes.png: onePixelPNG])).clip!
        history.upsert(image)
        history.upsert(image)
        #expect(history.items.count == 1)
    }

    @Test func cutIsTreatedExactlyLikeCopy() {
        // Cmd+X and Cmd+C both just write the pasteboard; the monitor cannot and need not tell them apart.
        var history = ClipHistory()
        history.upsert(clip("moved text"))   // "cut"
        history.upsert(clip("moved text"))   // "copy"
        #expect(history.items.count == 1)
    }
}

@Suite("Pasteboard monitor")
struct MonitorTests {
    private final class Sink: Sendable {
        let clips = OSAllocatedUnfairLock(initialState: [CapturedClip]())
        var count: Int { clips.withLock { $0.count } }
    }

    private func makeMonitor(_ pb: FakePasteboard, sink: Sink) -> PasteboardMonitor {
        PasteboardMonitor(source: pb, sourceApp: { SourceApp(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit") }) { clip in
            sink.clips.withLock { $0.append(clip) }
        }
    }

    @Test func capturesOnlyWhenChangeCountChanges() {
        let pb = FakePasteboard().set(string: "already there before launch")
        let sink = Sink()
        let monitor = makeMonitor(pb, sink: sink)

        #expect(monitor.pollNow() != nil) // first poll establishes the baseline
        #expect(monitor.pollNow() == nil) // unchanged
        pb.set(string: "new copy")
        #expect(monitor.pollNow()?.clip?.content.plainText == "new copy")
        #expect(monitor.pollNow() == nil)
        #expect(sink.count == 2)
    }

    @Test func startIgnoresContentCopiedBeforeLaunch() async throws {
        let pb = FakePasteboard().set(string: "old")
        let sink = Sink()
        let monitor = PasteboardMonitor(source: pb, interval: 0.05, sourceApp: { nil }) { clip in
            sink.clips.withLock { $0.append(clip) }
        }
        monitor.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(sink.count == 0)
        pb.set(string: "fresh")
        try await Task.sleep(for: .milliseconds(300))
        monitor.stop()
        #expect(sink.clips.withLock { $0.map(\.content.plainText) } == ["fresh"])
    }

    @Test func pausedMonitorDoesNotCaptureAndDoesNotCatchUpLater() {
        let pb = FakePasteboard()
        let sink = Sink()
        let monitor = makeMonitor(pb, sink: sink)
        monitor.pollNow()

        monitor.setPaused(true)
        pb.set(string: "copied while paused")
        #expect(monitor.pollNow()?.skipReason == .paused)
        monitor.setPaused(false)
        #expect(monitor.pollNow() == nil)
        #expect(sink.count == 0)
    }

    @Test func ownChangeCountIsSkipped() {
        let pb = FakePasteboard()
        let sink = Sink()
        let monitor = makeMonitor(pb, sink: sink)
        monitor.pollNow()
        pb.set(string: "written by ClipFlow")
        monitor.markOwnChange(pb.changeCount)
        #expect(monitor.pollNow()?.skipReason == .ownWrite)
        #expect(sink.count == 0)
    }

    @Test func settingsUpdatesApply() {
        let pb = FakePasteboard()
        let sink = Sink()
        let monitor = makeMonitor(pb, sink: sink)
        monitor.pollNow()
        var settings = CaptureSettings()
        settings.ignoredBundleIdentifiers = ["com.apple.TextEdit"]
        monitor.update(settings: settings)
        pb.set(string: "from TextEdit")
        #expect(monitor.pollNow()?.skipReason == .ignoredApp)
    }
}

@Suite("Preview line")
struct PreviewLineTests {
    @Test func collapsesWhitespaceAndTruncates() {
        #expect(ClipItem.singleLine("  a\n\n b\tc  ", limit: 100) == "a b c")
        let long = ClipItem.singleLine(String(repeating: "x", count: 1_000), limit: 10)
        #expect(long == String(repeating: "x", count: 10) + "…")
    }
}
