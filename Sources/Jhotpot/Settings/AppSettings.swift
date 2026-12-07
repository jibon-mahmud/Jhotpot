import AppKit
import JhotpotCore
import Combine

enum PanelPosition: String, CaseIterable, Codable, Sendable {
    /// Centered on the screen that contains the mouse pointer.
    case screenCenter
    /// Near the mouse pointer.
    case mouse
    /// Near the text cursor of the focused field (falls back to screen center).
    case textCursor
    /// Wherever (and at whatever size) the user last dragged or resized it.
    case remembered
}

/// Where the minimized (pinned) panel's bubble sits on screen.
enum BubblePosition: String, CaseIterable, Codable, Sendable {
    case rightCenter, leftCenter, topRight, bottomRight, topLeft, bottomLeft
    /// Wherever the user last dragged the bubble.
    case custom

    var title: String {
        switch self {
        case .rightCenter: String(localized: "Right edge (center)")
        case .leftCenter: String(localized: "Left edge (center)")
        case .topRight: String(localized: "Top right corner")
        case .bottomRight: String(localized: "Bottom right corner")
        case .topLeft: String(localized: "Top left corner")
        case .bottomLeft: String(localized: "Bottom left corner")
        case .custom: String(localized: "Where I dragged it")
        }
    }
}

/// What the panel shrinks into when minimized.
enum MinimizedLook: String, CaseIterable, Codable, Sendable {
    case bubble, tab
}

/// The screen edge an edge tab sits on.
enum TabEdge: String, CaseIterable, Codable, Sendable {
    case right, left, bottom

    var title: String {
        switch self {
        case .right: String(localized: "Right edge")
        case .left: String(localized: "Left edge")
        case .bottom: String(localized: "Bottom edge")
        }
    }
}

enum PanelSize: String, CaseIterable, Codable, Sendable {
    case compact, regular, large

    var size: NSSize {
        switch self {
        case .compact: NSSize(width: 580, height: 380)
        case .regular: NSSize(width: 680, height: 460)
        case .large: NSSize(width: 820, height: 560)
        }
    }
}

enum AppearanceMode: String, CaseIterable, Codable, Sendable {
    case system, light, dark

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Modifier held with 1…9 in the panel to paste one of the first nine items.
enum QuickPasteModifier: String, CaseIterable, Codable, Sendable {
    case control, command, option

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .control: .control
        case .command: .command
        case .option: .option
        }
    }

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .command: "⌘"
        case .option: "⌥"
        }
    }

    var spokenName: String {
        switch self {
        case .control: String(localized: "Control")
        case .command: String(localized: "Command")
        case .option: String(localized: "Option")
        }
    }
}

