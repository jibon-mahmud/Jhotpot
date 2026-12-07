import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Recording state for one shortcut row (a @StateObject, since @State needs Xcode's macro plugin).
@MainActor
final class ShortcutRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false
    @Published var message: String?
    private var monitor: Any?

    func start(action: ShortcutAction, store: ShortcutStore, settings: AppSettings) {
        guard !isRecording else { return }
        message = nil
        isRecording = true
        store.isRecording = true
        AccessibilityAnnouncer.announce(String(localized: "Recording. Press the new shortcut, Escape to cancel, or Delete to clear."))
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                stop(store: store)
                return event
            }
            let flags = event.modifierFlags.intersection(Shortcut.relevantModifiers)
            switch Int(event.keyCode) {
            case kVK_Escape where flags.isEmpty:
                stop(store: store)
            case kVK_Delete where flags.isEmpty, kVK_ForwardDelete where flags.isEmpty:
                store.set(nil, for: action)
                AccessibilityAnnouncer.announce(String(localized: "Shortcut cleared"))
                stop(store: store)
            default:
                guard let shortcut = Shortcut(event: event) else { return nil }
                if let problem = store.problem(with: shortcut, for: action, quickPaste: settings.quickPasteModifier) {
                    message = problem
                    NSSound.beep()
                    AccessibilityAnnouncer.announce(problem)
                    return nil // keep recording
                }
                store.set(shortcut, for: action)
                AccessibilityAnnouncer.announce(String(localized: "Shortcut set to \(shortcut.accessibilityName)"))
                stop(store: store)
            }
            return nil
        }
    }

    func stop(store: ShortcutStore) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        store.isRecording = false
    }
}

/// One row: title, recorder button, clear and reset buttons, and any conflict message.
struct ShortcutRow: View {
    let action: ShortcutAction
    @ObservedObject var store: ShortcutStore
    @ObservedObject var settings: AppSettings
    @StateObject private var recorder = ShortcutRecorderModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(action.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    if recorder.isRecording {
                        recorder.stop(store: store)
                    } else {
                        recorder.start(action: action, store: store, settings: settings)
                    }
                } label: {
                    Text(buttonTitle)
                        .font(store.shortcut(for: action) != nil && !recorder.isRecording ? .body.monospaced() : .body)
                        .frame(minWidth: 120)
                }
                .help(String(localized: "Click, then press the new shortcut. Esc cancels, Delete clears."))
                .accessibilityLabel(String(localized: "\(action.title) shortcut"))
                .accessibilityValue(store.shortcut(for: action)?.accessibilityName ?? String(localized: "Not set"))
                .accessibilityHint(String(localized: "Press to record a new shortcut."))

                Button {
                    store.set(nil, for: action)
                } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .disabled(store.shortcut(for: action) == nil)
                    .help(String(localized: "Clear"))
                    .accessibilityLabel(String(localized: "Clear \(action.title) shortcut"))

                Button {
                    store.resetToDefault(action)
                    recorder.message = nil
                } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless)
                    .disabled(store.isDefault(action))
                    .help(String(localized: "Reset to default (\(action.defaultShortcut?.displayString ?? String(localized: "none")))"))
                    .accessibilityLabel(String(localized: "Reset \(action.title) shortcut to default"))
            }
            if let message = recorder.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if store.unavailable.contains(action) {
                Label(String(localized: "Another app already uses this shortcut. Choose a different one."), systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear { if recorder.isRecording { recorder.stop(store: store) } }
    }

    private var buttonTitle: String {
        if recorder.isRecording { return String(localized: "Type shortcut…") }
        return store.shortcut(for: action)?.displayString ?? String(localized: "Record Shortcut")
    }
}
