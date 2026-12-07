#if DEBUG || CLIPFLOW_BENCHMARK
import AppKit
import ClipFlowCore
import SwiftUI

/// Debug builds only: `ClipFlow --snapshot <dir>` renders the panel with made-up sample data
/// (never real history) to PNGs, to check layout without a screen-recording permission.
@MainActor
enum DebugSnapshot {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--snapshot"), args.indices.contains(flag + 1) else { return false }
        let dir = URL(fileURLWithPath: args[flag + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let defaults = UserDefaults(suiteName: "dev.clipflow.snapshot")!
        defaults.removePersistentDomain(forName: "dev.clipflow.snapshot")
        let settings = AppSettings(defaults: defaults)
        let history = HistoryController(settings: settings, frontmost: FrontmostAppTracker())
        history.debugInject(sampleItems())
        let snippets = SnippetStore()
        Task { await snippets.attach(nil) }
        snippets.add(Snippet(title: "Email signature", content: "Best regards,\nJ. Appleseed", abbreviation: ";sig"))
        snippets.add(Snippet(title: "Address", content: "1 Infinite Loop, Cupertino", folder: "Personal", abbreviation: ";addr"))
        snippets.add(Snippet(title: "Thanks", content: "Thanks a lot for the quick reply!"))
        let model = PanelViewModel(history: history, settings: settings, snippets: snippets)
        model.prepareForShow()

        func render(_ name: String, appearance: NSAppearance.Name, configure: () -> Void = {}) {
            configure()
            write(name, appearance: appearance, size: settings.panelSize.size,
                  view: PanelRootView(model: model, settings: settings, history: history))
        }

        func write(_ name: String, appearance: NSAppearance.Name, size: NSSize, view: some View) {
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: size)
            // A real (off-screen) window so AppKit-backed controls like List draw their rows.
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            let container = NSView(frame: host.frame)
            window.contentView = container
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            container.wantsLayer = true
            container.appearance = NSAppearance(named: appearance)
            container.layer?.backgroundColor = (appearance == .darkAqua ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.96, alpha: 1)).cgColor
            container.addSubview(host)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) else { return }
            container.cacheDisplay(in: container.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }

        render("panel-light", appearance: .aqua)
        render("panel-dark", appearance: .darkAqua)
        render("panel-search", appearance: .aqua) { model.query = "swift" }
        render("panel-empty", appearance: .aqua) { model.query = "zzzz-no-match" }
        render("panel-link", appearance: .aqua) {
            model.query = ""
            model.move(by: 2)
        }
        render("panel-snippets", appearance: .darkAqua) {
            model.filter = .snippets
        }
        render("panel-select", appearance: .aqua) {
            model.filter = .all
            model.move(by: -10)
            model.enterSelectMode(checking: model.selectedID)
            model.extendSelection(by: 1)
            model.extendSelection(by: 1)
        }
        render("panel-select-confirm", appearance: .darkAqua) {
            model.requestBulkDelete()
        }
        render("panel-pinned", appearance: .aqua) {
            model.exitSelectMode()
            model.togglePinnedOverlay()
        }
        write("bubble", appearance: .aqua, size: NSSize(width: 52, height: 52),
              view: BubbleButton {}.background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial)))
        // Narrow, resized panel: preview hides, hints shorten, chips become icons.
        write("panel-narrow", appearance: .aqua, size: NSSize(width: 420, height: 420),
              view: PanelRootView(model: model, settings: settings, history: history))
        render("panel-compact", appearance: .aqua) {
            model.togglePinnedOverlay()
            model.filter = .all
            model.move(by: -10)
            settings.panelSize = .compact
        }
        settings.textExpansionEnabled = true
        let expansion = TextExpansionService(settings: settings, snippets: snippets, pasteService: PasteService(), history: history)
        write("settings-snippets", appearance: .aqua, size: NSSize(width: SettingsLayout.width, height: SettingsLayout.height),
              view: SnippetsSettingsView(store: snippets, expansion: expansion).environmentObject(settings))
        let permissions = PermissionsModel(pasteService: PasteService())
        let shortcutStore = ShortcutStore(defaults: defaults)
        func settingsTab(_ name: String, _ view: some View) {
            let host = NSHostingView(rootView: view.environmentObject(settings))
            let size = host.fittingSize
            write(name, appearance: .aqua, size: NSSize(width: max(size.width, 560), height: min(max(size.height, 200), 1400)),
                  view: view.environmentObject(settings))
        }
        settingsTab("settings-general", GeneralSettingsView(permissions: permissions, shortcuts: shortcutStore))
        settingsTab("settings-minimized", MinimizedSettingsView())
        settingsTab("settings-shortcuts", ShortcutsSettingsView(shortcuts: shortcutStore))
        settingsTab("settings-history", HistorySettingsView(history: history, clearHistory: {}))
        settingsTab("settings-privacy", PrivacySettingsView(permissions: permissions, expansion: expansion))
        settingsTab("settings-features", FeaturesSettingsView())
        write("settings-about", appearance: .aqua, size: NSSize(width: SettingsLayout.width, height: 420), view: AboutSettingsView())
        print("snapshots written to \(dir.path)")
        return true
    }

    static func sampleItems() -> [ClipItem] {
        let now = Date()
        func item(_ kind: ClipKind, _ content: ClipContent, minutesAgo: Double, app: (String, String), pinned: Bool = false) -> ClipItem {
            let date = now.addingTimeInterval(-minutesAgo * 60)
            let meta = ClipMetadata(kind: kind, createdAt: date, lastUsedAt: date,
                                    source: SourceApp(bundleIdentifier: app.0, name: app.1), isPinned: pinned,
                                    byteCount: content.plainText?.utf8.count ?? 0)
            return ClipItem(metadata: meta, content: content, contentHash: UUID().uuidString)
        }
        let longText = """
        Swift concurrency makes data races a compile-time error. Actors protect mutable state, \
        and @MainActor keeps UI work on the main thread.

        This is a second paragraph to show how the preview pane handles longer text that wraps \
        across several lines in the panel.
        """
        return [
            item(.text, ClipContent(plainText: "Meeting moved to Thursday 3pm, room 4B"), minutesAgo: 0.2, app: ("com.apple.mail", "Mail")),
            item(.text, ClipContent(plainText: longText), minutesAgo: 2, app: ("com.apple.Safari", "Safari")),
            item(.link, ClipContent(plainText: "https://developer.apple.com/documentation/swiftui", url: "https://developer.apple.com/documentation/swiftui"), minutesAgo: 9, app: ("com.apple.Safari", "Safari")),
            item(.file, ClipContent(files: [FileReference(path: "/Applications/Calculator.app", name: "Calculator.app", byteCount: nil, isDirectory: true),
                                            FileReference(path: "/tmp/missing-report.pdf", name: "missing-report.pdf", byteCount: 120_000, isDirectory: false)]),
                 minutesAgo: 40, app: ("com.apple.finder", "Finder")),
            item(.text, ClipContent(plainText: "git commit -m \"Fix pasteboard monitor\""), minutesAgo: 75, app: ("com.apple.Terminal", "Terminal"), pinned: true),
            item(.text, ClipContent(plainText: "Café crème — résumé naïve façade"), minutesAgo: 300, app: ("com.apple.Notes", "Notes")),
            item(.text, ClipContent(plainText: "let swiftVersion = \"6.0\""), minutesAgo: 60 * 26, app: ("com.apple.TextEdit", "TextEdit")),
        ]
    }
}
#endif
