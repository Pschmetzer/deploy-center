// Deploy Center for iPhone — the page "Who am I where": per key the login, and each team, workspace or organization
// with the role there (WhoAmI.swift). Only GET requests, made when the page opens; nothing is kept.

import SwiftUI

extension PhoneStore {
    /// Asks each host that has a key. A part that cannot be read is named, never guessed.
    func whoAmIWhere() async -> (rows: [WhoAmI.Row], problems: [String]) {
        if demo {
            let rows = DemoData.accounts().map { WhoAmI.Row(account: $0, inUse: false) }
            return (rows, [])
        }
        if offline { return ([], [L("This iPhone is offline.", "Dieses iPhone ist offline.")]) }
        var rows: [WhoAmI.Row] = [], problems: [String] = []
        if let v = token(.vercel) {
            do {
                let c = try await vercel()
                let user = try await c.http.get("/v2/user") as? JSON
                let teams = try await Vercel.teamDetails(token: v)
                rows += WhoAmI.vercel(login: user?.str("user.username") ?? user?.str("user.name"), teams: teams, chosen: c.team)
            } catch { problems.append(describe(error, .vercel)) }
        }
        if let k = token(.render) {
            do {
                let r = Render(key: k)
                let owners = try await r.owners()
                rows += WhoAmI.render(login: await r.userName(), owners: owners)
            } catch { problems.append(describe(error, .render)) }
        }
        if let t = token(.github) {
            let gh = GitHub(token: t)
            if case .ok(let any) = await gh.login(), let login = (any as? JSON)?["login"] as? String {
                var memberships: [[String: Any]] = []
                if case .ok(let list) = await gh.orgMemberships(), let l = list as? [[String: Any]] { memberships = l }
                else { problems.append(L("GitHub organizations could not be read (the token needs read:org).",
                                         "Die GitHub-Organisationen ließen sich nicht lesen (das Token braucht read:org).")) }
                rows += WhoAmI.github(login: login, memberships: memberships)
            } else {
                problems.append(L("GitHub did not say who you are.", "GitHub hat nicht gesagt, wer du bist."))
            }
        }
        return (rows, problems)
    }
}

struct AccountsView: View {
    @ObservedObject var store: PhoneStore
    @State private var rows: [WhoAmI.Row] = []
    @State private var problems: [String] = []
    @State private var loading = true

    var body: some View {
        let masked = NameMask.on
        List {
            ForEach(problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
            }
            ForEach(["vercel", "render", "github"], id: \.self) { provider in
                let mine = rows.filter { $0.account.provider == provider }
                if let first = mine.first {
                    Section(first.account.label) {
                        LabeledContent(L("Login", "Login"), value: first.account.login ?? L("not known", "unbekannt"))
                        ForEach(mine) { r in row(r, masked: masked) }
                    }
                }
            }
            if !rows.isEmpty {
                Section {
                    ShareLink(item: WhoAmI.text(rows, masked: masked)) { Label(L("Share as text", "Als Text teilen"), systemImage: "square.and.arrow.up") }
                        .managedShare()
                } footer: {
                    Text(L("For your admin. It holds no key and no e-mail address.", "Für die IT. Er enthält keinen Schlüssel und keine E-Mail-Adresse."))
                }
            }
        }
        .overlay {
            if loading { ProgressView() }
            else if rows.isEmpty && problems.isEmpty {
                ContentUnavailableView(L("No keys", "Keine Schlüssel"), systemImage: "key",
                                       description: Text(L("Add one in Settings.", "Trag in den Einstellungen einen ein.")))
            }
        }
        .navigationTitle(L("Who am I where", "Wer bin ich wo"))
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        (rows, problems) = await store.whoAmIWhere()
        loading = false
    }

    private func row(_ r: WhoAmI.Row, masked: Bool) -> some View {
        let team = r.account.team.map { masked ? L("team set", "Team gesetzt") : $0 } ?? L("personal account", "eigenes Konto")
        return LabeledContent {
            Text(r.account.role ?? L("role not named", "Rolle nicht genannt"))
        } label: {
            Text(team)
            if r.inUse { Text(L("read by this app", "diese App liest es")).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}
