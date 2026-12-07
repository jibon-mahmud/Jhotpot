import AppKit
import Combine

@MainActor
protocol StatusItemActions: AnyObject {
    func openClipboard(_ sender: Any?)
    func togglePause(_ sender: Any?)
    func clearHistory(_ sender: Any?)
    func showSettings(_ sender: Any?)
    func showAbout(_ sender: Any?)
    func showPermissions(_ sender: Any?)
    func quit(_ sender: Any?)
}

/// Owns the menu bar icon and its menu. The icon is a template image (adapts to light/dark)
/// and switches to a different symbol while capturing is paused, so the state never relies on color.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let settings: AppSettings
    private weak var actions: StatusItemActions?
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
    private let pauseItem = NSMenuItem()
    private let permissionItem = NSMenuItem()

    init(settings: AppSettings, actions: StatusItemActions) {
        self.settings = settings
        self.actions = actions
        super.init()

        settings.$showMenuBarIcon
            .removeDuplicates()
            .sink { [weak self] visible in self?.setVisible(visible) }
            .store(in: &cancellables)

        settings.$isPaused
            .removeDuplicates()
            .sink { [weak self] paused in self?.updateIcon(paused: paused) }
            .store(in: &cancellables)
    }

    private func setVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.menu = makeMenu()
            item.button?.setAccessibilityLabel(String(localized: "Jhotpot"))
            statusItem = item
            updateIcon(paused: settings.isPaused)
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// `paused` is passed in because @Published publishes before the property is updated.
    private func updateIcon(paused: Bool) {
        guard let button = statusItem?.button else { return }
        do {
            let name = paused ? "pause.circle" : "list.clipboard"
            let description = paused
                ? String(localized: "Jhotpot, capturing paused")
                : String(localized: "Jhotpot")
            let image = NSImage(systemSymbolName: name, accessibilityDescription: description)
                ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: description)
            image?.isTemplate = true
            button.image = image
            button.toolTip = description
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        menu.addItem(item(String(localized: "Open Clipboard"), #selector(openClipboard), symbol: "list.clipboard"))
        pauseItem.target = self
        pauseItem.action = #selector(togglePause)
        menu.addItem(pauseItem)
        menu.addItem(item(String(localized: "Clear History…"), #selector(clearHistory), symbol: "trash"))
        menu.addItem(.separator())
        permissionItem.target = self
        permissionItem.action = #selector(showPermissions)
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Settings…"), #selector(showSettings), key: ",", symbol: "gearshape"))
        menu.addItem(item(String(localized: "About Jhotpot"), #selector(showAbout), symbol: "info.circle"))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Quit Jhotpot"), #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Live status, so "why doesn't it paste?" is answerable at a glance (text + symbol, not color only).
        if AXIsProcessTrusted() {
            permissionItem.title = String(localized: "Auto-paste: On")
            permissionItem.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
        } else {
            permissionItem.title = String(localized: "Auto-paste: Off (Accessibility needed)…")
            permissionItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        }
        let paused = settings.isPaused
        pauseItem.title = paused ? String(localized: "Resume Capturing") : String(localized: "Pause Capturing")
        pauseItem.image = NSImage(systemSymbolName: paused ? "play.circle" : "pause.circle", accessibilityDescription: nil)
    }

    @objc private func openClipboard() { actions?.openClipboard(nil) }
    @objc private func togglePause() { actions?.togglePause(nil) }
    @objc private func clearHistory() { actions?.clearHistory(nil) }
    @objc private func showSettings() { actions?.showSettings(nil) }
    @objc private func showAbout() { actions?.showAbout(nil) }
    @objc private func showPermissions() { actions?.showPermissions(nil) }
    @objc private func quit() { actions?.quit(nil) }
}
