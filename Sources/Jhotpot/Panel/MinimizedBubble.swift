import AppKit
import Combine
import SwiftUI

/// What the panel minimizes into: a floating **bubble** (28–52 pt) or a slim **edge tab**.
///
/// - Click restores the panel; right-click shows a menu; hovering can show a peek of recent items.
/// - Drag the bubble anywhere (it stays where dropped). Drag the tab and it becomes a rounded pill that
///   turns upright near the side edges and flat near the bottom; let go and it snaps to the nearest
///   left, right or bottom edge, flat side against the edge.
/// - While not hovered it fades to the "Fade when idle" opacity.
/// - Never becomes key, so clicking it never takes keyboard focus away from the field you type in.
@MainActor
final class MinimizedBubble {
    static let tabThickness: CGFloat = 14
    static let tabLength: CGFloat = 56
    private static let margin: CGFloat = 10

    private let settings: AppSettings
    private var panel: NSPanel?
    private var view: BubbleView?
    private var cancellables: Set<AnyCancellable> = []
    private weak var screen: NSScreen?
    /// Hidden for a while (full-screen app), but still the minimized state.
    private var suppressed = false

    var onClick: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onMenu: ((NSEvent, NSView) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        // Any minimized setting changes the bubble live.
        settings.objectWillChange
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.relayout(animated: true) }
            .store(in: &cancellables)
    }

    var isVisible: Bool { panel?.isVisible ?? false }
    var isShown: Bool { isVisible || suppressed }
    var frame: NSRect? { panel?.frame }
    var currentScreen: NSScreen? { panel?.screen ?? screen }

    func show(on screen: NSScreen, hiddenFromSharing: Bool, appearance: NSAppearance?) {
        self.screen = screen
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.sharingType = hiddenFromSharing ? .none : .readOnly
        panel.appearance = appearance
        suppressed = false
        // Size and place it *before* it appears (relayout only touches a bubble already on screen).
        apply(to: panel, on: screen, animated: false)
        if DisplayAccessibility.reduceMotion {
            panel.alphaValue = idleAlpha
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().alphaValue = idleAlpha
            }
        }
    }

    func hide() {
        suppressed = false
        panel?.orderOut(nil)
    }

    /// Steps aside (full-screen app) or comes back, without leaving the minimized state.
    func setSuppressed(_ value: Bool) {
        guard let panel else { return }
        if value, panel.isVisible {
            suppressed = true
            panel.orderOut(nil)
        } else if !value, suppressed {
            suppressed = false
            panel.alphaValue = idleAlpha
            panel.orderFrontRegardless()
        }
    }

    /// Bubble and edge tab both use the "Fade when idle" setting.
    private var idleAlpha: CGFloat { CGFloat(settings.idleOpacity) }

    // MARK: Geometry

    private var isTab: Bool { settings.minimizedLook == .tab }
    private var bubbleSide: CGFloat { CGFloat(settings.bubbleSize.rounded()) }
    /// The hover × scales with the bubble: about 38% of its size, 12–20 pt.
    var closeSize: CGFloat { min(20, max(12, (bubbleSide * 0.38).rounded())) }
    /// Room above and to the right of the bubble for the ×.
    private var overhang: CGFloat { (closeSize * 0.38).rounded(.up) }

    /// Window frame for the current settings on `screen`.
    func targetFrame(on screen: NSScreen) -> NSRect {
        let area = screen.visibleFrame
        if isTab {
            let edge = settings.tabEdge, along = CGFloat(settings.tabAlong)
            let (w, h) = edge == .bottom ? (Self.tabLength, Self.tabThickness) : (Self.tabThickness, Self.tabLength)
            switch edge {
            case .right, .left:
                let y = area.maxY - along * area.height - h / 2
                let clampedY = min(max(y, area.minY + Self.margin), area.maxY - h - Self.margin)
                return NSRect(x: edge == .right ? area.maxX - w : area.minX, y: clampedY, width: w, height: h)
            case .bottom:
                // Flush with the very bottom of the screen (not the top of the Dock).
                let x = area.minX + along * area.width - w / 2
                return NSRect(x: min(max(x, area.minX + Self.margin), area.maxX - w - Self.margin), y: screen.frame.minY, width: w, height: h)
            }
        }
        let side = bubbleSide + overhang
        let size = NSSize(width: side, height: side)
        if settings.bubblePosition == .custom, let origin = settings.bubbleOrigin.map(NSPointFromString) {
            let rect = NSRect(origin: origin, size: size)
            if let target = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) }) {
                return Self.clamp(rect, to: target.visibleFrame)
            }
        }
        let m = Self.margin, w = side, h = side
        let origin: NSPoint
        switch settings.bubblePosition {
        case .rightCenter, .custom: origin = NSPoint(x: area.maxX - w - m, y: area.midY - h / 2)
        case .leftCenter: origin = NSPoint(x: area.minX + m, y: area.midY - h / 2)
        case .topRight: origin = NSPoint(x: area.maxX - w - m, y: area.maxY - h - m)
        case .bottomRight: origin = NSPoint(x: area.maxX - w - m, y: area.minY + m)
        case .topLeft: origin = NSPoint(x: area.minX + m, y: area.maxY - h - m)
        case .bottomLeft: origin = NSPoint(x: area.minX + m, y: area.minY + m)
        }
        return NSRect(origin: origin, size: size)
    }

    static func clamp(_ rect: NSRect, to bounds: NSRect) -> NSRect {
        var r = rect
        r.origin.x = min(max(r.minX, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.minY, bounds.minY), bounds.maxY - r.height)
        return r
    }

    /// Applies the current settings (look, size, position, fade) to a visible bubble.
    func relayout(animated: Bool) {
        guard let panel, panel.isVisible, let view, !view.isDragging,
              let screen = panel.screen ?? screen ?? NSScreen.main else { return }
        apply(to: panel, on: screen, animated: animated)
    }

    private func apply(to panel: NSPanel, on screen: NSScreen, animated: Bool) {
        guard let view else { return }
        let frame = targetFrame(on: screen)
        view.configure(isTab: isTab, edge: settings.tabEdge, bubbleSide: bubbleSide, closeSize: closeSize, overhang: overhang)
        // The bottom tab sits on the screen's bottom edge, so it must float above the Dock.
        panel.level = (isTab && settings.tabEdge == .bottom) ? .statusBar : .floating
        if animated && !DisplayAccessibility.reduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().setFrame(frame, display: true) }
        } else {
            panel.setFrame(frame, display: true)
        }
        if !view.isHovered { panel.alphaValue = idleAlpha }
    }

    // MARK: Drag results

    fileprivate func bubbleDropped(at origin: NSPoint) {
        settings.bubbleOrigin = NSStringFromPoint(origin)
        if settings.bubblePosition != .custom { settings.bubblePosition = .custom }
    }

    /// The nearest left/right/bottom edge of the screen under `point`.
    fileprivate func nearestEdge(to point: NSPoint) -> (TabEdge, NSScreen) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? panel?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let a = screen.visibleFrame
        let distances: [(TabEdge, CGFloat)] = [(.left, point.x - a.minX), (.right, a.maxX - point.x), (.bottom, point.y - a.minY)]
        return (distances.min { $0.1 < $1.1 }!.0, screen)
    }

    fileprivate func tabDropped(center: NSPoint) {
        let (edge, screen) = nearestEdge(to: center)
        let a = screen.visibleFrame
        let along = edge == .bottom ? (center.x - a.minX) / a.width : (a.maxY - center.y) / a.height
        self.screen = screen
        settings.tabEdge = edge
        settings.tabAlong = Double(min(1, max(0, along)))
        settings.tabDragged = true
        relayout(animated: true)
    }

    fileprivate func hoverChanged(_ hovering: Bool) {
        guard let panel else { return }
        let target: CGFloat = hovering ? 1 : idleAlpha
        if DisplayAccessibility.reduceMotion { panel.alphaValue = target }
        else { NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = target } }
        onHover?(hovering)
    }

    private func makePanel() -> NSPanel {
        let panel = BubblePanel(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        let view = BubbleView(owner: self)
        panel.contentView = view
        self.view = view
        return panel
    }

    private final class BubblePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
}

