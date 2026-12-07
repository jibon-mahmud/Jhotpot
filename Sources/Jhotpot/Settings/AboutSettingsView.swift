import AppKit
import SwiftUI

struct AboutSettingsView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text("Jhotpot")
                .font(.title2.weight(.semibold))
            Text("Version \(AppInfo.version)")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            VStack(spacing: 6) {
                Text("Made by \(Text("Jibon Mahmud").fontWeight(.semibold))")
                HStack(spacing: 18) {
                    Link(destination: URL(string: "https://jibonmahmud.com")!) {
                        Label("jibonmahmud.com", systemImage: "globe")
                    }
                    .help("https://jibonmahmud.com")
                    Link(destination: URL(string: "https://wa.me/8801760410113")!) {
                        Label(String(localized: "Contact on WhatsApp"), systemImage: "message")
                    }
                    .help("https://wa.me/8801760410113")
                }
                .font(.callout)
                Text(verbatim: "© 2026 Jibon Mahmud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            Divider().frame(width: 280)
            Label {
                Text("All data stays on this Mac. No network access.")
            } icon: {
                Image(systemName: "lock.shield")
            }
            .font(.callout)
            Text("History is encrypted with AES-256-GCM. The key is kept in your Keychain. Jhotpot contains no analytics, telemetry or network code.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}
