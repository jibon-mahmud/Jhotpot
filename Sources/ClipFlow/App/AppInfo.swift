import Foundation

enum AppInfo {
    /// Stable identifier, also used when running unbundled via `swift run`.
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "dev.clipflow.ClipFlow"

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        default: return String(localized: "Development build")
        }
    }
}
