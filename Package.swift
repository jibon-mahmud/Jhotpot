// swift-tools-version: 6.0
import PackageDescription

// Jhotpot builds with only the Command Line Tools (no Xcode).
// It has no third-party dependencies: global hotkeys use Carbon's RegisterEventHotKey directly.
// (KeyboardShortcuts was evaluated but uses #Preview, whose macro plugin ships only with Xcode.)
let package = Package(
    name: "Jhotpot",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Jhotpot", targets: ["Jhotpot"]),
        .library(name: "JhotpotCore", targets: ["JhotpotCore"]),
    ],
    targets: [
        // Testable core: capture rules, models, hashing, encryption, storage, search, retention.
        // No UI code lives here, so `swift test` runs it without launching the app.
        .target(
            name: "JhotpotCore",
            path: "Sources/JhotpotCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The menu bar app (AppKit + SwiftUI views built in code).
        .executableTarget(
            name: "Jhotpot",
            dependencies: ["JhotpotCore"],
            path: "Sources/Jhotpot",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "JhotpotCoreTests",
            dependencies: ["JhotpotCore"],
            path: "Tests/JhotpotCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
