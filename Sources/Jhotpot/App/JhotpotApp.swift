import AppKit

/// App entry point. Jhotpot is an AppKit-managed menu bar app (LSUIElement) that hosts
/// SwiftUI views for its panel, settings and onboarding.
@main
@MainActor
enum JhotpotApp {
    static func main() {
        let app = NSApplication.shared
        #if DEBUG || JHOTPOT_BENCHMARK
        if DebugSnapshot.runIfRequested() || DebugBenchmark.runIfRequested() { return }
        #if DEBUG
        if DebugClickTest.runIfRequested() || DebugScreenshotTest.runIfRequested() { return }
        #endif
        #endif
        // Moves settings, history and the Keychain key from the app's earlier name (one time).
        LegacyMigration.run()
        let delegate = AppDelegate()
        app.delegate = delegate
        // No Dock icon even when launched via `swift run` (no Info.plist there).
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
