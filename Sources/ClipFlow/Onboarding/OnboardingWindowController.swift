import AppKit
import ServiceManagement
import SwiftUI

/// Live permission and login-item state for onboarding (and later the Settings privacy tab).
@MainActor
final class PermissionsModel: ObservableObject {
    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var launchAtLoginError: String?
    private var timer: Timer?
    private var watchers = 0
    let pasteService: PasteService

    init(pasteService: PasteService) {
        self.pasteService = pasteService
    }

    /// Polls once a second while visible: macOS sends no notification when Accessibility is granted.
    func startWatching() {
        watchers += 1
        refresh()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopWatching() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    var inputMonitoringGranted: Bool { CGPreflightListenEventAccess() }

    func refresh() {
        let granted = AXIsProcessTrusted()
        if granted != accessibilityGranted {
            accessibilityGranted = granted
            if granted { AccessibilityAnnouncer.announce(String(localized: "Accessibility permission granted")) }
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func requestAccessibility() {
        pasteService.requestAccessibility()
        PasteService.openAccessibilitySettings()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = String(localized: "macOS did not allow this. Move Jhotpot to the Applications folder and try again.")
        }
        refresh()
    }
}

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettings
    private let permissions: PermissionsModel

    private var isWatching = false

    init(settings: AppSettings, shortcuts: ShortcutStore, permissions: PermissionsModel) {
        self.settings = settings
        self.permissions = permissions
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: true
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        super.init(window: window)
        window.delegate = self
        let view = OnboardingView(
            permissions: permissions,
            shortcut: shortcuts.shortcut(for: .openClipboard),
            done: { [weak self] in self?.close() }
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        window.title = String(localized: "Welcome to Jhotpot")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show() {
        guard let window else { return }
        window.appearance = settings.appearance.nsAppearance
        if !isWatching {
            permissions.startWatching()
            isWatching = true
        }
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if isWatching {
            permissions.stopWatching()
            isWatching = false
        }
        settings.hasCompletedOnboarding = true
    }
}

private struct OnboardingView: View {
    @ObservedObject var permissions: PermissionsModel
    let shortcut: Shortcut?
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Jhotpot")
                        .font(.title.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Your clipboard history, private and on this Mac only.")
                        .foregroundStyle(.secondary)
                }
            }

            Step(number: 1, title: String(localized: "Open your history from anywhere")) {
                HStack(spacing: 6) {
                    Text("Press")
                    Text(shortcut?.displayString ?? "⌥V")
                        .font(.body.monospaced().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                        .accessibilityLabel(shortcut?.accessibilityName ?? "Option V")
                    Text("in any app, pick an item, and press Return.")
                }
                Text("⌘C, ⌘X and ⌘V keep working exactly as before. Jhotpot only remembers what you copy.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Step(number: 2, title: String(localized: "Allow pasting into other apps")) {
                Text("To paste the item straight into the field you were typing in, Jhotpot sends a ⌘V keystroke to that app. macOS requires the Accessibility permission for this. Jhotpot does not use it to read your screen or your typing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if permissions.accessibilityGranted {
                        Label(String(localized: "Accessibility allowed"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.body.weight(.medium))
                    } else {
                        Button(String(localized: "Allow Accessibility…")) {
                            permissions.requestAccessibility()
                        }
                        .controlSize(.large)
                        Label(String(localized: "Not allowed yet"), systemImage: "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                if !permissions.accessibilityGranted {
                    Text("In System Settings, turn on Jhotpot under Privacy & Security › Accessibility. Without it, Jhotpot copies the item and you press ⌘V yourself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Step(number: 3, title: String(localized: "Start automatically")) {
                Toggle(String(localized: "Open Jhotpot when I log in"), isOn: Binding(
                    get: { permissions.launchAtLogin },
                    set: { permissions.setLaunchAtLogin($0) }
                ))
                if let error = permissions.launchAtLoginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button(String(localized: "Done"), action: done)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(28)
        .padding(.top, 8)
        .frame(width: 520)
    }
}

private struct Step<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                content()
            }
        }
        .accessibilityElement(children: .contain)
    }
}
