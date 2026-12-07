import AppKit

/// A small, non-activating HUD message ("Copied. Press ⌘V to paste.") shown on the screen with the
/// pointer. It never takes focus, so it can't interfere with typing, and needs no notification permission.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    /// - Parameter essential: always shown, even with notifications turned off (e.g. permission problems).
    static func show(_ message: String, symbol: String = "doc.on.clipboard", duration: TimeInterval = 1.8, essential: Bool = false) {
        AccessibilityAnnouncer.announce(message)
        guard essential || AppSettings.shared.notifications else { return }

        let panel = self.panel ?? makePanel()
        self.panel = panel

        let effect = NSVisualEffectView()
        DisplayAccessibility.apply(to: effect, material: .hudWindow)
        effect.wantsLayer = true
        if DisplayAccessibility.increaseContrast {
            effect.layer?.borderWidth = 1.5
            effect.layer?.borderColor = NSColor.labelColor.cgColor
        }
        effect.layer?.cornerRadius = 12
        effect.layer?.cornerCurve = .continuous

        let image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        image.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        image.contentTintColor = .labelColor
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .medium)
        label.textColor = .labelColor
        let stack = NSStackView(views: [image, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
        let size = stack.fittingSize

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.minY + visible.height * 0.22,
                              width: size.width, height: size.height), display: true)

        hideWork?.cancel()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        }

        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                if reduceMotion {
                    panel.orderOut(nil)
                } else {
                    NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }, completionHandler: {
                        MainActor.assumeIsolated { panel.orderOut(nil) }
                    })
                }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        return panel
    }
}
