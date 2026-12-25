// Deploy Center for iPhone — "Who am I where": per host the login, the team or workspaces and the role, as the host names
// them for the key in use, on one page an admin can be shown. Only reads; no key is shown or shared.

import SwiftUI

struct WhoAmIView: View {
    @ObservedObject var store: PhoneStore
    @State private var rows: [AccountIdentity.Row] = []
    @State private var loading = false

    var body: some View {
        List {
            Section {
                LabeledContent(L("Role on this iPhone", "Rolle auf diesem iPhone"), value: Roles.current().role.name)
            }
            ForEach(rows, id: \.host) { r in
                Section(r.host) {
                    Text(r.text).textSelection(.enabled).privacySensitive()
                        .foregroundStyle(r.ok ? Color.primary : Color.errorText)
                }
            }
            if loading {
                ProgressView(L("Asking the hosts …", "Anbieter werden gefragt …"))
            } else if rows.isEmpty {
                Text(store.demo ? L("The demo has no accounts.", "Die Demo hat keine Konten.")
                                : L("No key on this iPhone.", "Kein Schlüssel auf diesem iPhone."))
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L("Who am I where", "Wer bin ich wo"))
        .toolbar {
            ShareLink(item: AccountIdentity.report(rows, role: Roles.current().role.name)) {
                Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up")
            }
            .managedShare()
            .disabled(loading || rows.isEmpty)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard !loading, !store.demo else { return }
        loading = true
        defer { loading = false }
        var out: [AccountIdentity.Row] = []
        func ask(_ host: String, _ work: () async throws -> String) async {
            do { out.append(.init(host: host, ok: true, text: SettingsLogic.lines(try await work()))) }
            catch { out.append(.init(host: host, ok: false, text: SettingsLogic.testError(error))) }
        }
        if let v = store.token(.vercel) {
            await ask("Vercel") {
                let (team, teams) = try await store.vercelTeam(v)
                // A team the organization does not list is not asked about (docs/MDM.md).
                guard ManagedConfig.current.vercelTeamReadable(team) else {
                    return L("Your organization allows only listed teams.", "Deine Organisation erlaubt nur gelistete Teams.")
                }
                let who = try await Vercel(token: v, team: team).whoami()
                guard team == nil else { return who }
                return who + " · " + (teams > 1 ? L("Personal account; \(teams) teams: enter a team id in Settings", "Persönliches Konto; \(teams) Teams: Team-ID in den Einstellungen eintragen")
                                                : L("Personal account", "Persönliches Konto"))
            }
        }
        if let r = store.token(.render) { await ask("Render") { try await Render(key: r).whoami() } }
        if let g = store.token(.github) {
            await ask("GitHub") {
                let client = GitHub(token: g)
                var text = try await client.whoami()
                if let orgs = try? await client.orgs(), !orgs.isEmpty {
                    text += " · " + L("Organisations: ", "Organisationen: ") + orgs.joined(separator: ", ")
                }
                return text
            }
        }
        rows = out
    }
}