/// All user preferences, persisted in UserDefaults. Every optional feature has a toggle.
/// Clipboard history is never stored here.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings(defaults: .standard)

    private let defaults: UserDefaults

    // MARK: General
    @Published var showMenuBarIcon: Bool { didSet { save(showMenuBarIcon, .showMenuBarIcon) } }
    @Published var panelPosition: PanelPosition { didSet { save(panelPosition.rawValue, .panelPosition) } }
    @Published var panelSize: PanelSize { didSet { save(panelSize.rawValue, .panelSize) } }
    @Published var soundFeedback: Bool { didSet { save(soundFeedback, .soundFeedback) } }
    @Published var appearance: AppearanceMode { didSet { save(appearance.rawValue, .appearance) } }
    @Published var showSourceAppIcons: Bool { didSet { save(showSourceAppIcons, .showSourceAppIcons) } }
    @Published var bubblePosition: BubblePosition { didSet { save(bubblePosition.rawValue, .bubblePosition) } }
    /// Where the user dropped the bubble (screen coordinates, `NSStringFromPoint`), used with `.custom`.
    @Published var bubbleOrigin: String? {
        didSet {
            if let bubbleOrigin { save(bubbleOrigin, .bubbleOrigin) } else { defaults.removeObject(forKey: Key.bubbleOrigin.rawValue) }
        }
    }
    /// Screenshots: new image files in the screenshot folder are added to history (and the clipboard).
    @Published var captureScreenshots: Bool { didSet { save(captureScreenshots, .captureScreenshots) } }
    @Published var screenshotsToClipboard: Bool { didSet { save(screenshotsToClipboard, .screenshotsToClipboard) } }
    /// Folder to watch; nil = follow the folder macOS saves screenshots to.
    @Published var screenshotFolder: String? {
        didSet {
            if let screenshotFolder { save(screenshotFolder, .screenshotFolder) } else { defaults.removeObject(forKey: Key.screenshotFolder.rawValue) }
        }
    }
    // MARK: Minimized
    @Published var minimizedLook: MinimizedLook { didSet { save(minimizedLook.rawValue, .minimizedLook) } }
    /// Bubble size in points, 28…52.
    @Published var bubbleSize: Double { didSet { save(bubbleSize, .bubbleSize) } }
    @Published var tabEdge: TabEdge { didSet { save(tabEdge.rawValue, .tabEdge) } }
    /// Where along its edge the tab sits (0 = top/left, 1 = bottom/right).
    @Published var tabAlong: Double { didSet { save(tabAlong, .tabAlong) } }
    /// The tab was dragged to its spot (shown as "Where I dragged it").
    @Published var tabDragged: Bool { didSet { save(tabDragged, .tabDragged) } }
    @Published var peekOnHover: Bool { didSet { save(peekOnHover, .peekOnHover) } }
    @Published var peekCount: Int { didSet { save(peekCount, .peekCount) } }
    /// Opacity of the bubble/tab while not hovered, 0.3…1.
    @Published var idleOpacity: Double { didSet { save(idleOpacity, .idleOpacity) } }
    @Published var startMinimized: Bool { didSet { save(startMinimized, .startMinimized) } }
    @Published var hideInFullScreen: Bool { didSet { save(hideInFullScreen, .hideInFullScreen) } }

    /// Clicking outside, Esc, ⌥V and pasting minimize the panel to the bubble (true) or close it (false).
    @Published var minimizeInsteadOfClosing: Bool { didSet { save(minimizeInsteadOfClosing, .minimizeInsteadOfClosing) } }
    /// Last user-chosen panel frame (screen coordinates, `NSStringFromRect`), used with `.remembered`.
    @Published var panelFrame: String? {
        didSet {
            if let panelFrame { save(panelFrame, .panelFrame) } else { defaults.removeObject(forKey: Key.panelFrame.rawValue) }
        }
    }
    @Published var hasCompletedOnboarding: Bool { didSet { save(hasCompletedOnboarding, .hasCompletedOnboarding) } }

    // MARK: History
    @Published var maxItems: Int { didSet { save(maxItems, .maxItems) } }
    @Published var retentionDays: Int { didSet { save(retentionDays, .retentionDays) } }
    @Published var maxTextMB: Double { didSet { save(maxTextMB, .maxTextMB) } }
    @Published var maxBinaryMB: Double { didSet { save(maxBinaryMB, .maxBinaryMB) } }
    @Published var captureText: Bool { didSet { save(captureText, .captureText) } }
    @Published var captureRichText: Bool { didSet { save(captureRichText, .captureRichText) } }
    @Published var captureLinks: Bool { didSet { save(captureLinks, .captureLinks) } }
    @Published var captureImages: Bool { didSet { save(captureImages, .captureImages) } }
    @Published var captureFiles: Bool { didSet { save(captureFiles, .captureFiles) } }

    // MARK: Privacy and Security
    @Published var ignoredApps: [IgnoredApp] { didSet { saveCodable(ignoredApps, .ignoredApps) } }
    @Published var honorPrivacyTypes: Bool { didSet { save(honorPrivacyTypes, .honorPrivacyTypes) } }
    @Published var autoDeleteSensitive: Bool { didSet { save(autoDeleteSensitive, .autoDeleteSensitive) } }
    @Published var sensitiveDeleteSeconds: Int { didSet { save(sensitiveDeleteSeconds, .sensitiveDeleteSeconds) } }
    @Published var isPaused: Bool { didSet { save(isPaused, .isPaused) } }
    @Published var clearHistoryOnQuit: Bool { didSet { save(clearHistoryOnQuit, .clearHistoryOnQuit) } }
    @Published var hideFromScreenSharing: Bool { didSet { save(hideFromScreenSharing, .hideFromScreenSharing) } }
    @Published var maskPreviews: Bool { didSet { save(maskPreviews, .maskPreviews) } }

    // MARK: Features (master toggles)
    @Published var pinnedEnabled: Bool { didSet { save(pinnedEnabled, .pinnedEnabled) } }
    @Published var snippetsEnabled: Bool { didSet { save(snippetsEnabled, .snippetsEnabled) } }
    @Published var textExpansionEnabled: Bool { didSet { save(textExpansionEnabled, .textExpansionEnabled) } }
    @Published var quickPasteNumbers: Bool { didSet { save(quickPasteNumbers, .quickPasteNumbers) } }
    @Published var quickPasteModifier: QuickPasteModifier { didSet { save(quickPasteModifier.rawValue, .quickPasteModifier) } }
    @Published var previewPane: Bool { didSet { save(previewPane, .previewPane) } }
    @Published var linkDetection: Bool { didSet { save(linkDetection, .linkDetection) } }
    @Published var notifications: Bool { didSet { save(notifications, .notifications) } }
    @Published var restorePasteboardAfterPaste: Bool { didSet { save(restorePasteboardAfterPaste, .restorePasteboardAfterPaste) } }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        func bool(_ key: Key, _ fallback: Bool) -> Bool { defaults.object(forKey: key.rawValue) as? Bool ?? fallback }
        func int(_ key: Key, _ fallback: Int) -> Int { defaults.object(forKey: key.rawValue) as? Int ?? fallback }
        func double(_ key: Key, _ fallback: Double) -> Double { defaults.object(forKey: key.rawValue) as? Double ?? fallback }
        func raw<T: RawRepresentable>(_ key: Key, _ fallback: T) -> T where T.RawValue == String {
            guard let stored = defaults.string(forKey: key.rawValue), let value = T(rawValue: stored) else { return fallback }
            return value
        }

        showMenuBarIcon = bool(.showMenuBarIcon, true)
        panelPosition = raw(.panelPosition, PanelPosition.screenCenter)
        panelSize = raw(.panelSize, PanelSize.regular)
        soundFeedback = bool(.soundFeedback, false)
        appearance = raw(.appearance, AppearanceMode.system)
        showSourceAppIcons = bool(.showSourceAppIcons, true)
        panelFrame = defaults.string(forKey: Key.panelFrame.rawValue)
        bubblePosition = raw(.bubblePosition, BubblePosition.rightCenter)
        bubbleOrigin = defaults.string(forKey: Key.bubbleOrigin.rawValue)
        minimizeInsteadOfClosing = bool(.minimizeInsteadOfClosing, true)
        captureScreenshots = bool(.captureScreenshots, true)
        minimizedLook = raw(.minimizedLook, MinimizedLook.bubble)
        bubbleSize = min(52, max(28, double(.bubbleSize, 36)))
        tabEdge = raw(.tabEdge, TabEdge.right)
        tabAlong = min(1, max(0, double(.tabAlong, 0.5)))
        tabDragged = bool(.tabDragged, false)
        peekOnHover = bool(.peekOnHover, true)
        peekCount = int(.peekCount, 3) == 5 ? 5 : 3
        idleOpacity = min(1, max(0.3, double(.idleOpacity, 0.6)))
        startMinimized = bool(.startMinimized, true)
        hideInFullScreen = bool(.hideInFullScreen, true)
        screenshotsToClipboard = bool(.screenshotsToClipboard, true)
        screenshotFolder = defaults.string(forKey: Key.screenshotFolder.rawValue)
        hasCompletedOnboarding = bool(.hasCompletedOnboarding, false)

        maxItems = int(.maxItems, 200)
        retentionDays = int(.retentionDays, 0)
        maxTextMB = double(.maxTextMB, 1)
        maxBinaryMB = double(.maxBinaryMB, 20)
        captureText = bool(.captureText, true)
        captureRichText = bool(.captureRichText, true)
        captureLinks = bool(.captureLinks, true)
        captureImages = bool(.captureImages, true)
        captureFiles = bool(.captureFiles, true)

        ignoredApps = (defaults.data(forKey: Key.ignoredApps.rawValue))
            .flatMap { try? JSONDecoder().decode([IgnoredApp].self, from: $0) } ?? IgnoredApp.defaults
        honorPrivacyTypes = bool(.honorPrivacyTypes, true)
        autoDeleteSensitive = bool(.autoDeleteSensitive, true)
        sensitiveDeleteSeconds = int(.sensitiveDeleteSeconds, 60)
        isPaused = bool(.isPaused, false)
        clearHistoryOnQuit = bool(.clearHistoryOnQuit, false)
        hideFromScreenSharing = bool(.hideFromScreenSharing, true)
        maskPreviews = bool(.maskPreviews, false)

        pinnedEnabled = bool(.pinnedEnabled, true)
        snippetsEnabled = bool(.snippetsEnabled, true)
        textExpansionEnabled = bool(.textExpansionEnabled, false)
        quickPasteNumbers = bool(.quickPasteNumbers, true)
        quickPasteModifier = raw(.quickPasteModifier, QuickPasteModifier.control)
        previewPane = bool(.previewPane, true)
        linkDetection = bool(.linkDetection, true)
        notifications = bool(.notifications, true)
        restorePasteboardAfterPaste = bool(.restorePasteboardAfterPaste, false)
    }

    /// Takes over every value from another instance (used after importing settings).
    func adopt(_ other: AppSettings) {
        if panelFrame != other.panelFrame { panelFrame = other.panelFrame }
        if bubblePosition != other.bubblePosition { bubblePosition = other.bubblePosition }
        if bubbleOrigin != other.bubbleOrigin { bubbleOrigin = other.bubbleOrigin }
        if minimizeInsteadOfClosing != other.minimizeInsteadOfClosing { minimizeInsteadOfClosing = other.minimizeInsteadOfClosing }
        if captureScreenshots != other.captureScreenshots { captureScreenshots = other.captureScreenshots }
        if screenshotsToClipboard != other.screenshotsToClipboard { screenshotsToClipboard = other.screenshotsToClipboard }
        if screenshotFolder != other.screenshotFolder { screenshotFolder = other.screenshotFolder }
        if minimizedLook != other.minimizedLook { minimizedLook = other.minimizedLook }
        if bubbleSize != other.bubbleSize { bubbleSize = other.bubbleSize }
        if tabEdge != other.tabEdge { tabEdge = other.tabEdge }
        if tabAlong != other.tabAlong { tabAlong = other.tabAlong }
        if tabDragged != other.tabDragged { tabDragged = other.tabDragged }
        if peekOnHover != other.peekOnHover { peekOnHover = other.peekOnHover }
        if peekCount != other.peekCount { peekCount = other.peekCount }
        if idleOpacity != other.idleOpacity { idleOpacity = other.idleOpacity }
        if startMinimized != other.startMinimized { startMinimized = other.startMinimized }
        if hideInFullScreen != other.hideInFullScreen { hideInFullScreen = other.hideInFullScreen }
        if showMenuBarIcon != other.showMenuBarIcon { showMenuBarIcon = other.showMenuBarIcon }
        if panelPosition != other.panelPosition { panelPosition = other.panelPosition }
        if panelSize != other.panelSize { panelSize = other.panelSize }
        if soundFeedback != other.soundFeedback { soundFeedback = other.soundFeedback }
        if appearance != other.appearance { appearance = other.appearance }
        if showSourceAppIcons != other.showSourceAppIcons { showSourceAppIcons = other.showSourceAppIcons }
        if maxItems != other.maxItems { maxItems = other.maxItems }
        if retentionDays != other.retentionDays { retentionDays = other.retentionDays }
        if maxTextMB != other.maxTextMB { maxTextMB = other.maxTextMB }
        if maxBinaryMB != other.maxBinaryMB { maxBinaryMB = other.maxBinaryMB }
        if captureText != other.captureText { captureText = other.captureText }
        if captureRichText != other.captureRichText { captureRichText = other.captureRichText }
        if captureLinks != other.captureLinks { captureLinks = other.captureLinks }
        if captureImages != other.captureImages { captureImages = other.captureImages }
        if captureFiles != other.captureFiles { captureFiles = other.captureFiles }
        if ignoredApps != other.ignoredApps { ignoredApps = other.ignoredApps }
        if honorPrivacyTypes != other.honorPrivacyTypes { honorPrivacyTypes = other.honorPrivacyTypes }
        if autoDeleteSensitive != other.autoDeleteSensitive { autoDeleteSensitive = other.autoDeleteSensitive }
        if sensitiveDeleteSeconds != other.sensitiveDeleteSeconds { sensitiveDeleteSeconds = other.sensitiveDeleteSeconds }
        if isPaused != other.isPaused { isPaused = other.isPaused }
        if clearHistoryOnQuit != other.clearHistoryOnQuit { clearHistoryOnQuit = other.clearHistoryOnQuit }
        if hideFromScreenSharing != other.hideFromScreenSharing { hideFromScreenSharing = other.hideFromScreenSharing }
        if maskPreviews != other.maskPreviews { maskPreviews = other.maskPreviews }
        if pinnedEnabled != other.pinnedEnabled { pinnedEnabled = other.pinnedEnabled }
        if snippetsEnabled != other.snippetsEnabled { snippetsEnabled = other.snippetsEnabled }
        if textExpansionEnabled != other.textExpansionEnabled { textExpansionEnabled = other.textExpansionEnabled }
        if quickPasteNumbers != other.quickPasteNumbers { quickPasteNumbers = other.quickPasteNumbers }
        if quickPasteModifier != other.quickPasteModifier { quickPasteModifier = other.quickPasteModifier }
        if previewPane != other.previewPane { previewPane = other.previewPane }
        if linkDetection != other.linkDetection { linkDetection = other.linkDetection }
        if notifications != other.notifications { notifications = other.notifications }
        if restorePasteboardAfterPaste != other.restorePasteboardAfterPaste { restorePasteboardAfterPaste = other.restorePasteboardAfterPaste }
    }

    /// Re-reads everything from UserDefaults; invalid stored values fall back to defaults.
    func reloadFromDefaults() {
        adopt(AppSettings(defaults: defaults))
    }

    // MARK: Export / import (JSON; never includes clipboard history or snippets)

    enum TransferError: Error {
        case notASettingsFile
    }

    /// Keys that are state, not preferences, and are not exported.
    /// (The panel frame is specific to this Mac's displays.)
    private static let nonTransferableKeys: Set<Key> = [.hasCompletedOnboarding, .isPaused, .panelFrame, .bubbleOrigin, .screenshotFolder, .tabAlong, .tabDragged]

    func exportJSON(shortcuts: ShortcutStore) throws -> Data {
        var values: [String: Any] = [:]
        for key in Key.allCases where !Self.nonTransferableKeys.contains(key) {
            if key == .ignoredApps {
                values[key.rawValue] = ignoredApps.map { ["bundleIdentifier": $0.bundleIdentifier, "name": $0.name] }
            } else if let value = defaults.object(forKey: key.rawValue) {
                values[key.rawValue] = value
            }
        }
        var shortcutValues: [String: Any] = [:]
        for action in ShortcutAction.allCases {
            if let shortcut = shortcuts.shortcut(for: action) {
                shortcutValues[action.rawValue] = ["keyCode": shortcut.keyCode, "modifiers": shortcut.modifiers]
            } else {
                shortcutValues[action.rawValue] = NSNull()
            }
        }
        let root: [String: Any] = [
            "format": "Jhotpot Settings",
            "version": 1,
            "settings": values,
            "shortcuts": shortcutValues,
        ]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    /// Applies a settings file. Unknown keys and values of the wrong type are ignored.
    func importJSON(_ data: Data, shortcuts: ShortcutStore) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              ["Jhotpot Settings", LegacyNames.settingsExportFormat].contains(root["format"] as? String ?? ""),
              let values = root["settings"] as? [String: Any] else { throw TransferError.notASettingsFile }

        for key in Key.allCases where !Self.nonTransferableKeys.contains(key) {
            guard let value = values[key.rawValue] else { continue }
            if key == .ignoredApps {
                guard let list = value as? [[String: String]] else { continue }
                let apps = list.compactMap { entry -> IgnoredApp? in
                    guard let id = entry["bundleIdentifier"], !id.isEmpty else { return nil }
                    return IgnoredApp(bundleIdentifier: id, name: entry["name"] ?? id)
                }
                if let encoded = try? JSONEncoder().encode(apps) { defaults.set(encoded, forKey: key.rawValue) }
            } else if value is NSNumber || value is String {
                defaults.set(value, forKey: key.rawValue)
            }
        }
        reloadFromDefaults()

        if let shortcutValues = root["shortcuts"] as? [String: Any] {
            for action in ShortcutAction.allCases {
                guard let entry = shortcutValues[action.rawValue] else { continue }
                if entry is NSNull {
                    shortcuts.set(nil, for: action)
                } else if let dict = entry as? [String: Any],
                          let keyCode = (dict["keyCode"] as? NSNumber)?.uint32Value,
                          let modifiers = (dict["modifiers"] as? NSNumber)?.uintValue {
                    let shortcut = Shortcut(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: modifiers))
                    if shortcuts.problem(with: shortcut, for: action, quickPaste: quickPasteModifier) == nil
                        || shortcuts.shortcut(for: action) == shortcut {
                        shortcuts.set(shortcut, for: action)
                    }
                }
            }
        }
    }

    /// Snapshot handed to the pasteboard monitor.
    var captureSettings: CaptureSettings {
        var c = CaptureSettings()
        c.captureText = captureText
        c.captureRichText = captureRichText
        c.captureLinks = captureLinks
        c.captureImages = captureImages
        c.captureFiles = captureFiles
        c.linkDetection = linkDetection
        c.honorPrivacyTypes = honorPrivacyTypes
        c.ignoredBundleIdentifiers = Set(ignoredApps.map(\.bundleIdentifier))
        c.maxTextBytes = Int(maxTextMB * 1024 * 1024)
        c.maxBinaryBytes = Int(maxBinaryMB * 1024 * 1024)
        return c
    }

    var retentionPolicy: RetentionPolicy {
        RetentionPolicy(maxItems: maxItems, retentionDays: retentionDays)
    }

    // MARK: Persistence

    enum Key: String, CaseIterable {
        case showMenuBarIcon, panelPosition, panelSize, soundFeedback, appearance, showSourceAppIcons, hasCompletedOnboarding
        case panelFrame, bubblePosition, bubbleOrigin, minimizeInsteadOfClosing
        case captureScreenshots, screenshotsToClipboard, screenshotFolder
        case minimizedLook, bubbleSize, tabEdge, tabAlong, tabDragged, peekOnHover, peekCount, idleOpacity
        case startMinimized, hideInFullScreen
        case maxItems, retentionDays, maxTextMB, maxBinaryMB
        case captureText, captureRichText, captureLinks, captureImages, captureFiles
        case ignoredApps, honorPrivacyTypes, autoDeleteSensitive, sensitiveDeleteSeconds, isPaused
        case clearHistoryOnQuit, hideFromScreenSharing, maskPreviews
        case pinnedEnabled, snippetsEnabled, textExpansionEnabled, quickPasteNumbers, quickPasteModifier, previewPane
        case linkDetection, notifications, restorePasteboardAfterPaste
    }

    private func save(_ value: Any, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }

    /// Back to the default: centered on the screen with the pointer, at the chosen size.
    func resetPanelPlacement() {
        panelFrame = nil
        panelPosition = .screenCenter
    }

    private func saveCodable<T: Encodable>(_ value: T, _ key: Key) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key.rawValue)
        }
    }
}
