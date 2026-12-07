import AppKit
import Combine
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, minimized, shortcuts, history, privacy, features, snippets, about

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .minimized: String(localized: "Minimized")
        case .shortcuts: String(localized: "Shortcuts")
        case .history: String(localized: "History")
        case .privacy: String(localized: "Privacy")
        case .features: String(localized: "Features")
        case .snippets: String(localized: "Snippets")
        case .about: String(localized: "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .minimized: "minus.circle"
        case .shortcuts: "keyboard"
        case .history: "clock.arrow.circlepath"
        case .privacy: "hand.raised"
        case .features: "switch.2"
        case .snippets: "text.badge.plus"
        case .about: "info.circle"
        }
    }
}

/// Every Settings page has the same size, so switching pages never resizes the window (instant).
/// Longer pages scroll inside it.
enum SettingsLayout {
    static let width: CGFloat = 700
    static let height: CGFloat = 600
}

/// Everything the settings tabs need.
@MainActor
struct SettingsContext {
    let settings: AppSettings
    let shortcuts: ShortcutStore
    let snippets: SnippetStore
    let textExpansion: TextExpansionService
    let permissions: PermissionsModel
    let history: HistoryController
    let clearHistory: () -> Void
}

/// A native toolbar-style preferences window whose tabs are SwiftUI views.
///
/// Why not SwiftUI's `Settings` scene: in a menu-bar-only (LSUIElement) app the scene cannot be
/// opened reliably from an AppKit menu or a global hotkey, and the window often opens behind other
/// apps. Hosting the same SwiftUI views in an AppKit window gives full control over focus.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let tabController = NSTabViewController()
    private let context: SettingsContext
    private var cancellables: Set<AnyCancellable> = []
    private var isWatchingPermissions = false

    init(context: SettingsContext) {
        self.context = context
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsLayout.width, height: SettingsLayout.height),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self

        tabController.tabStyle = .toolbar
        tabController.transitionOptions = [] // switch pages instantly, no fade
        for tab in SettingsTab.allCases {
            let host = NSHostingController(rootView: SettingsTabView(tab: tab, context: context)
                .environmentObject(context.settings))
            host.sizingOptions = [.preferredContentSize]
            let item = NSTabViewItem(viewController: host)
            item.label = tab.title
            item.identifier = tab.rawValue
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabController.addTabViewItem(item)
        }
        window.contentViewController = tabController
        // Build every page now, so even the first visit to a page is instant.
        for item in tabController.tabViewItems { item.viewController?.loadViewIfNeeded() }
        window.title = SettingsTab.general.title

        context.settings.$appearance
            .sink { [weak window] mode in window?.appearance = mode.nsAppearance }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(tab: SettingsTab? = nil) {
        if let tab, let index = SettingsTab.allCases.firstIndex(of: tab) {
            tabController.selectedTabViewItemIndex = index
        }
        guard let window else { return }
        if !isWatchingPermissions {
            context.permissions.startWatching()
            isWatchingPermissions = true
        }
        if !window.isVisible { window.center() }
        // An accessory app must activate explicitly, otherwise the window opens behind other apps.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if isWatchingPermissions {
            context.permissions.stopWatching()
            isWatchingPermissions = false
        }
        if context.shortcuts.isRecording { context.shortcuts.isRecording = false }
    }
}

/// Routes each tab to its view.
private struct SettingsTabView: View {
    let tab: SettingsTab
    let context: SettingsContext

    var body: some View {
        page.frame(width: SettingsLayout.width, height: SettingsLayout.height, alignment: .top)
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .general:
            GeneralSettingsView(permissions: context.permissions, shortcuts: context.shortcuts)
        case .minimized:
            MinimizedSettingsView()
        case .shortcuts:
            ShortcutsSettingsView(shortcuts: context.shortcuts)
        case .history:
            HistorySettingsView(history: context.history, clearHistory: context.clearHistory)
        case .privacy:
            PrivacySettingsView(permissions: context.permissions, expansion: context.textExpansion)
        case .features:
            FeaturesSettingsView()
        case .snippets:
            SnippetsSettingsView(store: context.snippets, expansion: context.textExpansion)
        case .about:
            AboutSettingsView()
        }
    }
}
