#if DEBUG
import AppKit
import ClipFlowCore

/// Debug builds only: `ClipFlow --clicktest` opens the real panel with sample data and sends single
/// clicks to an item, reporting whether the paste action fired (it is intercepted, nothing is pasted).
@MainActor
enum DebugClickTest {
    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--clicktest") else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let defaults = UserDefaults(suiteName: "dev.clipflow.clicktest")!
        defaults.removePersistentDomain(forName: "dev.clipflow.clicktest")
        let settings = AppSettings(defaults: defaults)
        settings.panelPosition = .screenCenter
        let history = HistoryController(settings: settings, frontmost: FrontmostAppTracker())
        history.debugInject(DebugSnapshot.sampleItems())
        let controller = PanelController(settings: settings, history: history, frontmost: FrontmostAppTracker(),
                                         pasteService: PasteService(), snippets: SnippetStore())
        var activations = 0
        controller.model.onActivate = { _, _ in activations += 1 }

        func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

        func click(_ panel: NSPanel, at point: NSPoint, count: Int = 1) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil,
                                               eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)!
                panel.sendEvent(event)
                spin(0.05)
            }
            spin(0.3)
        }

        func rowPoint(_ panel: NSPanel) -> NSPoint {
            // Find the first row: below grabber + search + filters (~130 pt from the top), left side.
            NSPoint(x: 160, y: panel.frame.height - 175)
        }

        func describe(_ panel: NSPanel) -> String {
            let hit = panel.contentView?.hitTest(rowPoint(panel))
            let chain = sequence(first: hit, next: { $0?.superview }).compactMap { $0 }.prefix(4)
                .map { "\(type(of: $0))(firstMouse=\($0.acceptsFirstMouse(for: nil)))" }.joined(separator: " < ")
            return "key=\(panel.isKeyWindow) appActive=\(NSApp.isActive) hit: \(chain)"
        }

        // A. Opened with the hotkey (panel is key).
        controller.show()
        spin(0.6)
        guard let panel = controller.debugPanel else { print("no panel"); return true }
        print("A setup:", describe(panel))
        activations = 0
        click(panel, at: rowPoint(panel))
        print("A. key panel, single click -> activations:", activations)

        // B. Panel visible but not key (restored from bubble / pinned while typing elsewhere).
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        spin(0.4)
        print("B setup:", describe(panel))
        activations = 0
        click(panel, at: rowPoint(panel))
        print("B. non-key panel, single click -> activations:", activations)

        // C. Same, double click, for comparison.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        spin(0.4)
        activations = 0
        click(panel, at: rowPoint(panel))
        click(panel, at: rowPoint(panel), count: 2)
        print("C. non-key panel, click then double-click -> activations:", activations)

        // E. Quick-paste hotkeys follow visibility and the Off switch.
        settings.quickPasteModifier = .option
        func state(_ label: String) { print("E.", label, "->", controller.debugQuickPaste.map { "\($0) registered" } ?? "none") }
        controller.closeCompletely(); spin(0.4); state("hidden")
        controller.show(); spin(0.4); state("panel visible")
        controller.minimize(animated: false); spin(0.4); state("minimized to bubble")
        settings.quickPasteNumbers = false; spin(0.4); state("quick paste Off, bubble visible")
        settings.quickPasteNumbers = true; spin(0.4); state("back On")
        settings.quickPasteModifier = .control; spin(0.4); state("modifier changed to Control")
        controller.closeCompletely(); spin(0.4); state("closed completely")

        // F. Bubble and edge tab geometry on the real screen.
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        func fr(_ label: String) { let f = controller.debugBubbleFrame; print("F.", label, "->", f.map { "\(Int($0.width))x\(Int($0.height)) rightGap=\(Int(vf.maxX - $0.maxX)) bottomGap=\(Int($0.minY - vf.minY)) leftGap=\(Int($0.minX - vf.minX))" } ?? "not visible") }
        settings.minimizedLook = .bubble; settings.bubbleSize = 30; spin(0.3)
        controller.startMinimized(); fr("right after start minimized, bubble 30 (no settings change after)")
        spin(0.5); fr("start minimized, bubble 30")
        settings.bubbleSize = 52; spin(0.5); fr("bubble 52 (live)")
        settings.minimizedLook = .tab; settings.tabEdge = .right; spin(0.5); fr("tab right")
        settings.tabEdge = .left; spin(0.5); fr("tab left")
        settings.tabEdge = .bottom; spin(0.5); fr("tab bottom")
        print("F. front app full screen now:", PanelController.frontAppIsFullScreen())
        controller.closeCompletely(); spin(0.3); fr("closed")

        // D. Dragging the grab bar of a non-key (e.g. pinned) panel must not take the keyboard.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        spin(0.4)
        let grabber = NSPoint(x: panel.frame.width / 2, y: panel.frame.height - 6)
        // Check the focus decision only (a real mouse-down on the grab bar starts a modal drag loop).
        print("D. grab bar is window chrome:", (panel.contentView?.hitTest(grabber)).map { v in
            sequence(first: v, next: { $0.superview }).contains { $0 is WindowChromeView } } ?? false,
              "| row is not:", !((panel.contentView?.hitTest(rowPoint(panel))).map { v in
            sequence(first: v, next: { $0.superview }).contains { $0 is WindowChromeView } } ?? true))
        return true
    }
}
#endif

#if DEBUG
/// Debug only: `ClipFlow --screenshottest <png>` watches a temporary folder with in-memory history.
@MainActor
enum DebugScreenshotTest {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshottest"), args.indices.contains(i + 1) else { return false }
        let png = args[i + 1]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cf-shots-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "dev.clipflow.shottest")!
        defaults.removePersistentDomain(forName: "dev.clipflow.shottest")
        let settings = AppSettings(defaults: defaults)
        settings.screenshotFolder = folder.path
        settings.screenshotsToClipboard = false
        let history = HistoryController(settings: settings, frontmost: FrontmostAppTracker())
        history.debugInject([])
        let watcher = ScreenshotWatcher(settings: settings, history: history)
        watcher.start()
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        spin(0.5)
        print("watching:", watcher.debugIsWatching)
        try? FileManager.default.copyItem(atPath: png, toPath: folder.appendingPathComponent(".tmp.png").path)
        try? FileManager.default.moveItem(at: folder.appendingPathComponent(".tmp.png"), to: folder.appendingPathComponent("Screenshot test.png"))
        spin(3)
        print("history items after screenshot:", history.items.count, history.items.first.map { "\($0.kind) from \($0.metadata.source?.name ?? "?")" } ?? "")
        try? FileManager.default.removeItem(at: folder)
        return true
    }
}
#endif
