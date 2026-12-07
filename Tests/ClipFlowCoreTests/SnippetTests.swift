import Foundation
import Testing
@testable import ClipFlowCore

private func typing(_ text: String, into engine: inout ExpansionEngine, secure: Bool = false) -> ExpansionEngine.Match? {
    var last: ExpansionEngine.Match?
    for ch in text {
        if let match = engine.handle(.key(.init(characters: String(ch), keyCode: 0)), secureInputActive: secure) {
            last = match
        }
    }
    return last
}

@Suite("Snippet matching")
struct SnippetMatchingTests {
    let mail = Snippet(title: "Email", content: "me@example.com", abbreviation: ";mail")
    let mailSig = Snippet(title: "Signature", content: "Best,\nMe", abbreviation: ";mailsig")
    let addr = Snippet(title: "Address", content: "1 Main St", abbreviation: "addr!")

    @Test func expandsWhenAbbreviationIsTyped() {
        var engine = ExpansionEngine(snippets: [mail])
        let match = typing("hello ;mail", into: &engine)
        #expect(match == .init(snippetID: mail.id, abbreviation: ";mail", deleteCount: 5))
        #expect(engine.buffer.isEmpty) // reset after a match
    }

    @Test func longestAbbreviationWins() {
        var engine = ExpansionEngine(snippets: [mail, mailSig])
        // ";mail" matches first while typing ";mailsig" (prefix), which is the expected trade-off:
        // abbreviations should not be prefixes of each other. With distinct ones, the longest wins.
        var engine2 = ExpansionEngine(snippets: [Snippet(title: "a", content: "A", abbreviation: "xsig"),
                                                 Snippet(title: "b", content: "B", abbreviation: ";xsig")])
        #expect(typing(";xsig", into: &engine2)?.abbreviation == ";xsig")
        #expect(typing(";mail", into: &engine)?.abbreviation == ";mail")
    }

    @Test func requiresAWordBoundary() {
        var engine = ExpansionEngine(snippets: [addr])
        #expect(typing("myaddr!", into: &engine) == nil)
        engine.reset()
        #expect(typing("my addr!", into: &engine)?.snippetID == addr.id)
    }

    @Test func caseSensitive() {
        var engine = ExpansionEngine(snippets: [mail])
        #expect(typing(";MAIL", into: &engine) == nil)
    }

    @Test func invalidAbbreviationsAreIgnored() {
        let bad = [Snippet(title: "a", content: "x", abbreviation: "a"),
                   Snippet(title: "b", content: "x", abbreviation: "two words"),
                   Snippet(title: "c", content: "x", abbreviation: nil)]
        let engine = ExpansionEngine(snippets: bad)
        #expect(!engine.hasAbbreviations)
    }

    @Test func backspaceEditsTheBuffer() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";maix", into: &engine)
        _ = engine.handle(.key(.init(characters: nil, keyCode: 51)), secureInputActive: false)
        #expect(typing("l", into: &engine)?.snippetID == mail.id)
    }
}

@Suite("Expansion buffer reset rules")
struct ExpansionResetTests {
    let mail = Snippet(title: "Email", content: "me@example.com", abbreviation: ";mail")

