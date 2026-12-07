import Foundation
import Testing
@testable import ClipFlowCore

@Suite("Search")
struct SearchTests {
    private func items(_ texts: [String], source: String? = nil) -> [ClipItem] {
        var history = ClipHistory()
        for (i, text) in texts.enumerated() {
            let src = source.map { SourceApp(bundleIdentifier: "x.\($0)", name: $0) }
            history.upsert(decide(FakePasteboard().set(string: text), source: src).clip!, now: Date(timeIntervalSince1970: Double(i)))
        }
        return history.items
    }

    private func search(_ query: String, in items: [ClipItem]) -> [String] {
        var index = SearchIndex()
        index.update(with: items)
        return index.filter(items, query: SearchQuery(query)).compactMap(\.content.plainText)
    }

    @Test func caseInsensitive() {
        #expect(search("HELLO", in: items(["hello world", "goodbye"])) == ["hello world"])
    }

    @Test func diacriticInsensitive() {
        #expect(search("cafe", in: items(["Café au lait", "tea"])) == ["Café au lait"])
        #expect(search("crème", in: items(["creme brulee"])) == ["creme brulee"])
    }

    @Test func allWordsMustMatchInAnyOrder() {
        let all = items(["red apple pie", "green apple", "red car"])
        #expect(search("pie red", in: all) == ["red apple pie"])
        #expect(Set(search("apple", in: all)) == ["red apple pie", "green apple"])
    }

    @Test func emptyQueryReturnsEverything() {
        #expect(search("   ", in: items(["a", "b"])).count == 2)
    }

    @Test func matchesSourceAppName() {
        let all = items(["something"], source: "Safari")
        #expect(search("safari", in: all) == ["something"])
    }

    @Test func matchesUrlsAndFileNames() throws {
        let link = decide(FakePasteboard().set(string: "https://developer.apple.com/documentation")).clip!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Quarterly Report.pdf")
        let file = decide(FakePasteboard().set(files: [tmp])).clip!
        var history = ClipHistory()
        history.upsert(link)
        history.upsert(file)
        var index = SearchIndex()
        index.update(with: history.items)
        #expect(index.filter(history.items, query: SearchQuery("developer.apple")).map(\.kind) == [.link])
        #expect(index.filter(history.items, query: SearchQuery("quarterly")).map(\.kind) == [.file])
    }

    @Test func highlightRangesAreMergedAndOrdered() {
        let text = "Hello hello HÉLLO world"
        let ranges = SearchEngine.highlightRanges(in: text, query: SearchQuery("hello wor"))
        let words = ranges.map { String(text[$0]) }
        #expect(words == ["Hello", "hello", "HÉLLO", "wor"])
    }

    @Test func indexRefreshesWhenContentChanges() {
        var history = ClipHistory()
        let first = history.upsert(decide(FakePasteboard().set(string: "alpha")).clip!).item
        var index = SearchIndex()
        index.update(with: history.items)
        history.remove(id: first.id)
        history.upsert(decide(FakePasteboard().set(string: "beta")).clip!)
        index.update(with: history.items)
        #expect(index.filter(history.items, query: SearchQuery("beta")).count == 1)
        #expect(index.filter(history.items, query: SearchQuery("alpha")).isEmpty)
    }

    @Test func largeHistoryFiltersQuickly() {
        let all = items((0..<1_000).map { "Item number \($0) with some ordinary words in it" })
        var index = SearchIndex()
        index.update(with: all)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for q in ["number 99", "ordinary", "zzz", "item 5"] {
                _ = index.filter(all, query: SearchQuery(q))
            }
        }
        #expect(elapsed < .milliseconds(100))
    }
}
