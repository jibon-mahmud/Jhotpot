import Testing
@testable import ClipFlowCore

@Suite("Capture settings defaults")
struct CaptureSettingsTests {
    @Test func passwordManagersAreIgnoredByDefault() {
        let ids = CaptureSettings().ignoredBundleIdentifiers
        #expect(ids.contains("com.apple.keychainaccess"))
        #expect(ids.contains("com.1password.1password"))
        #expect(ids.contains("com.bitwarden.desktop"))
    }

    @Test func defaultLimits() {
        let s = CaptureSettings()
        #expect(s.maxTextBytes == 1_048_576)
        #expect(s.maxBinaryBytes == 20_971_520)
        #expect(RetentionPolicy().maxItems == 200)
    }
}
