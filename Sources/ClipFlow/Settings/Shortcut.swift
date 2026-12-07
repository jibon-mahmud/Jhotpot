import AppKit
import Carbon.HIToolbox

/// A key combination (virtual key code + modifiers), stored in UserDefaults as JSON.
struct Shortcut: Codable, Hashable, Sendable {
    var keyCode: UInt32
    /// Raw `NSEvent.ModifierFlags`, limited to command/option/control/shift.
    var modifiers: UInt

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: event.modifierFlags)
    }

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        let flags = modifierFlags
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// e.g. "⌥V"
    var displayString: String {
        var s = ""
        let flags = modifierFlags
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + Self.keyName(for: keyCode)
    }

    /// Spoken form for VoiceOver, e.g. "Option V".
    var accessibilityName: String {
        var parts: [String] = []
        let flags = modifierFlags
        if flags.contains(.control) { parts.append(String(localized: "Control")) }
        if flags.contains(.option) { parts.append(String(localized: "Option")) }
        if flags.contains(.shift) { parts.append(String(localized: "Shift")) }
        if flags.contains(.command) { parts.append(String(localized: "Command")) }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    /// A global shortcut needs at least one of command/option/control so it doesn't swallow normal typing.
    var isValidGlobalShortcut: Bool {
        !modifierFlags.intersection([.command, .option, .control]).isEmpty
    }

    /// Shortcuts macOS or every app already uses; ClipFlow refuses these to avoid breaking them.
    var isReservedBySystem: Bool {
        let cmdOnly = modifierFlags == [.command]
        let reservedCmdKeys: Set<Int> = [kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V, kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_A,
                                          kVK_ANSI_Z, kVK_Tab, kVK_Space, kVK_ANSI_H, kVK_ANSI_M]
        return cmdOnly && reservedCmdKeys.contains(Int(keyCode))
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return String(localized: "Space")
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: break
        }
        if let character = character(for: keyCode) {
            return character.uppercased()
        }
        return "#\(keyCode)"
    }
}

extension Shortcut {
    /// The character a key produces in the current keyboard layout (no modifiers), if any.
    static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPtr).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let string = String(utf16CodeUnits: chars, count: length)
        return string.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).isEmpty ? nil : string
    }
}

/// Every configurable shortcut. Global ones work system-wide (Carbon hotkeys); panel ones only
/// while the clipboard panel is open. Cmd+C, Cmd+X and Cmd+V are deliberately not here: they stay native.
enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case openClipboard
    case togglePause
    case clearHistory
    case pastePlainText
    case togglePin
    case deleteItem

    var id: String { rawValue }

    static var globalActions: [ShortcutAction] { allCases.filter(\.isGlobal) }
    static var panelActions: [ShortcutAction] { allCases.filter { !$0.isGlobal } }

    var isGlobal: Bool {
        switch self {
        case .openClipboard, .togglePause, .clearHistory: true
        case .pastePlainText, .togglePin, .deleteItem: false
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        // Option+V: two keys, V for paste, and no macOS or common-app shortcut uses it. It replaces typing
        // the "√" character (US layout). Changeable in Settings › Shortcuts; ↺ resets to this.
        case .openClipboard: Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: [.option])
        case .togglePause, .clearHistory: nil
        case .pastePlainText: Shortcut(keyCode: UInt32(kVK_Return), modifiers: [.shift])
        case .togglePin: Shortcut(keyCode: UInt32(kVK_ANSI_P), modifiers: [.command])
        case .deleteItem: Shortcut(keyCode: UInt32(kVK_Delete), modifiers: [.command])
        }
    }

    var title: String {
        switch self {
        case .openClipboard: String(localized: "Open clipboard")
        case .togglePause: String(localized: "Pause or resume capturing")
        case .clearHistory: String(localized: "Clear history")
        case .pastePlainText: String(localized: "Paste as plain text")
        case .togglePin: String(localized: "Pin or unpin item")
        case .deleteItem: String(localized: "Delete item")
        }
    }

    /// Carbon hotkey ID (global actions only).
    var hotKeyID: UInt32 {
        switch self {
        case .openClipboard: 1
        case .togglePause: 2
        case .clearHistory: 3
        default: 0
        }
    }
}

