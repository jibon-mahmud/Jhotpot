import AppKit

/// App entry point. ClipFlow is an AppKit-managed menu bar app (LSUIElement) that hosts
/// SwiftUI views for its panel, settings and onboarding.
@main
@MainActor
enum ClipFlowApp {
    static func main() {
        let app = NSApplication.shared
        #if DEBUG || CLIPFLOW_BENCHMARK
        if DebugSnapshot.runIfRequested() || DebugBenchmark.runIfRequested() { return }
        #if DEBUG
        if DebugClickTest.runIfRequested() || DebugScreenshotTest.runIfRequested() { return }
        #endif
        #endif
        let delegate = AppDelegate()
        app.delegate = delegate
        // No Dock icon even when launched via `swift run` (no Info.plist there).
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
