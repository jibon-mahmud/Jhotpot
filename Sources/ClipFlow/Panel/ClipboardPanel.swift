import AppKit
import SwiftUI

/// Hosts the panel's SwiftUI content and accepts the *first* click.
///
/// The panel is often on screen without being the key window (restored from the bubble, pinned while you
/// type elsewhere). By default AppKit then uses the first click only to focus the window, so an item
/// needed a double-click to paste. Accepting first mouse makes a single click paste every time.
/// Marks views that move or resize the window (drag bar, resize grip).
protocol WindowChromeView: NSView {}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A Spotlight-style floating panel that takes keyboard focus *without activating ClipFlow*.
///
/// `.nonactivatingPanel` is the key detail: the app you were typing in stays frontmost and keeps its
/// focused text field, so after you pick an item the paste lands exactly where you were.
final class ClipboardPanel: NSPanel {
    /// Gets first look at key presses (arrows, Return, Esc, shortcuts). Return true to consume.
    var keyHandler: ((NSEvent) -> Bool)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            // .resizable on a borderless window gives edge and corner resizing without a title bar.
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        // Show on every Space and over full-screen apps; don't appear in Cmd+` cycling or Mission Control.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        // Moved by dragging the grab bar / empty areas (see WindowDragHandle), not by arbitrary content.
        isMovable = true
        isMovableByWindowBackground = false
        minSize = Self.minimumSize
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none
        setAccessibilityRole(.window)
        setAccessibilitySubrole(.floatingWindow)
        setAccessibilityLabel(String(localized: "Clipboard history"))
    }

    static let minimumSize = NSSize(width: 380, height: 300)

    /// Gives keyboard focus back to the app underneath without hiding the panel
    /// (used by the pinned overlay after pasting, and by Esc while pinned).
    func releaseKeyboardFocus() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    // Borderless windows refuse key status by default; the search field needs it.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isComposingText, keyHandler?(event) == true {
            return
        }
        // The panel is often visible without being key (restored from the bubble, pinned while you type
        // elsewhere). AppKit would then spend the first click on focusing the window, and SwiftUI's list
        // rows (inside its own scroll view) don't accept that "first mouse", so items needed a double-click.
        // Becoming key *before* the click is processed lets one click act immediately. Because the panel
        // is non-activating, the app you are working in stays frontmost.
        // Moving or resizing (drag bar, resize grip, window edges) must not take the keyboard away from
        // the app you are typing in, so those clicks skip this.
        if !isKeyWindow, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           !isWindowChromeClick(at: event.locationInWindow) {
            makeKey()
        }
        super.sendEvent(event)
    }

    /// A click on the edges (resizing) or on a drag/resize handle.
    private func isWindowChromeClick(at point: NSPoint) -> Bool {
        let edge: CGFloat = 5
        if point.x < edge || point.y < edge || point.x > frame.width - edge || point.y > frame.height - edge {
            return true
        }
        let hit = contentView?.hitTest(point)
        return sequence(first: hit, next: { $0?.superview }).contains { $0 is WindowChromeView }
    }

    /// True while an input method (e.g. Japanese or Chinese) is composing text in the search field;
    /// Return and arrows then belong to the input method.
    private var isComposingText: Bool {
        (firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }
}
