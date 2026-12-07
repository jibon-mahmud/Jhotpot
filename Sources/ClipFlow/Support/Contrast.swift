import AppKit
import SwiftUI

extension NSColor {
    /// Secondary text that stays at or above WCAG AA (4.5:1) on the panel's background.
    ///
    /// The system `secondaryLabelColor` is about 50% opacity, which measures roughly 3.9:1 on the light
    /// popover material, below AA for small text. 62% opacity gives about 6:1 in light mode (#5C5C5C on
    /// #F2F2F2) and about 6.7:1 in dark mode (#ACACAC on #262626). With Increase Contrast it rises to 80%.
    static let clipFlowSecondaryText = NSColor(name: "ClipFlowSecondaryText") { appearance in
        let match = appearance.bestMatch(from: [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ])
        let dark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
        let highContrast = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
        return NSColor(white: dark ? 1 : 0, alpha: highContrast ? 0.8 : 0.62)
    }
}

extension Color {
    /// See `NSColor.clipFlowSecondaryText`.
    static let secondaryText = Color(nsColor: .clipFlowSecondaryText)
}

/// Current accessibility display settings, read when a surface is shown.
@MainActor
enum DisplayAccessibility {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var voiceOverRunning: Bool { NSWorkspace.shared.isVoiceOverEnabled }

    /// Configures a blur background, or a solid one when Reduce Transparency is on.
    static func apply(to view: NSVisualEffectView, material: NSVisualEffectView.Material) {
        if reduceTransparency {
            view.material = .windowBackground
            view.blendingMode = .withinWindow
            view.state = .active
        } else {
            view.material = material
            view.blendingMode = .behindWindow
            view.state = .active
        }
    }
}
