import AppKit

/// Speaks short status messages through VoiceOver (item pasted, pinned, history cleared, …).
@MainActor
enum AccessibilityAnnouncer {
    static func announce(_ message: String, priority: NSAccessibilityPriorityLevel = .high) {
        let element: Any = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp as Any
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: priority.rawValue,
            ]
        )
    }
}
