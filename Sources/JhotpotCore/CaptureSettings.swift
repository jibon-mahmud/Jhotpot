import Foundation

/// An app whose copies are never stored.
public struct IgnoredApp: Codable, Hashable, Sendable, Identifiable {
    public var bundleIdentifier: String
    public var name: String
    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }

    /// Password managers and credential stores ignored by default.
    public static let defaults: [IgnoredApp] = [
        IgnoredApp(bundleIdentifier: "com.1password.1password", name: "1Password"),
        IgnoredApp(bundleIdentifier: "com.agilebits.onepassword7", name: "1Password 7"),
        IgnoredApp(bundleIdentifier: "com.bitwarden.desktop", name: "Bitwarden"),
        IgnoredApp(bundleIdentifier: "com.dashlane.dashlanephonefinal", name: "Dashlane"),
        IgnoredApp(bundleIdentifier: "com.dashlane.Dashlane", name: "Dashlane (legacy)"),
        IgnoredApp(bundleIdentifier: "com.lastpass.LastPass", name: "LastPass"),
        IgnoredApp(bundleIdentifier: "com.apple.keychainaccess", name: "Keychain Access"),
        IgnoredApp(bundleIdentifier: "com.apple.Passwords", name: "Passwords"),
    ]
}

/// The subset of user settings that decides what gets captured. A plain value so the
/// pasteboard monitor (off the main actor) can read a consistent snapshot.
public struct CaptureSettings: Sendable, Equatable {
    public var captureText = true
    public var captureRichText = true
    public var captureLinks = true
    public var captureImages = true
    public var captureFiles = true
    /// Detect links with NSDataDetector. When off, URLs are stored as plain text.
    public var linkDetection = true
    public var honorPrivacyTypes = true
    public var ignoredBundleIdentifiers: Set<String> = Set(IgnoredApp.defaults.map(\.bundleIdentifier))
    public var maxTextBytes = 1 * 1024 * 1024
    public var maxBinaryBytes = 20 * 1024 * 1024

    public init() {}
}

/// History limits. Pinned items are exempt from both.
public struct RetentionPolicy: Sendable, Equatable {
    public var maxItems: Int
    /// 0 means "keep forever" (only `maxItems` applies).
    public var retentionDays: Int

    public init(maxItems: Int = 200, retentionDays: Int = 0) {
        self.maxItems = maxItems
        self.retentionDays = retentionDays
    }
}
