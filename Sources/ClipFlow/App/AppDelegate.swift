import AppKit
import ClipFlowCore
import Combine
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "app")

    let settings = AppSettings.shared
    let frontmost = FrontmostAppTracker()
    private(set) lazy var history = HistoryController(settings: settings, frontmost: frontmost)
    let shortcuts = ShortcutStore.shared
    let pasteService = PasteService()
    let snippets = SnippetStore()
    private(set) lazy var textExpansion = TextExpansionService(settings: settings, snippets: snippets, pasteService: pasteService, history: history)
    private(set) lazy var permissions = PermissionsModel(pasteService: pasteService)
    private lazy var onboarding = OnboardingWindowController(settings: settings, shortcuts: shortcuts, permissions: permissions)
    private var cancellables: Set<AnyCancellable> = []
    private var didPromptForAccessibilityThisLaunch = false
    private var systemEvents: SystemEventsObserver?
    private(set) lazy var screenshots = ScreenshotWatcher(settings: settings, history: history)
    private var statusItem: StatusItemController?
    private lazy var settingsWindow: SettingsWindowController = {
        let context = SettingsContext(
            settings: settings, shortcuts: shortcuts, snippets: snippets, textExpansion: textExpansion,
            permissions: permissions, history: history,
            clearHistory: { [weak self] in self?.confirmClearHistory() }
        )
        return SettingsWindowController(context: context)
    }()
    private(set) lazy var panel: PanelController = {
        let panel = PanelController(settings: settings, history: history, frontmost: frontmost, pasteService: pasteService, snippets: snippets)
        panel.onShowSettings = { [weak self] in self?.showSettings(nil) }
        panel.onShowSnippetSettings = { [weak self] in self?.settingsWindow.show(tab: .snippets) }
        panel.onClearAll = { [weak self] in self?.confirmClearHistory() }
        panel.onPermissionMissing = { [weak self] in self?.handleMissingAccessibility() }
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.info("launch")
        MainMenu.install(target: self)
        statusItem = StatusItemController(settings: settings, actions: self)
        Task {
            await history.start()
            await snippets.attach(history.store)
            textExpansion.start()
            screenshots.start()
            panel.prewarm()
            if settings.startMinimized { panel.startMinimized() }
        }
        registerGlobalShortcuts()
        systemEvents = SystemEventsObserver(
            onLockOrSleep: { [weak self] in
                self?.panel.close(animated: false)
                self?.textExpansion.resetBuffer()
            },
            onWake: { [weak self] in
                self?.textExpansion.restart()
            },
            onUnlock: { [weak self] in
                guard let self else { return }
                Task {
                    if await self.history.retryStoreIfNeeded() {
                        await self.snippets.attach(self.history.store)
                    }
                }
            }
        )
        // Re-register whenever a shortcut changes; release them all while a recorder is listening.
        shortcuts.$shortcuts.combineLatest(shortcuts.$isRecording)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _, recording in
                if recording { self?.unregisterGlobalShortcuts() } else { self?.registerGlobalShortcuts() }
            }
            .store(in: &cancellables)
        if !settings.hasCompletedOnboarding {
            onboarding.show()
        }
    }

    /// First failed paste in a session: explain why and offer to fix it (once, so it never nags).
    func handleMissingAccessibility() {
        guard !didPromptForAccessibilityThisLaunch else { return }
        didPromptForAccessibilityThisLaunch = true
        onboarding.show()
    }

    /// (Re-)registers every configured global shortcut. Combinations another app already owns are
    /// reported to Settings, which shows the conflict next to the shortcut.
    func registerGlobalShortcuts() {
        var unavailable: Set<ShortcutAction> = []
        for action in ShortcutAction.globalActions {
            HotKeyCenter.shared.unregister(id: action.hotKeyID)
            guard let shortcut = shortcuts.shortcut(for: action) else { continue }
            do {
                try HotKeyCenter.shared.register(id: action.hotKeyID, shortcut: shortcut) { [weak self] in
                    self?.perform(action)
                }
            } catch {
                unavailable.insert(action)
                log.error("shortcut unavailable action=\(action.rawValue, privacy: .public)")
            }
        }
        if shortcuts.unavailable != unavailable { shortcuts.unavailable = unavailable }
    }

    private func unregisterGlobalShortcuts() {
        for action in ShortcutAction.globalActions {
            HotKeyCenter.shared.unregister(id: action.hotKeyID)
        }
    }

    private func perform(_ action: ShortcutAction) {
        switch action {
        case .openClipboard: panel.toggle()
        case .togglePause: togglePause(nil)
        case .clearHistory: confirmClearHistory()
        default: break
        }
    }

    /// Launching the app again (e.g. from Finder or Spotlight) opens Settings.
    /// This is the way back in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Finishes pending encrypted writes (and clears history if the user asked for that) before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let clear = settings.clearHistoryOnQuit
        Task {
            if clear { history.clearAll(keepPinned: false) }
            await history.flush()
            await snippets.saveNow()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

// MARK: - Actions shared by the menu bar item and the main menu

extension AppDelegate: StatusItemActions {
    @objc func openClipboard(_ sender: Any?) {
        panel.show()
    }

    @objc func togglePause(_ sender: Any?) {
        settings.isPaused.toggle()
        log.info("capture paused=\(self.settings.isPaused, privacy: .public)")
    }

    @objc func clearHistory(_ sender: Any?) {
        confirmClearHistory()
    }

    @objc func showSettings(_ sender: Any?) {
        settingsWindow.show()
    }

    @objc func showAbout(_ sender: Any?) {
        settingsWindow.show(tab: .about)
    }

    @objc func showPermissions(_ sender: Any?) {
        onboarding.show()
    }

    @objc func quit(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    /// Asks before clearing. Pinned items are kept unless the user ticks the checkbox.
    func confirmClearHistory() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Clear clipboard history?")
        alert.informativeText = String(localized: "This permanently deletes the items from this Mac. It cannot be undone.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Clear History"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Also delete pinned items")
        alert.suppressionButton?.state = .off

        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let includePinned = alert.suppressionButton?.state == .on
        history.clearAll(keepPinned: !includePinned)
        AccessibilityAnnouncer.announce(String(localized: "History cleared"))
    }
}
