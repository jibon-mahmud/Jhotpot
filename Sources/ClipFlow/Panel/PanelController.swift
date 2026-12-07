import AppKit
import Carbon.HIToolbox
import ClipFlowCore
import Combine
import SwiftUI
import os

/// Shows, positions and hides the clipboard panel, routes its keyboard shortcuts, and performs the
/// chosen action on the selected item.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let model: PanelViewModel
    private let settings: AppSettings
    private let history: HistoryController
    private let frontmost: FrontmostAppTracker
    private let pasteService: PasteService
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "panel")
    private var panel: ClipboardPanel?
    #if DEBUG
    /// Debug click test only.
    var debugPanel: ClipboardPanel? { panel }
    var debugQuickPaste: QuickPasteModifier? { registeredQuickPaste }
    var debugBubbleFrame: NSRect? { bubble.isVisible ? bubble.frame : nil }
    #endif
    private var effectView: NSVisualEffectView?
    /// The app that was frontmost when the panel opened; the paste goes back there.
    private(set) var targetApp: NSRunningApplication?
    /// Its focused element (the text field with the cursor), restored before pasting.
    private var targetElement: AXUIElement?
    /// Set when the panel was opened over one of ClipFlow's own windows (e.g. the snippet editor):
    /// the paste then goes into that window directly.
    private weak var ownKeyWindow: NSWindow?
    /// True while ClipFlow itself moves/resizes the panel, so only the user's drags are remembered.
    private var isPlacingProgrammatically = false
    private var cancellables: Set<AnyCancellable> = []
    private let bubble: MinimizedBubble
    private let peek: PeekController
    private var spaceObservers: [NSObjectProtocol] = []
    /// Watches for clicks in other apps while an unpinned panel is open (it may not be key, e.g. after
    /// being restored from the bubble, so resign-key alone can't tell). Mouse-only: needs no permission.
    private var outsideClickMonitor: Any?
    /// The modifier whose quick-paste hotkeys (modifier+1…9) are registered right now, or nil.
    private var registeredQuickPaste: QuickPasteModifier?
    /// The panel's frame when it was minimized, to restore it exactly.
    private var frameBeforeMinimize: NSRect?

    /// Called when a paste could not happen because Accessibility is not granted.
    var onPermissionMissing: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowSnippetSettings: (() -> Void)?
    var onClearAll: (() -> Void)?

    init(settings: AppSettings, history: HistoryController, frontmost: FrontmostAppTracker, pasteService: PasteService, snippets: SnippetStore) {
        self.settings = settings
        self.history = history
        self.frontmost = frontmost
        self.pasteService = pasteService
        self.model = PanelViewModel(history: history, settings: settings, snippets: snippets)
        self.bubble = MinimizedBubble(settings: settings)
        self.peek = PeekController(history: history, settings: settings)
        super.init()
        model.onActivate = { [weak self] item, mode in self?.activate(item, mode: mode) }
        model.onRequestClose = { [weak self] in self?.close() }
        model.onRequestSettings = { [weak self] in
            self?.close(animated: false)
            self?.onShowSettings?()
        }
        model.onRequestSnippetSettings = { [weak self] in
            self?.close(animated: false)
            self?.onShowSnippetSettings?()
        }
        model.onRequestClearAll = { [weak self] in
            self?.close(animated: false)
            self?.onClearAll?()
        }
        model.onPinnedOverlayChanged = { [weak self] pinned in self?.pinnedOverlayChanged(pinned) }
        model.onRequestMinimize = { [weak self] in self?.minimize() }
        bubble.onClick = { [weak self] in
            self?.peek.hideNow()
            self?.restore(focusSearch: false)
        }
        bubble.onClose = { [weak self] in
            self?.peek.hideNow()
            self?.closeCompletely()
        }
        bubble.onHover = { [weak self] hovering in
            guard let self else { return }
            self.peek.bubbleHover(hovering, anchor: self.bubble.frame, look: self.settings.minimizedLook, edge: self.settings.tabEdge)
        }
        bubble.onMenu = { [weak self] event, view in self?.showBubbleMenu(event, in: view) }
        peek.onPick = { [weak self] item in self?.activate(item, mode: .paste) }
        // Hide in full screen and presentations: re-check whenever the Space or front app changes.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            spaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFullScreenHiding() }
            })
        }
        settings.$hideInFullScreen.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateFullScreenHiding() }
        }.store(in: &cancellables)
        model.onRequestCloseCompletely = { [weak self] in self?.closeCompletely() }
        // Quick paste on/off or a different modifier: re-register right away.
        settings.$quickPasteNumbers.combineLatest(settings.$quickPasteModifier)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateQuickPasteHotkeys() }
            .store(in: &cancellables)
        // Choosing a size preset in Settings resizes a remembered panel too (keeping its top-left corner).
        settings.$panelSize
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] size in self?.applySizePreset(size.size) }
            .store(in: &cancellables)
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Builds and lays out the panel off screen once at launch, so even the first hotkey press only
    /// re-lays out an existing view instead of paying SwiftUI's one-time setup cost.
    func prewarm() {
        let panel = makePanelIfNeeded()
        guard !panel.isVisible else { return }
        let size = settings.panelSize.size
        panel.alphaValue = 0
        place(panel, NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height))
        model.prepareForShow()
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    /// The hotkey: restores the bubble; opens the panel; or hides it (minimize or close, per Settings).
    /// When the pinned overlay is visible but you are typing elsewhere, it first brings focus to it.
    func toggle() {
        if model.isMinimized { restore(focusSearch: true); return }
        guard let panel, panel.isVisible else { show(); return }
        if model.isPinnedOverlay && !panel.isKeyWindow {
            focusPinnedPanel()
        } else {
            hide()
        }
    }

    /// Clicking outside, Esc, ⌥V and pasting: minimize to the bubble, or close, as chosen in Settings.
    func hide() {
        if settings.minimizeInsteadOfClosing { minimize() } else { close() }
    }

    /// The × button: closes the panel (and any bubble) completely and unpins it.
    func closeCompletely() {
        bubble.hide()
        model.isMinimized = false
        if model.isPinnedOverlay { model.togglePinnedOverlay() }
        close()
        updateQuickPasteHotkeys()
        AccessibilityAnnouncer.announce(String(localized: "Clipboard panel closed"))
    }

    private func focusPinnedPanel() {
        guard let panel else { return }
        targetApp = currentExternalApp()
        targetElement = pasteService.focusedElement(of: targetApp)
        panel.makeKeyAndOrderFront(nil)
        model.requestSearchFocus()
    }

    private func currentExternalApp() -> NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0
        } ?? frontmost.lastExternalApp
    }

    // MARK: Show / hide

    func show() {
        if model.isMinimized { restore(focusSearch: true); return }
        ownKeyWindow = NSApp.isActive ? NSApp.keyWindow : nil
        targetApp = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0
        } ?? frontmost.lastExternalApp
        targetElement = nil

        let panel = makePanelIfNeeded()
        place(panel, frame(for: settings.panelSize.size))
        panel.sharingType = settings.hideFromScreenSharing ? .none : .readOnly
        panel.appearance = settings.appearance.nsAppearance
        updateBorder()
        if let effectView { DisplayAccessibility.apply(to: effectView, material: .popover) }
        model.prepareForShow()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
        panel.invalidateShadow()
        // Ask the target app for its focused field only after the panel is on screen, so a slow or
        // unresponsive app can never delay opening (the AX query has a 50 ms timeout).
        let target = targetApp
        DispatchQueue.main.async { [weak self] in
            guard let self, self.targetApp == target else { return }
            self.targetElement = self.pasteService.focusedElement(of: target)
        }
        if DisplayAccessibility.voiceOverRunning {
            let count = model.results.count
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                AccessibilityAnnouncer.announce(String(localized: "Clipboard history, \(count) item(s)"), priority: .medium)
            }
        }
        bubble.hide()
        startOutsideClickMonitor()
        updateQuickPasteHotkeys()
        log.info("panel shown")
    }

    private func startOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible, !self.model.isPinnedOverlay,
                      !self.model.isMinimized else { return }
                self.hide()
            }
        }
    }

    private func stopOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    func close(animated: Bool = true) {
        stopOutsideClickMonitor()
        guard let panel, panel.isVisible else { return }
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.1
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel.orderOut(nil)
                    panel.alphaValue = 1
                    self.updateQuickPasteHotkeys()
                }
            })
        } else {
            panel.orderOut(nil)
            updateQuickPasteHotkeys()
        }
    }

    // Clicking anywhere outside the panel minimizes (or closes) it, unless it is pinned.
    func windowDidResignKey(_ notification: Notification) {
        guard !model.isPinnedOverlay, !model.isMinimized, panel?.isVisible == true else { return }
        hide()
    }

    // MARK: Position, size and pinning

    private func place(_ panel: NSPanel, _ frame: NSRect) {
        isPlacingProgrammatically = true
        panel.setFrame(frame, display: panel.isVisible)
        isPlacingProgrammatically = false
    }

    /// The user dragged the panel: remember where.
    func windowDidMove(_ notification: Notification) {
        rememberFrame()
    }

    /// The user finished resizing: remember the size.
    func windowDidEndLiveResize(_ notification: Notification) {
        rememberFrame()
    }

    private func rememberFrame() {
        guard !isPlacingProgrammatically, let panel, panel.isVisible, panel.alphaValue > 0 else { return }
        settings.panelFrame = NSStringFromRect(panel.frame)
        if settings.panelPosition != .remembered { settings.panelPosition = .remembered }
    }

    private func applySizePreset(_ size: NSSize) {
        guard let saved = settings.panelFrame.map(NSRectFromString), saved.width > 0 else { return }
        // Keep the top-left corner where the user put it.
        let resized = NSRect(x: saved.minX, y: saved.maxY - size.height, width: size.width, height: size.height)
        settings.panelFrame = NSStringFromRect(resized)
        if let panel, panel.isVisible { place(panel, resized) }
    }

    // MARK: Quick paste hotkeys

    private static let quickPasteKeyCodes: [UInt32] = [
        UInt32(kVK_ANSI_1), UInt32(kVK_ANSI_2), UInt32(kVK_ANSI_3), UInt32(kVK_ANSI_4), UInt32(kVK_ANSI_5),
        UInt32(kVK_ANSI_6), UInt32(kVK_ANSI_7), UInt32(kVK_ANSI_8), UInt32(kVK_ANSI_9),
    ]
    private static func quickPasteHotKeyID(variant: Int, index: Int) -> UInt32 { UInt32(100 + variant * 10 + index) }

    /// Quick paste (modifier+1…9) works system-wide while the panel or the bubble is on screen, whichever
    /// app has the keyboard: the combinations are registered as real hotkeys (like ⌥V), so macOS hands them
    /// to ClipFlow instead of typing ¡ ™ £… When ClipFlow is not on screen, or quick paste is Off, they are
    /// released and the keys behave normally everywhere.
    func updateQuickPasteHotkeys() {
        let onScreen = (panel?.isVisible ?? false) || bubble.isShown || model.isMinimized
        let desired: QuickPasteModifier? = settings.quickPasteNumbers && onScreen ? settings.quickPasteModifier : nil
        guard desired != registeredQuickPaste else { return }
        for variant in 0..<3 {
            for index in 0..<9 { HotKeyCenter.shared.unregister(id: Self.quickPasteHotKeyID(variant: variant, index: index)) }
        }
        registeredQuickPaste = desired
        guard let modifier = desired else { return }
        // Variants: modifier = paste, +Shift = plain text, +Option = copy only (when Option isn't the modifier).
        var variants: [(NSEvent.ModifierFlags, ActivationMode)] = [
            (modifier.flag, .paste),
            (modifier.flag.union(.shift), .pastePlainText),
        ]
        if modifier != .option { variants.append((modifier.flag.union(.option), .copyOnly)) }
        for (variant, (flags, mode)) in variants.enumerated() {
            for (index, keyCode) in Self.quickPasteKeyCodes.enumerated() {
                try? HotKeyCenter.shared.register(id: Self.quickPasteHotKeyID(variant: variant, index: index),
                                                  shortcut: Shortcut(keyCode: keyCode, modifiers: flags)) { [weak self] in
                    self?.model.activate(number: index, mode)
                }
            }
        }
    }

    // MARK: Minimize to bubble

    /// Panel → small floating bubble (pinned or not). It comes back with the same place, size and state.
    func minimize(animated: Bool = true) {
        guard !model.isMinimized, let panel, panel.isVisible else { return }
        stopOutsideClickMonitor()
        frameBeforeMinimize = panel.frame
        model.isMinimized = true
        model.exitSelectMode()
        if !animated || DisplayAccessibility.reduceMotion {
            finishMinimize()
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.finishMinimize() }
            })
        }
        AccessibilityAnnouncer.announce(String(localized: "Minimized. Click the Jhotpot bubble or press Option V to bring the panel back."))
    }

    private func finishMinimize() {
        guard let panel, model.isMinimized else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
        panel.orderOut(nil)
        panel.alphaValue = 1
        bubble.show(on: screen, hiddenFromSharing: settings.hideFromScreenSharing, appearance: settings.appearance.nsAppearance)
        updateQuickPasteHotkeys()
        updateFullScreenHiding()
    }

    /// "Start minimized at login": Jhotpot launches straight into the bubble or tab.
    func startMinimized() {
        guard !model.isMinimized, !(panel?.isVisible ?? false) else { return }
        frameBeforeMinimize = nil
        model.isMinimized = true
        bubble.show(on: NSScreen.main ?? NSScreen.screens[0], hiddenFromSharing: settings.hideFromScreenSharing,
                    appearance: settings.appearance.nsAppearance)
        updateQuickPasteHotkeys()
        updateFullScreenHiding()
    }

    /// While a full-screen app or presentation is in front, the bubble/tab steps aside (if enabled).
    private func updateFullScreenHiding() {
        guard bubble.isShown else { return }
        bubble.setSuppressed(settings.hideInFullScreen && Self.frontAppIsFullScreen())
        if !bubble.isVisible { peek.hideNow() }
    }

    /// The frontmost app shows a window exactly the size of a whole screen (full-screen app, video,
    /// presentation). Uses window sizes only (no titles, no screen recording permission).
    static func frontAppIsFullScreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in windows where (window[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier {
            guard let dict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { continue }
            if NSScreen.screens.contains(where: { abs($0.frame.width - bounds.width) < 1 && abs($0.frame.height - bounds.height) < 1 }) {
                return true
            }
        }
        return false
    }

    // MARK: Bubble right-click menu

    private func showBubbleMenu(_ event: NSEvent, in view: NSView) {
        peek.hideNow()
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ symbol: String) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add(String(localized: "Open Jhotpot"), #selector(menuOpen), "list.clipboard")
        add(settings.isPaused ? String(localized: "Resume Capturing") : String(localized: "Pause Capturing"),
            #selector(menuPause), settings.isPaused ? "play.circle" : "pause.circle")
        add(String(localized: "Settings…"), #selector(menuSettings), "gearshape")
        menu.addItem(.separator())
        add(settings.minimizedLook == .bubble ? String(localized: "Hide Bubble") : String(localized: "Hide Tab"), #selector(menuHide), "eye.slash")
        add(String(localized: "Quit Jhotpot"), #selector(menuQuit), "power")
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func menuOpen() { restore(focusSearch: false) }
    @objc private func menuPause() { settings.isPaused.toggle() }
    @objc private func menuSettings() { onShowSettings?() }
    @objc private func menuHide() { closeCompletely() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    /// Bubble clicked (or ⌥V): the panel comes back (pinned or not), same place and size.
    /// From a click it does not take keyboard focus, so your text field keeps it and a click on an item pastes there.
    func restore(focusSearch: Bool) {
        guard model.isMinimized else { return }
        bubble.hide()
        model.isMinimized = false
        let panel = makePanelIfNeeded()
        place(panel, frameBeforeMinimize ?? frame(for: settings.panelSize.size))
        panel.sharingType = settings.hideFromScreenSharing ? .none : .readOnly
        panel.appearance = settings.appearance.nsAppearance
        if focusSearch {
            targetApp = currentExternalApp()
            panel.makeKeyAndOrderFront(nil)
            model.requestSearchFocus()
        } else {
            panel.alphaValue = DisplayAccessibility.reduceMotion ? 1 : 0
            panel.orderFrontRegardless()
            if !DisplayAccessibility.reduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.14
                    panel.animator().alphaValue = 1
                }
            }
        }
        panel.invalidateShadow()
        if !model.isPinnedOverlay { startOutsideClickMonitor() }
        updateQuickPasteHotkeys()
        AccessibilityAnnouncer.announce(String(localized: "Clipboard panel restored"))
    }

    /// Pinned: the panel floats over other apps, stays open after pasting and when you click elsewhere.
    private func pinnedOverlayChanged(_ pinned: Bool) {
        AccessibilityAnnouncer.announce(pinned
            ? String(localized: "Panel pinned. It stays open while you work. Option P to unpin.")
            : String(localized: "Panel unpinned"))
        Toast.show(pinned ? String(localized: "Panel pinned (⌥P to unpin)") : String(localized: "Panel unpinned"),
                   symbol: pinned ? "pin.circle.fill" : "pin.circle")
    }

    // MARK: Activation

    /// 1. write the item to the pasteboard (marked as ClipFlow's own), 2. move it to the top,
    /// 3. close the panel, 4. after a short delay post Cmd+V into the app you were using,
    /// 5. optionally put the previous clipboard back.
    func activate(_ original: ClipItem, mode: ActivationMode) {
        // Files that were moved or deleted since they were copied are left out; if none remain, say so.
        var item = original
        if item.kind == .file {
            let existing = item.content.files.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !existing.isEmpty else {
                NSSound.beep()
                Toast.show(String(localized: "This file no longer exists."), symbol: "exclamationmark.triangle", essential: true)
                return
            }
            item.content.files = existing
        }
        let pinned = model.isPinnedOverlay
        // Pinned overlay: paste into whatever app you are working in right now, and keep the panel.
        // The app you are working in right now (the panel never activates ClipFlow, so this is it).
        let target = currentExternalApp()
        let element = (target == targetApp ? targetElement : nil) ?? pasteService.focusedElement(of: target)
        let ownWindow = pinned ? nil : ownKeyWindow
        let restoreAfter = mode != .copyOnly && settings.restorePasteboardAfterPaste
        let previous = restoreAfter ? pasteService.snapshotPasteboard() : nil
        if pinned {
            panel?.releaseKeyboardFocus()
        } else if settings.minimizeInsteadOfClosing {
            minimize(animated: false) // instantly, so keyboard focus is back in your app before the paste
        } else {
            close(animated: false)
        }

        Task {
            let writer = PasteboardWriter(imageData: { [history] id in await history.imageData(for: id) })
            guard let changeCount = await writer.write(item, plainTextOnly: mode == .pastePlainText) else {
                NSSound.beep()
                log.error("pasteboard write failed")
                return
            }
            history.monitor?.markOwnChange(changeCount)
            history.markUsed(id: item.id)
            if settings.soundFeedback { NSSound(named: "Pop")?.play() }

            guard mode != .copyOnly else {
                Toast.show(String(localized: "Copied"))
                return
            }
            // Opened over a ClipFlow window: paste with the standard action, no synthetic keystroke needed.
            if let ownWindow, ownWindow.isVisible {
                ownWindow.makeKeyAndOrderFront(nil)
                NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                AccessibilityAnnouncer.announce(String(localized: "Pasted"))
                return
            }
            switch await pasteService.paste(into: target, focusing: element) {
            case .pasted:
                AccessibilityAnnouncer.announce(String(localized: "Pasted"))
                if let previous {
                    // Give the target app time to read the pasteboard before restoring it.
                    try? await Task.sleep(for: .milliseconds(600))
                    if let count = pasteService.restore(previous) { history.monitor?.markOwnChange(count) }
                }
            case .needsPermission:
                Toast.show(String(localized: "Copied. Press ⌘V to paste."), duration: 2.6, essential: true)
                onPermissionMissing?()
            case .noTarget:
                Toast.show(String(localized: "Copied. Press ⌘V to paste."), duration: 2.6, essential: true)
            }
        }
    }

    // MARK: Keyboard

    private static let numberKeys: [Int: Int] = [
        kVK_ANSI_1: 0, kVK_ANSI_2: 1, kVK_ANSI_3: 2, kVK_ANSI_4: 3, kVK_ANSI_5: 4,
        kVK_ANSI_6: 5, kVK_ANSI_7: 6, kVK_ANSI_8: 7, kVK_ANSI_9: 8,
    ]

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = Int(event.keyCode)

        // Bulk select mode has its own keys.
        if model.isSelecting {
            if key == kVK_Escape {
                model.isConfirmingBulkDelete ? model.cancelBulkDelete() : model.exitSelectMode()
                return true
            }
            if key == kVK_Return || key == kVK_ANSI_KeypadEnter {
                model.isConfirmingBulkDelete ? model.confirmBulkDelete() : model.toggleCheck()
                return true
            }
            if key == kVK_Space && flags.isEmpty {
                model.toggleCheck()
                return true
            }
            if key == kVK_ANSI_A && flags == [.command] {
                model.allVisibleChecked ? model.uncheckAll() : model.checkAllVisible()
                return true
            }
            let deleteKey = (key == kVK_Delete && flags == [.command]) || (key == kVK_ForwardDelete && flags.isEmpty)
                || (key == kVK_Delete && flags.isEmpty && model.query.isEmpty)
                || ShortcutStore.shared.shortcut(for: .deleteItem)?.matches(event) == true
            if deleteKey {
                model.requestBulkDelete()
                return true
            }
        }
        // ⇧↑ / ⇧↓ start or extend a bulk selection; ⌘A with an empty search selects everything shown.
        if flags == [.shift] && (key == kVK_UpArrow || key == kVK_DownArrow) && model.canSelect {
            model.extendSelection(by: key == kVK_UpArrow ? -1 : 1)
            return true
        }
        if key == kVK_ANSI_A && flags == [.command] && model.query.isEmpty && model.canSelect {
            model.checkAllVisible()
            return true
        }

        // Configurable panel shortcuts first (Settings › Shortcuts).
        let shortcuts = ShortcutStore.shared
        if shortcuts.shortcut(for: .pastePlainText)?.matches(event) == true {
            model.activateSelected(.pastePlainText)
            return true
        }
        if shortcuts.shortcut(for: .togglePin)?.matches(event) == true {
            model.togglePin()
            return true
        }
        if shortcuts.shortcut(for: .deleteItem)?.matches(event) == true {
            model.delete()
            return true
        }

        switch key {
        case kVK_Escape:
            if model.isPreviewExpanded {
                model.isPreviewExpanded = false
            } else if model.isPinnedOverlay {
                // Pinned: clear the search first, then hand the keyboard back to your app (panel stays).
                if !model.query.isEmpty { model.query = "" } else { panel?.releaseKeyboardFocus() }
            } else {
                hide()
            }
            return true
        case kVK_ANSI_P where flags == [.option]:
            model.togglePinnedOverlay()
            return true
        case kVK_ANSI_M where flags == [.option]:
            model.requestMinimize()
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            model.activateSelected(flags.contains(.option) ? .copyOnly : .paste)
            return true
        case kVK_DownArrow:
            flags.contains(.command) ? model.selectLast() : model.move(by: 1)
            return true
        case kVK_UpArrow:
            flags.contains(.command) ? model.selectFirst() : model.move(by: -1)
            return true
        case kVK_PageDown:
            model.move(by: 8)
            return true
        case kVK_PageUp:
            model.move(by: -8)
            return true
        case kVK_Home where flags.isEmpty && model.query.isEmpty:
            model.selectFirst()
            return true
        case kVK_End where flags.isEmpty && model.query.isEmpty:
            model.selectLast()
            return true
        case kVK_Tab:
            model.cycleFilter(forward: !flags.contains(.shift))
            return true
        case kVK_ForwardDelete where flags.isEmpty:
            model.delete()
            return true
        case kVK_Space where flags.isEmpty && model.query.isEmpty,
             kVK_ANSI_Y where flags == [.command]:
            model.togglePreviewExpanded()
            return true
        case kVK_ANSI_Comma where flags == [.command]:
            model.onRequestSettings?()
            return true
        default:
            break
        }

        // Quick paste: modifier (Control by default) + 1…9. Shift = plain text; Option = copy only
        // (unless Option is the quick-paste modifier itself).
        let quick = settings.quickPasteModifier
        if let number = Self.numberKeys[key], settings.quickPasteNumbers,
           flags.contains(quick.flag),
           flags.subtracting([quick.flag, .shift, .option]).isEmpty {
            let extra = flags.subtracting(quick.flag)
            let mode: ActivationMode = extra.contains(.option) ? .copyOnly
                : extra.contains(.shift) ? .pastePlainText : .paste
            model.activate(number: number, mode)
            return true
        }
        return false
    }

    // MARK: Window

    private func makePanelIfNeeded() -> ClipboardPanel {
        if let panel { return panel }
        let size = settings.panelSize.size
        let panel = ClipboardPanel(contentRect: NSRect(origin: .zero, size: size))
        panel.delegate = self
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }

        let effect = NSVisualEffectView()
        DisplayAccessibility.apply(to: effect, material: .popover)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]

        let root = PanelRootView(model: model, settings: settings, history: history)
        let hosting = FirstClickHostingView(rootView: root)
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = effect.bounds
        effect.addSubview(hosting)

        panel.contentView = effect
        self.panel = panel
        self.effectView = effect
        return panel
    }

    /// A hairline border; thicker and more opaque with Increase Contrast.
    private func updateBorder() {
        guard let layer = effectView?.layer else { return }
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer.borderWidth = highContrast ? 1.5 : 0.5
        layer.borderColor = (highContrast ? NSColor.labelColor : NSColor.separatorColor).cgColor
    }

    /// Where the panel goes: on the screen with the mouse, centered, near the pointer, or under the text cursor.
    private func frame(for size: NSSize) -> NSRect {
        // Where the user last left it, if that spot is still on a connected display.
        if settings.panelPosition == .remembered, let saved = settings.panelFrame.map(NSRectFromString),
           saved.width >= ClipboardPanel.minimumSize.width,
           let screen = NSScreen.screens.max(by: { $0.frame.intersection(saved).area < $1.frame.intersection(saved).area }),
           screen.frame.intersects(saved) {
            return clamp(saved, to: screen.visibleFrame)
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame

        func centered(on screen: NSScreen) -> NSRect {
            let vf = screen.visibleFrame
            // Slightly above center, like Spotlight.
            return NSRect(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.56 - size.height / 2,
                          width: size.width, height: size.height)
        }

        var rect: NSRect
        switch settings.panelPosition {
        case .screenCenter, .remembered:
            rect = centered(on: screen)
        case .mouse:
            rect = NSRect(x: mouse.x - 40, y: mouse.y - size.height + 20, width: size.width, height: size.height)
        case .textCursor:
            if let caret = CaretLocator.caretRect() {
                rect = NSRect(x: caret.minX - 24, y: caret.minY - size.height - 8, width: size.width, height: size.height)
                // Not enough room below the caret: put it above.
                if rect.minY < (NSScreen.screens.first { $0.frame.contains(caret.origin) } ?? screen).visibleFrame.minY {
                    rect.origin.y = caret.maxY + 8
                }
                let caretScreen = NSScreen.screens.first { $0.frame.contains(caret.origin) } ?? screen
                return clamp(rect, to: caretScreen.visibleFrame)
            }
            rect = centered(on: screen)
        }
        return clamp(rect, to: visible)
    }

    private func clamp(_ rect: NSRect, to bounds: NSRect) -> NSRect {
        var r = rect
        r.size.width = min(r.width, bounds.width - 16)
        r.size.height = min(r.height, bounds.height - 16)
        r.origin.x = min(max(r.minX, bounds.minX + 8), bounds.maxX - r.width - 8)
        r.origin.y = min(max(r.minY, bounds.minY + 8), bounds.maxY - r.height - 8)
        return r
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
