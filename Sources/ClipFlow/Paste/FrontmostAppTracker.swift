import AppKit
import ClipFlowCore
import os

/// Tracks which app is frontmost (excluding ClipFlow itself).
/// - `latestSource` is read by the pasteboard monitor off the main thread to attribute copies.
/// - `lastExternalApp` is the app to paste back into when the panel closes.
@MainActor
final class FrontmostAppTracker {
    nonisolated let latestSource = OSAllocatedUnfairLock<SourceApp?>(initialState: nil)
    private(set) var lastExternalApp: NSRunningApplication?
    private var observer: NSObjectProtocol?

    init() {
        if let app = NSWorkspace.shared.frontmostApplication { record(app) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app { self?.record(app) }
            }
        }
    }

    private func record(_ app: NSRunningApplication) {
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastExternalApp = app
        let source = SourceApp(bundleIdentifier: app.bundleIdentifier, name: app.localizedName)
        latestSource.withLock { $0 = source }
    }
}
