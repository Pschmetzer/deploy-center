// Deploy Center — With more than one saved account for a host, the header names the one whose projects are shown.

import SwiftUI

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

    var body: some View {
        ForEach(Self.texts(platforms, listed: listed), id: \.self) { t in
            Text(t).font(.caption).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                .help(L("The account whose projects are shown (Settings → Platforms → Accounts)",
                        "Das Konto, dessen Projekte gezeigt werden (Einstellungen → Plattformen → Konten)"))
        }
    }
}
