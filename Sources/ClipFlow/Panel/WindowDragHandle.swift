import AppKit
import SwiftUI

/// An area that moves its window when dragged (the panel has no title bar).
/// Clicks on controls placed above it (text field, buttons) still go to those controls.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView, WindowChromeView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func accessibilityRole() -> NSAccessibility.Role? { .unknown }
        override func isAccessibilityElement() -> Bool { false }
    }
}

/// The small grab bar at the top of the panel: a visible hint that the panel can be dragged.
struct PanelGrabber: View {
    var body: some View {
        ZStack {
            WindowDragHandle()
            Capsule()
                .fill(Color.secondaryText.opacity(0.45))
                .frame(width: 36, height: 4)
                .allowsHitTesting(false)
        }
        .frame(height: 12)
        .help(String(localized: "Drag to move. Drag an edge or corner to resize."))
        .accessibilityHidden(true)
    }
}

/// A corner grip that resizes the window by dragging (keeps the top-left corner in place).
/// Edge and corner resizing also works on the panel itself; this is the always-visible handle.
struct WindowResizeGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { GripView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class GripView: NSView, WindowChromeView {
        private var startMouse: NSPoint = .zero
        private var startFrame: NSRect = .zero

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            startMouse = NSEvent.mouseLocation
            startFrame = window?.frame ?? .zero
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let mouse = NSEvent.mouseLocation
            let minSize = window.minSize
            let width = max(minSize.width, startFrame.width + (mouse.x - startMouse.x))
            let height = max(minSize.height, startFrame.height - (mouse.y - startMouse.y))
            // Keep the top-left corner fixed (screen coordinates grow upwards).
            let frame = NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height)
            window.setFrame(frame, display: true)
        }

        override func mouseUp(with event: NSEvent) {
            if let window { NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window) }
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
        }

        override func draw(_ dirtyRect: NSRect) {
            // Three short diagonal lines, like the classic macOS resize grip.
            NSColor.clipFlowSecondaryText.withAlphaComponent(0.55).setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1
            for offset in stride(from: CGFloat(3), through: 11, by: 4) {
                path.move(to: NSPoint(x: bounds.maxX - offset, y: bounds.minY + 2))
                path.line(to: NSPoint(x: bounds.maxX - 2, y: bounds.minY + offset))
            }
            path.stroke()
        }

        override func isAccessibilityElement() -> Bool { false }
    }
}