/// Draws the bubble or tab, handles click vs. drag, the hover ×, fade and right-click.
@MainActor
private final class BubbleView: NSView {
    private weak var owner: MinimizedBubble?
    private let effect = NSVisualEffectView()
    private let icon = NSImageView()
    private let closeButton = NSButton()
    private var isTab = false
    private var edge: TabEdge = .right
    private var bubbleSide: CGFloat = 36
    private var closeSize: CGFloat = 14
    private var overhang: CGFloat = 6
    private var mouseDownPoint: NSPoint?
    private var originAtMouseDown: NSPoint = .zero
    private(set) var isDragging = false
    private(set) var isHovered = false
    private let dragThreshold: CGFloat = 3

    init(owner: MinimizedBubble) {
        self.owner = owner
        super.init(frame: .zero)
        wantsLayer = true
        effect.wantsLayer = true
        effect.layer?.masksToBounds = true
        effect.layer?.cornerCurve = .continuous
        addSubview(effect)
        icon.image = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: String(localized: "Remove bubble"))
        closeButton.imageScaling = .scaleProportionallyUpOrDown
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.isHidden = true
        closeButton.toolTip = String(localized: "Remove the bubble (history is kept; ⌥V opens Jhotpot again)")
        addSubview(closeButton)

        toolTip = String(localized: "Click to open Jhotpot (⌥V). Drag to move. Right-click for options.")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: "Open Jhotpot"))
        setAccessibilityHelp(String(localized: "Restores the clipboard panel. Drag to move. Right-click for options."))
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: String(localized: "Remove")) { [weak self] in self?.owner?.onClose?(); return true },
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(isTab: Bool, edge: TabEdge, bubbleSide: CGFloat, closeSize: CGFloat, overhang: CGFloat) {
        self.isTab = isTab
        self.edge = edge
        self.bubbleSide = bubbleSide
        self.closeSize = closeSize
        self.overhang = overhang
        DisplayAccessibility.apply(to: effect, material: .hudWindow)
        let highContrast = DisplayAccessibility.increaseContrast
        effect.layer?.borderWidth = highContrast ? 1.5 : 0.5
        effect.layer?.borderColor = (highContrast ? NSColor.labelColor : NSColor.separatorColor).cgColor
        closeButton.symbolConfiguration = .init(pointSize: closeSize * 0.8, weight: .semibold)
            .applying(.init(paletteColors: [.white, .secondaryLabelColor]))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if isTab {
            effect.frame = bounds
            let pill = isDragging
            effect.layer?.cornerRadius = pill ? min(bounds.width, bounds.height) / 2 : 10
            // Rounded only on the side facing the screen, flat against the edge (all corners while dragging).
            let edgeCorners: CACornerMask = switch edge {
            case .right: [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            case .left: [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            case .bottom: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            }
            effect.layer?.maskedCorners = pill
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner] : edgeCorners
            // The icon fits the tab's narrow side and stays centred.
            let side = min(bounds.width, bounds.height) - 4
            icon.frame = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
            icon.alphaValue = 1 // always visible, like the bubble's
            closeButton.isHidden = true
        } else {
            let rect = NSRect(x: 0, y: 0, width: bubbleSide, height: bubbleSide)
            effect.frame = rect
            effect.layer?.cornerRadius = bubbleSide * 0.28
            effect.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            icon.frame = rect.insetBy(dx: bubbleSide * 0.24, dy: bubbleSide * 0.24)
            icon.alphaValue = 1
            closeButton.frame = NSRect(x: bounds.maxX - closeSize, y: bounds.maxY - closeSize, width: closeSize, height: closeSize)
        }
    }

    override func accessibilityPerformPress() -> Bool { owner?.onClick?(); return true }

    // Hover
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if !isTab { closeButton.isHidden = false }
        needsLayout = true
        owner?.hoverChanged(true)
    }
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        closeButton.isHidden = true
        needsLayout = true
        owner?.hoverChanged(false)
    }
    @objc private func closeTapped() { closeButton.isHidden = true; owner?.onClose?() }

    // Right-click
    override func rightMouseDown(with event: NSEvent) { owner?.onMenu?(event, self) }
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    // Click vs. drag
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { owner?.onMenu?(event, self); return }
        mouseDownPoint = NSEvent.mouseLocation
        originAtMouseDown = window?.frame.origin ?? .zero
        isDragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, let window, let owner else { return }
        let now = NSEvent.mouseLocation
        if !isDragging && hypot(now.x - start.x, now.y - start.y) < dragThreshold { return }
        if !isDragging { isDragging = true; closeButton.isHidden = true; owner.onHover?(false) }
        if isTab {
            // A rounded pill that follows the pointer, upright near the sides and flat near the bottom.
            let (nearest, screen) = owner.nearestEdge(to: now)
            edge = nearest
            let (w, h) = nearest == .bottom ? (MinimizedBubble.tabLength, MinimizedBubble.tabThickness)
                                            : (MinimizedBubble.tabThickness, MinimizedBubble.tabLength)
            let frame = MinimizedBubble.clamp(NSRect(x: now.x - w / 2, y: now.y - h / 2, width: w, height: h), to: screen.visibleFrame)
            window.setFrame(frame, display: true)
            needsLayout = true
        } else {
            var origin = NSPoint(x: originAtMouseDown.x + now.x - start.x, y: originAtMouseDown.y + now.y - start.y)
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(now, $0.frame, false) }) {
                origin = MinimizedBubble.clamp(NSRect(origin: origin, size: window.frame.size), to: screen.visibleFrame).origin
            }
            window.setFrameOrigin(origin)
        }
    }
    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard let owner else { return }
        if isDragging {
            isDragging = false
            needsLayout = true
            if isTab, let frame = window?.frame { owner.tabDropped(center: NSPoint(x: frame.midX, y: frame.midY)) }
            else if let origin = window?.frame.origin { owner.bubbleDropped(at: origin) }
        } else {
            owner.onClick?()
        }
    }
}

/// SwiftUI rendering of the bubble, for debug snapshots only.
struct BubbleButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "list.clipboard.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Open Jhotpot"))
    }
}
