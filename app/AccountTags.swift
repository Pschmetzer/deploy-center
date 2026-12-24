// Deploy Center — With more than one saved account for a host, the header names the one whose projects are shown.

import SwiftUI
import AppKit

struct AccountTags: View {
    let platforms: [Platform]
    /// The account each shown list was read with: after a switch whose reload failed, the list is still the old one's.
    let listed: [Platform: String]

    /// "Vercel: work" per shown host that has several accounts and one of them active.
    static func texts(_ platforms: [Platform], listed: [Platform: String], _ d: UserDefaults = .standard) -> [String] {
        platforms.compactMap { p in
            guard Accounts.names(p.cli, d).count > 1, let a = listed[p] else { return nil }
            return p.rawValue + ": " + Demo.mask(a)
        }
    }

    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ForEach(Self.texts(platforms, listed: listed), id: \.self) { t in
            // A click goes to Settings → Platforms → Accounts, where the account is switched.
            Button { SettingsNav.prepare(.platforms); NSApp.activate(ignoringOtherApps: true); openSettings() } label: {
                Text(t).font(.caption).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .help(L("The account whose projects are shown. Click to switch it (\(SettingsTab.platforms.path) → Accounts)",
                    "Das Konto, dessen Projekte gezeigt werden. Klicken zum Wechseln (\(SettingsTab.platforms.path) → Konten)"))
            .accessibilityHint(L("Opens the account settings", "Öffnet die Konto-Einstellungen"))
        }
    }
}
