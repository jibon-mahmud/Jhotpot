import AppKit
import Carbon.HIToolbox
import os

/// Registers system-wide hotkeys with Carbon's `RegisterEventHotKey`.
///
/// This API needs no permission (no Accessibility, no Input Monitoring) because the system only tells
/// the app when its exact registered combination is pressed; it never sees other keystrokes.
/// It is the same mechanism the KeyboardShortcuts package uses internally.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    enum RegistrationError: Error, Equatable {
        /// Another app already registered this exact combination.
        case alreadyTaken
        case failed(OSStatus)
    }

    private static let signature: OSType = 0x434C_4657 // 'CLFW'
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: @MainActor () -> Void] = [:]
    private var eventHandler: EventHandlerRef?
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "hotkeys")

    private init() {}

    func register(id: UInt32, shortcut: Shortcut, handler: @escaping @MainActor () -> Void) throws(RegistrationError) {
        installEventHandlerIfNeeded()
        unregister(id: id)

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            log.error("hotkey registration failed id=\(id, privacy: .public) status=\(status, privacy: .public)")
            throw status == OSStatus(eventHotKeyExistsErr) ? .alreadyTaken : .failed(status)
        }
        refs[id] = ref
        handlers[id] = handler
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
        handlers[id] = nil
    }

    /// While paused (e.g. the shortcut recorder is listening), hotkey presses are ignored.
    var isPaused = false

    fileprivate func fire(id: UInt32) {
        guard !isPaused else { return }
        handlers[id]?()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, hotKeyID.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            // Carbon delivers hotkey events on the main thread.
            MainActor.assumeIsolated { HotKeyCenter.shared.fire(id: id) }
            return noErr
        }, 1, &eventType, nil, &eventHandler)
        if status != noErr {
            log.error("InstallEventHandler failed status=\(status, privacy: .public)")
        }
    }
}
