// swift-tools-version: 6.0
import PackageDescription

// ClipFlow builds with only the Command Line Tools (no Xcode).
// It has no third-party dependencies: global hotkeys use Carbon's RegisterEventHotKey directly.
// (KeyboardShortcuts was evaluated but uses #Preview, whose macro plugin ships only with Xcode.)
let package = Package(
    name: "ClipFlow",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ClipFlow", targets: ["ClipFlow"]),
        .library(name: "ClipFlowCore", targets: ["ClipFlowCore"]),
    ],
    targets: [
        // Testable core: capture rules, models, hashing, encryption, storage, search, retention.
        // No UI code lives here, so `swift test` runs it without launching the app.
        .target(
            name: "ClipFlowCore",
            path: "Sources/ClipFlowCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The menu bar app (AppKit + SwiftUI views built in code).
        .executableTarget(
            name: "ClipFlow",
            dependencies: ["ClipFlowCore"],
            path: "Sources/ClipFlow",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ClipFlowCoreTests",
            dependencies: ["ClipFlowCore"],
            path: "Tests/ClipFlowCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
