import AppKit
import ClipFlowCore
import SwiftUI

/// Read-only, selectable text preview backed by NSTextView.
///
/// SwiftUI `Text` lays out its whole string on every update (about 25 ms for 20,000 characters),
/// which made typing in the search field lag. NSTextView lays out lazily (only what is visible),
/// so even very long clips preview instantly. It is also fully accessible to VoiceOver.
struct PreviewTextView: NSViewRepresentable {
    let text: String
    let query: SearchQuery
    /// Cache key, so the text storage is only replaced when the item or query changes.
    let identity: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 8, height: 10)
            textView.layoutManager?.allowsNonContiguousLayout = true
            // Clipboard content is untrusted: never turn it into clickable links or data detectors.
            textView.isAutomaticLinkDetectionEnabled = false
            textView.isAutomaticDataDetectionEnabled = false
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.setAccessibilityLabel(String(localized: "Item text"))
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.identity != identity, let textView = scroll.documentView as? NSTextView else { return }
        context.coordinator.identity = identity
        textView.textStorage?.setAttributedString(Self.attributed(text, query: query))
        textView.scrollToBeginningOfDocument(nil)
        // Scroll to the first match so search results are visible in long text.
        if !query.isEmpty, let first = query.tokens.first {
            let range = (text as NSString).range(of: first, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
            if range.location != NSNotFound { textView.scrollRangeToVisible(range) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var identity: String?
    }

    /// AppKit attributes: matches bold + underlined (never color alone) with a light tint.
    static func attributed(_ text: String, query: SearchQuery) -> NSAttributedString {
        let font = NSFont.preferredFont(forTextStyle: .body)
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ])
        guard !query.isEmpty else { return result }
        let ns = text as NSString
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var count = 0
        for token in query.tokens {
            var search = NSRange(location: 0, length: ns.length)
            while count < 2_000, search.length > 0 {
                let found = ns.range(of: token, options: options, range: search)
                guard found.location != NSNotFound, found.length > 0 else { break }
                result.addAttributes([
                    .font: bold,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35),
                ], range: found)
                count += 1
                let next = found.location + found.length
                search = NSRange(location: next, length: ns.length - next)
            }
        }
        return result
    }
}
