import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ClipFlowCore
import os

/// Pastes into the app you were using by posting a synthetic Cmd+V (CGEvent).
///
/// Posting keyboard events to other apps requires the Accessibility permission. Without it ClipFlow
/// never fails silently: the item is still on the pasteboard and the user is told to press Cmd+V.
@MainActor
final class PasteService {
    enum Result {
        case pasted
        case needsPermission
        /// The app you were using has quit (or there was none); the item is on the clipboard only.
        case noTarget
    }

    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "paste")

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system "allow Accessibility" prompt (once per launch at most, macOS limits it anyway).
    @discardableResult
    func requestAccessibility() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Focus

    /// The focused UI element (e.g. the text field) of `app`, remembered before the panel opens.
    func focusedElement(of app: NSRunningApplication?) -> AXUIElement? {
        guard isTrusted, let app else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement) // swiftlint:disable:this force_cast
    }

    // MARK: Paste

    /// Brings `target` back to the front if needed, restores its focused field, then posts Cmd+V.
    func paste(into target: NSRunningApplication?, focusing element: AXUIElement?) async -> Result {
        guard isTrusted else {
            log.info("paste skipped: accessibility not granted")
            return .needsPermission
        }
        guard let target, !target.isTerminated else {
            log.info("paste skipped: no target app")
            return .noTarget
        }

        // Make sure the app you were typing in is frontmost again and has keyboard focus.
        if !target.isActive || NSApp.isActive {
            NSApp.deactivate()
            target.activate()
        }
        // Wait (up to 0.5 s) until macOS reports it active, then let its window regain key status.
        for _ in 0..<25 where !target.isActive {
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(60))

        if let element, !target.isTerminated {
            restoreFocus(element, in: target)
        }

        postCommandV()
        log.info("pasted")
        return .pasted
    }

    private func restoreFocus(_ element: AXUIElement, in app: NSRunningApplication) {
        guard let current = focusedElement(of: app) else {
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            return
        }
        if !CFEqual(current, element) {
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
    }

    /// Value stamped on every synthetic event ClipFlow posts, so its own event tap can ignore them.
    nonisolated static let syntheticEventMarker: Int64 = 0x434C_4657 // 'CLFW'

    func postCommandV() {
        let v = KeyboardLayout.keyCode(for: "v") ?? CGKeyCode(kVK_ANSI_V)
        postKey(v, flags: .maskCommand)
    }

    func postBackspaces(_ count: Int) {
        for _ in 0..<max(0, count) { postKey(CGKeyCode(kVK_Delete), flags: []) }
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Keep the user's physical modifiers (e.g. Control still held after Ctrl+1) out of the event.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventMarker)
            event.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Pasteboard snapshot (optional "restore previous clipboard after pasting")

    struct Snapshot {
        fileprivate let items: [[NSPasteboard.PasteboardType: Data]]
    }

    func snapshotPasteboard(_ pasteboard: NSPasteboard = .general) -> Snapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            var data: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let value = item.data(forType: type) { data[type] = value }
            }
            return data
        }
        return Snapshot(items: items)
    }

    /// Puts the earlier contents back, marked as ClipFlow's own write. Returns the new change count.
    func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard = .general) -> Int? {
        guard !snapshot.items.isEmpty else { return nil }
        let items = snapshot.items.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            item.setData(Data(), forType: NSPasteboard.PasteboardType(PasteboardTypes.ownMarker))
            return item
        }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items) ? pasteboard.changeCount : nil
    }
}

/// Finds which physical key produces a character in the current keyboard layout, so Cmd+V works
/// on Dvorak, AZERTY and other layouts too.
enum KeyboardLayout {
    static func keyCode(for character: Character) -> CGKeyCode? {
        let target = String(character).lowercased()
        for code in 0..<128 {
            if let typed = Shortcut.character(for: UInt32(code)), typed.lowercased() == target {
                return CGKeyCode(code)
            }
        }
        return nil
    }
}