/// Persists the configured shortcuts (`nil` = not set) and validates new ones.
@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore(defaults: .standard)

    private let defaults: UserDefaults
    @Published private(set) var shortcuts: [ShortcutAction: Shortcut] = [:]
    /// True while a recorder is listening; global hotkeys are unregistered meanwhile so the
    /// combination being typed reaches the recorder.
    @Published var isRecording = false
    /// Global shortcuts macOS refused because another app already uses them.
    @Published var unavailable: Set<ShortcutAction> = []

    init(defaults: UserDefaults) {
        self.defaults = defaults
        reload()
    }

    func reload() {
        for action in ShortcutAction.allCases {
            shortcuts[action] = load(action)
        }
    }

    func shortcut(for action: ShortcutAction) -> Shortcut? { shortcuts[action] }

    func set(_ shortcut: Shortcut?, for action: ShortcutAction) {
        shortcuts[action] = shortcut
        let key = Self.key(action)
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: key)
        } else {
            // An explicit "none" so a cleared default stays cleared.
            defaults.set(Data(), forKey: key)
        }
    }

    func resetToDefault(_ action: ShortcutAction) {
        defaults.removeObject(forKey: Self.key(action))
        shortcuts[action] = action.defaultShortcut
    }

    func isDefault(_ action: ShortcutAction) -> Bool {
        shortcuts[action] == action.defaultShortcut
    }

    /// Why `shortcut` can't be used for `action`, or nil if it can.
    func problem(with shortcut: Shortcut, for action: ShortcutAction, quickPaste: QuickPasteModifier) -> String? {
        let flags = shortcut.modifierFlags
        let key = Int(shortcut.keyCode)
        if shortcut.isReservedBySystem {
            return String(localized: "\(shortcut.displayString) is a standard macOS shortcut and stays native.")
        }
        if action.isGlobal {
            guard shortcut.isValidGlobalShortcut else {
                return String(localized: "Use at least one of ⌘, ⌥ or ⌃ so normal typing isn't affected.")
            }
        } else {
            // In the panel, plain keys type into the search field; Shift+Return is the one Shift-only exception.
            let isShiftReturn = key == kVK_Return && flags == [.shift]
            guard isShiftReturn || !flags.intersection([.command, .option, .control]).isEmpty else {
                return String(localized: "Use ⌘, ⌥ or ⌃ (or Shift+Return), so typing in the search field isn't affected.")
            }
            let builtIn: Set<Int> = [kVK_Escape, kVK_Tab, kVK_UpArrow, kVK_DownArrow, kVK_Space]
            if builtIn.contains(key) || (key == kVK_Return && flags == [.option]) || (key == kVK_Return && flags.isEmpty)
                || (key == kVK_ANSI_P && flags == [.option]) || (key == kVK_ANSI_M && flags == [.option]) {
                return String(localized: "\(shortcut.displayString) is already used by the panel.")
            }
            let digits: Set<Int> = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if digits.contains(key) && flags.contains(quickPaste.flag) {
                return String(localized: "\(quickPaste.symbol)1…9 are the quick paste shortcuts.")
            }
        }
        if let other = shortcuts.first(where: { $0.key != action && $0.value == shortcut })?.key {
            return String(localized: "Already used for “\(other.title)”.")
        }
        return nil
    }

    private func load(_ action: ShortcutAction) -> Shortcut? {
        guard let data = defaults.data(forKey: Self.key(action)) else { return action.defaultShortcut }
        if data.isEmpty { return nil }
        return try? JSONDecoder().decode(Shortcut.self, from: data)
    }

    static func key(_ action: ShortcutAction) -> String { "shortcut.\(action.rawValue)" }
}

extension Shortcut {
    func matches(_ event: NSEvent) -> Bool {
        UInt32(event.keyCode) == keyCode
            && event.modifierFlags.intersection(Self.relevantModifiers) == modifierFlags
    }
}
