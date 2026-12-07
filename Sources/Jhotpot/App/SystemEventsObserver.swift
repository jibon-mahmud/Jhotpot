import AppKit
import os

/// Reacts to sleep, wake, screen lock and user switching:
/// - locks, sleep and user switches close the panel and clear the text-expansion buffer,
/// - waking re-creates the expansion event tap (macOS can invalidate it across sleep),
/// - unlocking retries opening the encrypted history if the Keychain was unavailable at launch.
@MainActor
final class SystemEventsObserver {
    /// Kept for the app's lifetime (the observer is created once at launch and never torn down).
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private let log = Logger(subsystem: AppInfo.bundleIdentifier, category: "system")

    init(onLockOrSleep: @escaping @MainActor () -> Void,
         onWake: @escaping @MainActor () -> Void,
         onUnlock: @escaping @MainActor () -> Void) {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler() }
            }
            tokens.append((center, token))
        }

        observe(workspace, NSWorkspace.willSleepNotification, onLockOrSleep)
        observe(workspace, NSWorkspace.screensDidSleepNotification, onLockOrSleep)
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, onLockOrSleep)
        observe(distributed, Notification.Name("com.apple.screenIsLocked"), onLockOrSleep)
        observe(workspace, NSWorkspace.didWakeNotification, onWake)
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked"), onUnlock)
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, onUnlock)
    }
}
