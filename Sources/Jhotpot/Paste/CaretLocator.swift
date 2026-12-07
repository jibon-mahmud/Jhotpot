import AppKit
import ApplicationServices

/// Finds the text cursor of the focused field in the frontmost app via the Accessibility API.
/// Only used to position the panel; returns nil without the Accessibility permission or if the app
/// doesn't expose its caret.
@MainActor
enum CaretLocator {
    /// Caret rectangle in Cocoa screen coordinates (origin bottom-left of the primary screen).
    static func caretRect() -> NSRect? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement // swiftlint:disable:this force_cast

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue else { return nil }

        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &boundsValue
        ) == .success, let boundsValue, CFGetTypeID(boundsValue) == AXValueGetTypeID() else { return nil }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect), // swiftlint:disable:this force_cast
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect != .zero else { return nil }

        // AX uses top-left origin on the primary screen; Cocoa uses bottom-left.
        guard let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: max(rect.width, 1), height: max(rect.height, 1))
    }
}
