// Deploy Center — Credit card (`deploys balances`, lib/x-balances.sh): the prepaid credit of every service account, the projects
// that spend it, and whether one ran dry. First card in Settings → Costs. "Top up" opens the billing page in the browser (you sign
// in there); the amount is typed in here, because most services do not tell it to a normal key. No secret is read or shown.

import SwiftUI

struct BalanceEntry: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let account: String?
    let amount: Double?
    let currency: String
    let expires: String?
    let seen: Double?
    let projects: [String]
    let hits: [String]      // projects the service refused for lack of credit
    let state: String       // empty | expired | low | expiring | unknown | old | ok
    let checked: Double?    // last complete look at the logs

    /// What `deploys balances list --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [BalanceEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([BalanceEntry].self, from: data)
    }

    /// The state in words. Pure.
    var stateText: String {
        switch state {
        case "empty": return L("empty", "leer")
        case "expired": return L("expired", "verfallen")
        case "low": return L("low", "fast leer")
        case "expiring": return L("expires soon", "verfällt bald")
        case "ok": return L("enough", "reicht")
        case "old": return L("amount is old", "Betrag ist alt")
        default: return L("amount unknown", "Betrag unbekannt")
        }
    }

    /// The usable credit per currency, e.g. ["USD": 177.5]; empty and expired accounts do not count. Pure.
    static func totals(_ entries: [BalanceEntry]) -> [String: Double] {
        entries.filter { $0.state != "empty" && $0.state != "expired" }
            .reduce(into: [:]) { sum, e in if let a = e.amount { sum[e.currency, default: 0] += a } }
    }
}

struct BalancesCard: View {
    @State private var entries: [BalanceEntry] = []
    @State private var drafts: [String: String] = [:]
    @State private var watching = false
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        Section(L("Credit", "Guthaben")) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Available: \(total)", "Verfügbar: \(total)")).font(.headline)
                    if let c = entries.first?.checked {
                        Text(L("Logs checked \(day(c, time: true))", "Logs geprüft: \(day(c, time: true))")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check now", "Jetzt prüfen")) { Task { await load(["balances", "scan", "--json"], timeout: 300) } }.disabled(busy)
            }
            Toggle(L("Check every hour and warn me when credit runs out", "Jede Stunde prüfen und warnen, wenn Guthaben ausgeht"),
                   isOn: Binding(get: { watching }, set: { on in Task { await schedule(on ? "on" : "off") } })).disabled(busy)
            if failed {
                Text(L("That did not work. In the terminal: deploys balances", "Das hat nicht geklappt. Im Terminal: deploys balances"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(entries) { e in row(e) }
            Text(L("Services do not report the amount, so you enter it after looking at the billing page. A refusal for lack of credit is found in the logs of your Vercel projects.",
                   "Die Dienste melden den Betrag nicht selbst: Du trägst ihn nach einem Blick auf die Abrechnungsseite ein. Ob ein Dienst wegen leerem Guthaben ablehnt, steht in den Logs deiner Vercel-Projekte."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { await load(["balances", "list", "--json"]); await schedule("status") }
    }

    private var total: String {
        let t = BalanceEntry.totals(entries)
        return t.isEmpty ? L("unknown", "unbekannt") : t.keys.sorted().map { uiMoney(t[$0] ?? 0, code: $0, digits: 2) }.joined(separator: " + ")
    }

    private func row(_ e: BalanceEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(e.label + (e.account.map { " · " + Demo.mask($0) } ?? "")).font(.callout)
                Text(e.projects.isEmpty ? L("no project assigned", "kein Projekt zugeordnet") : e.projects.map(Demo.mask).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
                if !e.hits.isEmpty {
                    Text(L("Refused in: ", "Abgelehnt bei: ") + e.hits.map(Demo.mask).joined(separator: ", ")).font(.caption).foregroundStyle(Color.warningText)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                if let a = e.amount { Text(uiMoney(a, code: e.currency, digits: 2)).font(.callout).monospacedDigit() }
                Text(e.stateText).font(.caption).foregroundStyle(e.state == "ok" ? Color.secondary : Color.warningText)
                if let s = e.seen { Text(L("as of \(day(s))", "Stand \(day(s))")).font(.caption2).foregroundStyle(.secondary) }
                if let x = e.expires { Text(L("until \(x)", "bis \(x)")).font(.caption2).foregroundStyle(.secondary) }
            }
            TextField(L("New amount", "Neuer Betrag"), text: Binding(get: { drafts[e.id] ?? "" }, set: { drafts[e.id] = $0 }), prompt: Text(L("Amount", "Betrag")))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 80).onSubmit { save(e) }
                .accessibilityLabel(L("New amount for \(e.label)", "Neuer Betrag für \(e.label)"))
            Button(L("Save", "Sichern")) { save(e) }.font(.caption).disabled(busy || (drafts[e.id] ?? "").isEmpty)
            Button(L("Sign in / top up", "Anmelden / aufladen")) { Task { failed = (try? await Tool.run(["balances", "open", e.id], timeout: 30)) == nil } }.font(.caption)
        }
    }

    private func day(_ t: Double, time: Bool = false) -> String {
        Date(timeIntervalSince1970: t).formatted(Date.FormatStyle(date: .abbreviated, time: time ? .shortened : .omitted).locale(uiLocale))
    }

    private func save(_ e: BalanceEntry) {
        // "177,53" is how a German keyboard types it; anything the tool does not take as a number shows the error line.
        let v = (drafts[e.id] ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !v.isEmpty else { return }
        Task { await load(["balances", "set", e.id, "--amount", v, "--json"]); if !failed { drafts[e.id] = nil } }
    }

    private func load(_ args: [String], timeout: TimeInterval = 60) async {
        busy = true; failed = false
        if let r = BalanceEntry.parse(try? await Tool.run(args, timeout: timeout)) { entries = r } else { failed = true }
        busy = false
    }

    private func schedule(_ what: String) async {
        if what != "status", (try? await Tool.run(["balances", "schedule", what], timeout: 30)) == nil { failed = true }
        if let d = try? await Tool.run(["balances", "schedule", "status"], timeout: 30) { watching = String(decoding: d, as: UTF8.self).contains(": scheduled") }
    }
}
