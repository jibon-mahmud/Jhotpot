import AppKit
import ClipFlowCore
import SwiftUI
import UniformTypeIdentifiers

// Settings tabs. All state lives in AppSettings / ShortcutStore / view models (no @State, which
// needs Xcode's macro plugin). Every optional feature has a toggle.

private let tabWidth: CGFloat = SettingsLayout.width
/// Long tabs scroll within this height so the window always fits on a laptop screen.
private let scrollingTabHeight: CGFloat = SettingsLayout.height

// MARK: - General

/// Transient UI state for the General tab.
@MainActor
final class GeneralSettingsModel: ObservableObject {
    @Published var message: String?
}

struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var permissions: PermissionsModel
    let shortcuts: ShortcutStore
    @StateObject private var model = GeneralSettingsModel()

    var body: some View {
        Form {
            Section {
                Toggle(String(localized: "Open Jhotpot when I log in"), isOn: Binding(
                    get: { permissions.launchAtLogin },
                    set: { permissions.setLaunchAtLogin($0) }
                ))
                if let error = permissions.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(String(localized: "Show menu bar icon"), isOn: $settings.showMenuBarIcon)
                if !settings.showMenuBarIcon {
                    Text("Without the icon, open Jhotpot again from Applications or Spotlight to reach Settings. The hotkey keeps working.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(String(localized: "Clipboard panel")) {
                Picker(String(localized: "Position"), selection: $settings.panelPosition) {
                    Text("Centered on the screen with the pointer").tag(PanelPosition.screenCenter)
                    Text("Near the pointer").tag(PanelPosition.mouse)
                    Text("Near the text cursor").tag(PanelPosition.textCursor)
                    Text("Where I left it").tag(PanelPosition.remembered)
                }
                if settings.panelPosition == .textCursor {
                    Text("Uses Accessibility to find the cursor. Where an app doesn't report it, the panel opens centered.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Drag the panel's top bar to move it and any edge or corner to resize it. It then opens where you left it.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(String(localized: "Reset Position & Size")) { settings.resetPanelPlacement() }
                        .disabled(settings.panelFrame == nil && settings.panelPosition != .remembered)
                }
                Text("Minimizing, the bubble and the edge tab are set in the Minimized tab.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker(String(localized: "Size"), selection: $settings.panelSize) {
                    Text("Compact").tag(PanelSize.compact)
                    Text("Regular").tag(PanelSize.regular)
                    Text("Large").tag(PanelSize.large)
                }
                Picker(String(localized: "Appearance"), selection: $settings.appearance) {
                    Text("Match System").tag(AppearanceMode.system)
                    Text("Light").tag(AppearanceMode.light)
                    Text("Dark").tag(AppearanceMode.dark)
                }
                Toggle(String(localized: "Show source app icons"), isOn: $settings.showSourceAppIcons)
                Toggle(String(localized: "Play a sound when an item is pasted"), isOn: $settings.soundFeedback)
            }
            Section(String(localized: "Settings file")) {
                HStack {
                    Button(String(localized: "Export Settings…")) { exportSettings() }
                    Button(String(localized: "Import Settings…")) { importSettings() }
                    Spacer()
                }
                Text(model.message ?? String(localized: "Saves preferences and shortcuts as JSON. Never includes clipboard history or snippets."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Jhotpot Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.exportJSON(shortcuts: shortcuts).write(to: url, options: .atomic)
            model.message = String(localized: "Settings exported.")
        } catch {
            model.message = String(localized: "Export failed. Choose another location.")
        }
        AccessibilityAnnouncer.announce(model.message ?? "")
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.importJSON(Data(contentsOf: url), shortcuts: shortcuts)
            model.message = String(localized: "Settings imported.")
        } catch {
            model.message = String(localized: "That file is not a Jhotpot settings file.")
        }
        AccessibilityAnnouncer.announce(model.message ?? "")
    }
}

// MARK: - Shortcuts

struct ShortcutsSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var shortcuts: ShortcutStore

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.globalActions) { action in
                    ShortcutRow(action: action, store: shortcuts, settings: settings)
                }
            } header: {
                Text("Global shortcuts")
            } footer: {
                Text("Work in every app.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(ShortcutAction.panelActions) { action in
                    ShortcutRow(action: action, store: shortcuts, settings: settings)
                }
                // One picker: Off, or the modifier to use. Quick paste works only when a shortcut is chosen.
                Picker(String(localized: "Quick paste items 1–9"), selection: Binding<QuickPasteModifier?>(
                    get: { settings.quickPasteNumbers ? settings.quickPasteModifier : nil },
                    set: { choice in
                        if let choice {
                            settings.quickPasteModifier = choice
                            settings.quickPasteNumbers = true
                        } else {
                            settings.quickPasteNumbers = false
                        }
                    }
                )) {
                    Text("Off").tag(QuickPasteModifier?.none)
                    ForEach(QuickPasteModifier.allCases, id: \.self) { modifier in
                        Text("\(modifier.symbol)1 … \(modifier.symbol)9  (\(modifier.spokenName))").tag(QuickPasteModifier?.some(modifier))
                    }
                }
                Text(settings.quickPasteNumbers
                     ? "Works in any app while the panel or the bubble is on screen (add ⇧ for plain text\(settings.quickPasteModifier == .option ? "" : ", ⌥ to copy only")). When Jhotpot is hidden the keys work normally."
                     : "Off: the number keys never paste; they behave normally everywhere.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("In the clipboard panel")
            } footer: {
                Text("Fixed: ↩ paste, ⌥↩ copy only, ↑↓ move, Tab filters, Space preview, Esc close, ⌦ delete, ⌥P pin the panel open, ⌥M minimize to the bubble.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Label {
                    Text("⌘C, ⌘X and ⌘V are never intercepted or remapped. They keep their normal macOS behavior everywhere: ⌘C and ⌘X put things on the clipboard, ⌘V pastes the latest item. Jhotpot only watches the clipboard, so these three can't be changed here.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - History

struct HistorySettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var history: HistoryController
    let clearHistory: () -> Void

    private let itemChoices = [50, 100, 200, 500, 1_000, 2_000]
    private let retentionChoices = [0, 1, 2, 7, 30, 90, 365]
    private let textChoices: [Double] = [0.25, 1, 5, 10]
    private let binaryChoices: [Double] = [5, 20, 50, 100]

    var body: some View {
        Form {
            Section(String(localized: "Limits")) {
                Picker(String(localized: "Keep up to"), selection: $settings.maxItems) {
                    ForEach(itemChoices, id: \.self) { Text("\($0) items").tag($0) }
                }
                Picker(String(localized: "Delete items older than"), selection: $settings.retentionDays) {
                    ForEach(retentionChoices, id: \.self) { days in
                        Text(days == 0 ? String(localized: "Never") : String(localized: "\(days) day(s)")).tag(days)
                    }
                }
                Text("Pinned items are never removed by these limits.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker(String(localized: "Largest text to keep"), selection: $settings.maxTextMB) {
                    ForEach(textChoices, id: \.self) { Text(Self.megabytes($0)).tag($0) }
                }
                Picker(String(localized: "Largest image to keep"), selection: $settings.maxBinaryMB) {
                    ForEach(binaryChoices, id: \.self) { Text(Self.megabytes($0)).tag($0) }
                }
            }
            Section(String(localized: "Capture")) {
                Toggle(String(localized: "Text"), isOn: $settings.captureText)
                Toggle(String(localized: "Rich text formatting (RTF, HTML)"), isOn: $settings.captureRichText)
                    .disabled(!settings.captureText)
                Toggle(String(localized: "Links"), isOn: $settings.captureLinks)
                Toggle(String(localized: "Images"), isOn: $settings.captureImages)
                Toggle(String(localized: "Files and folders"), isOn: $settings.captureFiles)
            }
            Section {
                Toggle(String(localized: "Add new screenshots to Jhotpot"), isOn: $settings.captureScreenshots)
                Toggle(String(localized: "Also put them on the clipboard (⌘V pastes right away)"), isOn: $settings.screenshotsToClipboard)
                    .disabled(!settings.captureScreenshots)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Folder")
                        Text(screenshotFolderPath)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(String(localized: "Choose…")) { chooseScreenshotFolder() }
                    if settings.screenshotFolder != nil {
                        Button(String(localized: "Use macOS Folder")) { settings.screenshotFolder = nil }
                    }
                }
                .disabled(!settings.captureScreenshots)
            } header: {
                Text("Screenshots")
            } footer: {
                Text("Each new screenshot saved in this folder (⌘⇧3, ⌘⇧4, ⌘⇧5) is added to Jhotpot, encrypted. The file is kept. A folder in your home folder (like ~/Screenshots) needs no permission; Desktop, Documents or Downloads make macOS ask once.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(history.items.count) item(s) in history")
                        Text("\(history.items.filter(\.metadata.isPinned).count) pinned")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(String(localized: "Clear History Now…"), role: .destructive, action: clearHistory)
                        .disabled(history.items.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var screenshotFolderPath: String {
        let url = settings.screenshotFolder.map { URL(fileURLWithPath: $0) } ?? ScreenshotWatcher.systemScreenshotFolder
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        return settings.screenshotFolder == nil ? String(localized: "\(path) (macOS screenshot folder)") : path
    }

    private func chooseScreenshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = ScreenshotWatcher.systemScreenshotFolder
        panel.message = String(localized: "Choose the folder your screenshots are saved to.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.screenshotFolder = url.path
    }

    private static func megabytes(_ value: Double) -> String {
        value < 1 ? String(localized: "\(Int(value * 1024)) KB") : String(localized: "\(Int(value)) MB")
    }
}

// MARK: - Privacy and Security

struct PrivacySettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject var permissions: PermissionsModel
    @ObservedObject var expansion: TextExpansionService

    private let sensitiveChoices = [15, 30, 60, 120, 300, 900]

    var body: some View {
        Form {
            Section(String(localized: "Capturing")) {
                Toggle(String(localized: "Pause capturing"), isOn: $settings.isPaused)
                Toggle(String(localized: "Skip items that apps mark as concealed or temporary"), isOn: $settings.honorPrivacyTypes)
                Text("Password managers and some other apps label secrets as concealed, transient or auto-generated. With this on, those are never stored.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                IgnoredAppsEditor()
            } header: {
                Text("Ignored apps")
            } footer: {
                Text("Nothing copied in these apps is ever stored.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(String(localized: "Sensitive data")) {
                Toggle(String(localized: "Auto-delete items that look like passwords, keys or card numbers"), isOn: $settings.autoDeleteSensitive)
                Picker(String(localized: "Delete them after"), selection: $settings.sensitiveDeleteSeconds) {
                    ForEach(sensitiveChoices, id: \.self) { seconds in
                        Text(seconds < 60 ? String(localized: "\(seconds) seconds") : String(localized: "\(seconds / 60) minute(s)")).tag(seconds)
                    }
                }
                .disabled(!settings.autoDeleteSensitive)
                Toggle(String(localized: "Clear history when Jhotpot quits"), isOn: $settings.clearHistoryOnQuit)
                Toggle(String(localized: "Restore my previous clipboard after pasting"), isOn: $settings.restorePasteboardAfterPaste)
            }
            Section(String(localized: "Display")) {
                Toggle(String(localized: "Hide the panel from screen sharing and screenshots"), isOn: $settings.hideFromScreenSharing)
                Toggle(String(localized: "Hide item previews until selected"), isOn: $settings.maskPreviews)
            }
            Section {
                PermissionStatusRow(
                    title: String(localized: "Accessibility"),
                    purpose: String(localized: "Pastes into the app you were using, and finds the text cursor."),
                    granted: permissions.accessibilityGranted,
                    action: { permissions.requestAccessibility() }
                )
                PermissionStatusRow(
                    title: String(localized: "Input Monitoring"),
                    purpose: String(localized: "Only for text expansion (off by default)."),
                    granted: expansion.inputMonitoringGranted,
                    action: { expansion.requestInputMonitoring() }
                )
            } header: {
                Text("Permissions")
            } footer: {
                Text("All data stays on this Mac. Jhotpot has no network access.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth, height: scrollingTabHeight)
        .onAppear { expansion.refreshPermission() }
    }
}

private struct PermissionStatusRow: View {
    let title: String
    let purpose: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(purpose).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PermissionBadge(granted: granted, grantedText: String(localized: "Allowed"), missingText: String(localized: "Not allowed"))
            if !granted {
                Button(String(localized: "Open Settings…"), action: action)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ignored-app list with add (running apps or any app) / remove / reset.
@MainActor
final class IgnoredAppsModel: ObservableObject {
    @Published var selection: String?
}

private struct IgnoredAppsEditor: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var model = IgnoredAppsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            List(selection: $model.selection) {
                ForEach(settings.ignoredApps) { app in
                    HStack(spacing: 8) {
                        AppIconView(bundleIdentifier: app.bundleIdentifier)
                            .frame(width: 16, height: 16)
                        Text(app.name)
                        Spacer()
                        Text(app.bundleIdentifier)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .tag(app.bundleIdentifier)
                    .accessibilityElement(children: .combine)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 150)
            .accessibilityLabel(String(localized: "Ignored apps"))

            HStack(spacing: 6) {
                Menu {
                    ForEach(runningApps, id: \.bundleIdentifier) { app in
                        Button(app.name) { add(app) }
                    }
                    if !runningApps.isEmpty { Divider() }
                    Button(String(localized: "Choose an App…")) { chooseApp() }
                } label: {
                    Label(String(localized: "Add"), systemImage: "plus")
                }
                .fixedSize()
                Button {
                    if let id = model.selection {
                        settings.ignoredApps.removeAll { $0.bundleIdentifier == id }
                        model.selection = nil
                    }
                } label: {
                    Label(String(localized: "Remove"), systemImage: "minus")
                }
                .disabled(model.selection == nil)
                Spacer()
                Button(String(localized: "Reset to Defaults")) {
                    settings.ignoredApps = IgnoredApp.defaults
                }
            }
        }
    }

    private var runningApps: [IgnoredApp] {
        let ignored = Set(settings.ignoredApps.map(\.bundleIdentifier))
        let ownID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> IgnoredApp? in
                guard let id = app.bundleIdentifier, id != ownID, !ignored.contains(id) else { return nil }
                return IgnoredApp(bundleIdentifier: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func add(_ app: IgnoredApp) {
        guard !settings.ignoredApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) else { return }
        settings.ignoredApps.append(app)
        model.selection = app.bundleIdentifier
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            add(IgnoredApp(bundleIdentifier: id, name: name))
        }
    }
}

// MARK: - Features

struct FeaturesSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: String(localized: "Pinned items"),
                              detail: String(localized: "Keep chosen items at the top, exempt from limits."),
                              isOn: $settings.pinnedEnabled)
                FeatureToggle(title: String(localized: "Snippets"),
                              detail: String(localized: "Saved text blocks in the panel's Snippets filter."),
                              isOn: $settings.snippetsEnabled)
                FeatureToggle(title: String(localized: "Text expansion"),
                              detail: String(localized: "Type a snippet's abbreviation to expand it. Needs Input Monitoring."),
                              isOn: $settings.textExpansionEnabled)
                    .disabled(!settings.snippetsEnabled)
                FeatureToggle(title: String(localized: "Quick paste numbers"),
                              detail: String(localized: "\(settings.quickPasteModifier.symbol)1…\(settings.quickPasteModifier.symbol)9 paste the first nine items."),
                              isOn: $settings.quickPasteNumbers)
                FeatureToggle(title: String(localized: "Preview pane"),
                              detail: String(localized: "Show the selected item's full content beside the list."),
                              isOn: $settings.previewPane)
                FeatureToggle(title: String(localized: "Link detection"),
                              detail: String(localized: "Store copied URLs as links. Off: they are stored as plain text."),
                              isOn: $settings.linkDetection)
                FeatureToggle(title: String(localized: "Notifications"),
                              detail: String(localized: "Short on-screen messages such as “Copied”. Permission warnings always show."),
                              isOn: $settings.notifications)
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FeatureToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Minimized

/// One row of the Minimized tab, findable by the search field (title, detail and extra keywords).
private struct MinRow<Control: View>: View {
    let title: String
    let detail: String
    let keywords: String
    let query: String
    @ViewBuilder let control: () -> Control

    var matches: Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let haystack = (title + " " + detail + " " + keywords).lowercased()
        return q.split(separator: " ").allSatisfy { haystack.contains($0) }
    }

    var body: some View {
        if matches {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(highlighted(title)).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control()
            }
            .accessibilityElement(children: .contain)
        }
    }

    /// The matching part of the title is highlighted (and bold, so it never relies on colour alone).
    private func highlighted(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, let range = attributed.range(of: q, options: .caseInsensitive) {
            attributed[range].backgroundColor = .yellow.opacity(0.45)
            attributed[range].font = .body.bold()
        }
        return attributed
    }
}

@MainActor
final class SettingsSearchModel: ObservableObject {
    @Published var query = ""
}

struct MinimizedSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var search = SettingsSearchModel()

    private var rowsMatching: Int {
        let q = search.query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return 1 }
        return Self.index.filter { text in q.split(separator: " ").allSatisfy { text.contains($0) } }.count
    }

    /// Searchable text of every row (kept in step with the rows below).
    private static let index: [String] = [
        "when the panel hides minimize bubble close completely esc click outside",
        "look bubble edge tab shape",
        "bubble size big small points",
        "position place edge corner drag where i dragged it",
        "peek on hover recent items preview paste",
        "fade when idle opacity transparent faint quiet",
        "start minimized at login launch startup",
        "hide in full screen and presentations fullscreen video keynote zoom",
    ]

    var body: some View {
        Form {
            Section {
                TextField(String(localized: "Search settings"), text: $search.query, prompt: Text("Search settings (try “bubble”, “fade”, “full screen”)"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel(String(localized: "Search settings"))
            }
            Section {
                MinRow(title: String(localized: "When the panel hides"), detail: String(localized: "Clicking outside, pasting, Esc and ⌥V"),
                       keywords: "minimize bubble close completely esc click outside", query: search.query) {
                    Picker("", selection: $settings.minimizeInsteadOfClosing) {
                        Text("Minimize").tag(true)
                        Text("Close").tag(false)
                    }
                    .labelsHidden().fixedSize()
                }
                MinRow(title: String(localized: "Look"), detail: String(localized: "What the panel shrinks into"),
                       keywords: "bubble edge tab shape", query: search.query) {
                    Picker("", selection: $settings.minimizedLook) {
                        Text("Bubble").tag(MinimizedLook.bubble)
                        Text("Edge tab").tag(MinimizedLook.tab)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                MinRow(title: String(localized: "Bubble size"), detail: String(localized: "28 to 52 points"),
                       keywords: "big small points", query: search.query) {
                    HStack {
                        Slider(value: $settings.bubbleSize, in: 28...52, step: 1)
                            .frame(width: 160)
                            .accessibilityLabel(String(localized: "Bubble size"))
                            .accessibilityValue(String(localized: "\(Int(settings.bubbleSize)) points"))
                        Text("\(Int(settings.bubbleSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    .disabled(settings.minimizedLook != .bubble)
                }
                MinRow(title: String(localized: "Position"),
                       detail: settings.minimizedLook == .bubble ? String(localized: "Or drag the bubble anywhere") : String(localized: "Or drag the tab; it snaps to an edge"),
                       keywords: "place edge corner drag where i dragged it", query: search.query) {
                    if settings.minimizedLook == .bubble {
                        Picker("", selection: Binding(
                            get: { settings.bubblePosition },
                            set: { value in
                                if value != .custom { settings.bubbleOrigin = nil }
                                settings.bubblePosition = value
                            })) {
                            ForEach(BubblePosition.allCases.filter { $0 != .custom || settings.bubbleOrigin != nil }, id: \.self) {
                                Text($0.title).tag($0)
                            }
                        }
                        .labelsHidden().fixedSize()
                    } else {
                        Picker("", selection: Binding<String>(
                            get: { settings.tabDragged ? "custom" : settings.tabEdge.rawValue },
                            set: { value in
                                if let edge = TabEdge(rawValue: value) {
                                    settings.tabEdge = edge
                                    settings.tabAlong = 0.5
                                    settings.tabDragged = false
                                }
                            })) {
                            ForEach(TabEdge.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                            if settings.tabDragged { Text("Where I dragged it").tag("custom") }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                MinRow(title: String(localized: "Peek on hover"), detail: String(localized: "Recent items beside the bubble; click one to paste or drag it out"),
                       keywords: "recent items preview paste drag", query: search.query) {
                    HStack {
                        Picker("", selection: $settings.peekCount) {
                            Text("3 items").tag(3)
                            Text("5 items").tag(5)
                        }
                        .labelsHidden().fixedSize().disabled(!settings.peekOnHover)
                        Toggle("", isOn: $settings.peekOnHover).labelsHidden().toggleStyle(.switch)
                            .accessibilityLabel(String(localized: "Peek on hover"))
                    }
                }
                MinRow(title: String(localized: "Fade when idle"), detail: String(localized: "How visible it is when you are not using it"),
                       keywords: "opacity transparent faint quiet", query: search.query) {
                    HStack {
                        Slider(value: $settings.idleOpacity, in: 0.3...1, step: 0.05)
                            .frame(width: 160)
                            .accessibilityLabel(String(localized: "Fade when idle"))
                            .accessibilityValue("\(Int((settings.idleOpacity * 100).rounded()))%")
                        Text("\(Int((settings.idleOpacity * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                MinRow(title: String(localized: "Start minimized at login"), detail: String(localized: "After a restart, Jhotpot waits as a bubble or tab"),
                       keywords: "login launch startup", query: search.query) {
                    Toggle("", isOn: $settings.startMinimized).labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "Start minimized at login"))
                }
                MinRow(title: String(localized: "Hide in full screen and presentations"), detail: String(localized: "Steps aside for full-screen apps, comes back after"),
                       keywords: "fullscreen video keynote zoom", query: search.query) {
                    Toggle("", isOn: $settings.hideInFullScreen).labelsHidden().toggleStyle(.switch)
                        .accessibilityLabel(String(localized: "Hide in full screen and presentations"))
                }
                if rowsMatching == 0 {
                    Text("No settings match.").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Right-click the bubble or tab for Open, Pause, Settings, Hide and Quit. Hover the bubble for its ×.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: tabWidth, height: scrollingTabHeight)
    }
}