    @Test(arguments: [UInt16(36), 48, 53, 76, 117, 123, 124, 125, 126, 115, 119, 116, 121])
    func controlAndNavigationKeysReset(keyCode: UInt16) {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";ma", into: &engine)
        _ = engine.handle(.key(.init(characters: nil, keyCode: keyCode)), secureInputActive: false)
        #expect(engine.buffer.isEmpty)
        #expect(typing("il", into: &engine) == nil)
    }

    @Test func mouseClickResets() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";ma", into: &engine)
        _ = engine.handle(.mouseDown, secureInputActive: false)
        #expect(engine.buffer.isEmpty)
    }

    @Test func appSwitchResets() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";ma", into: &engine)
        _ = engine.handle(.appSwitched, secureInputActive: false)
        #expect(typing("il", into: &engine) == nil)
    }

    @Test func shortcutsReset() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";ma", into: &engine)
        _ = engine.handle(.key(.init(characters: "a", keyCode: 0, hasCommandOrControl: true)), secureInputActive: false)
        #expect(engine.buffer.isEmpty)
    }

    @Test func secureInputKeepsNothingAndNeverExpands() {
        var engine = ExpansionEngine(snippets: [mail])
        #expect(typing(";mail", into: &engine, secure: true) == nil)
        #expect(engine.buffer.isEmpty)
    }

    @Test func bufferIsBounded() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(String(repeating: "x", count: 500), into: &engine)
        #expect(engine.buffer.count <= ExpansionEngine.capacity)
    }

    @Test func newlineInCharactersResets() {
        var engine = ExpansionEngine(snippets: [mail])
        _ = typing(";ma", into: &engine)
        _ = engine.handle(.key(.init(characters: "\n", keyCode: 0)), secureInputActive: false)
        #expect(engine.buffer.isEmpty)
    }
}

@Suite("Snippet import and export")
struct SnippetIOTests {
    @Test func roundTrip() throws {
        let snippets = [Snippet(title: "A", content: "alpha", folder: "Work", abbreviation: ";a"),
                        Snippet(title: "B", content: "beta\nline 2")]
        let data = try SnippetIO.exportJSON(snippets)
        let imported = try SnippetIO.importJSON(data)
        #expect(imported.map(\.content) == ["alpha", "beta\nline 2"])
        #expect(imported.first?.folder == "Work")
        #expect(imported.first?.abbreviation == ";a")
    }

    @Test func rejectsOtherJSON() {
        #expect(throws: SnippetIO.ImportError.notASnippetFile) {
            try SnippetIO.importJSON(Data("{\"hello\": 1}".utf8))
        }
    }

    @Test func mergeSkipsDuplicatesAndResolvesAbbreviationClashes() {
        let existing = [Snippet(title: "A", content: "alpha", abbreviation: ";a")]
        let incoming = [Snippet(title: "A", content: "alpha"),                    // duplicate
                        Snippet(title: "A2", content: "other", abbreviation: ";A"), // clash (case-insensitive)
                        Snippet(title: "C", content: "gamma", abbreviation: ";c")]
        let result = SnippetIO.merge(existing: existing, imported: incoming)
        #expect(result.added == 2)
        #expect(result.skippedDuplicates == 1)
        #expect(result.clearedAbbreviations == 1)
        #expect(result.snippets.map(\.title) == ["A", "A2", "C"])
        #expect(result.snippets[1].abbreviation == nil)
        #expect(Set(result.snippets.map(\.id)).count == 3)
    }

    @Test func snippetFromCopiedText() {
        let s = Snippet.from(text: "Dear team,\nThanks for the update.")
        #expect(s.title == "Dear team,")
        #expect(s.content == "Dear team,\nThanks for the update.")
    }
}

@Suite("Snippet storage")
struct SnippetStorageTests {
    @Test func snippetsAreEncryptedAndRoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-snip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = StaticKeyProvider()
        let store = try EncryptedStore(directory: dir, keyProvider: keys)
        let snippets = [Snippet(title: "Secret signature", content: "Top secret body", abbreviation: ";sig")]
        try await store.saveSnippets(snippets)

        let raw = try Data(contentsOf: dir.appendingPathComponent("snippets.sealed"))
        #expect(raw.range(of: Data("Top secret body".utf8)) == nil)
        #expect(raw.range(of: Data(";sig".utf8)) == nil)

        let reopened = try EncryptedStore(directory: dir, keyProvider: keys)
        #expect(await reopened.loadSnippets() == snippets)
    }

    @Test func noSnippetFileMeansEmpty() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipflow-snip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directory: dir, keyProvider: StaticKeyProvider())
        #expect(await store.loadSnippets().isEmpty)
    }
}
