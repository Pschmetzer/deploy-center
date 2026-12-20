// Deploy Center — Logins hub (`deploys logins`, lib/x-logins.sh): where you are signed in, per platform and app. A card in
// Settings → Platforms. "Sign in" opens the login page in the browser (you type the password there, never a session);
// "Signed in" records that you did it; "Check" asks GitHub, Vercel and Render whether their key is accepted.
// Names, URLs and dates only: no secret is read or shown.

import SwiftUI

struct LoginEntry: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let kind: String
    let role: String?
    let state: String   // signed-in | expired | missing

    /// What `deploys logins list --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [LoginEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([LoginEntry].self, from: data)
    }

    /// The state in words. Pure.
    var stateText: String {
        switch state {
        case "signed-in": return L("signed in", "angemeldet")
        case "expired": return L("expired", "abgelaufen")
        default: return L("missing", "fehlt")
        }
    }
}

struct LoginsCard: View {
    @State private var entries: [LoginEntry] = []
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        Section(L("Logins", "Anmeldungen")) {
            HStack {
                Text(L("Sign in once to each platform and app, so a Claude session can test them. You type the password; nothing is stored here.",
                       "Einmal bei jeder Plattform und App anmelden, damit eine Claude-Session sie testen kann. Das Passwort tippst du; hier wird nichts gespeichert."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await load(["logins", "check", "--json"]) } }.disabled(busy)
            }
            if failed {
                Text(L("Could not read the logins. In the terminal: deploys logins list", "Die Anmeldungen ließen sich nicht lesen. Im Terminal: deploys logins list"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(entries) { e in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(e.label)).font(.callout)
                        if let r = e.role { Text(r).font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text(e.stateText).font(.caption).foregroundStyle(e.state == "signed-in" ? Color.secondary : Color.warningText)
                    Button(L("Sign in", "Anmelden")) { Task { _ = try? await Tool.run(["logins", "open", e.id], timeout: 30) } }.font(.caption)
                    if e.kind == "app" {
                        Button(L("Signed in", "Angemeldet")) { Task { await load(["logins", "mark", e.id, "--json"]) } }.font(.caption)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .task { await load(["logins", "list", "--json"]) }
    }

    private func load(_ args: [String]) async {
        busy = true; failed = false
        if let r = LoginEntry.parse(try? await Tool.run(args, timeout: 60)) { entries = r } else { failed = true }
        busy = false
    }
}
