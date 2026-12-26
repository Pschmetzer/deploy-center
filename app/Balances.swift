// Deploy Center — Credit card (`deploys balances`, lib/x-balances.sh): the prepaid credit of every service account, the projects
// that spend it, and whether one ran dry. First card in Settings → Costs. "Connect" reads the amount from the billing page you
// sign in to (BalanceConnect.swift); without it the amount is typed in. A new key for a project goes straight to Vercel.

import SwiftUI

struct BalanceEntry: Decodable, Equatable, Identifiable {
    let id: String
    let service: String
    let label: String
    let url: String?
    let account: String?
    let amount: Double?
    let currency: String
    let expires: String?
    let seen: Double?
    let projects: [String]
    let hits: [String]      // projects the service refused for lack of credit
    let state: String       // empty | key |  expired | low | expiring | unknown | old | ok
    let checked: Double?    // last complete look at the logs

    /// What `deploys balances list --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [BalanceEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([BalanceEntry].self, from: data)
    }

    /// A typed amount in the form `deploys balances set --amount` takes (a point, no grouping); nil when it is not beyond doubt.
    /// "1.234" is 1234 where the comma marks decimals and 1.234 where the point does. The other mark counts as the decimal
    /// mark only where it cannot group thousands ("177,53" in English, "177.53" in German). Pure.
    static func amount(_ text: String, locale: Locale = uiLocale) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let dec = locale.decimalSeparator == "," ? "," : "."
        let other = dec == "," ? "." : ","
        let group = "([\(other)'’ \u{00a0}\u{202f}])"
        let d = "([\(dec)][0-9]+)?"
        if t.range(of: "^([1-9][0-9]{0,2}\(group)[0-9]{3}(\\2[0-9]{3})*|[0-9]+)\(d)$", options: .regularExpression) != nil {
            return t.filter { $0.isNumber || String($0) == dec }.replacingOccurrences(of: dec, with: ".")
        }
        guard t.range(of: "^[0-9]+[.,]([0-9]{1,2}|[0-9]{4,})$", options: .regularExpression) != nil else { return nil }
        return t.replacingOccurrences(of: ",", with: ".")
    }

    var billing: URL? { url.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil } }

    /// The state in words. Pure.
    var stateText: String {
        switch state {
        case "empty": return L("empty", "leer")
        case "key": return L("check the key", "Key prüfen")
        case "expired": return L("expired", "verfallen")
        case "low": return L("low", "fast leer")
        case "expiring": return L("expires soon", "verfällt bald")
        case "ok": return L("enough", "reicht")
        case "old": return L("amount is old", "Betrag ist alt")
        default: return L("amount unknown", "Betrag unbekannt")
        }
    }

    /// The usable credit per currency, e.g. ["USD": 177.5]; empty and expired accounts do not count; "check the key" does, because its amount was read from the billing page after the last refusal. Pure.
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
    @State private var failed: String?
    @State private var keyFor: String?
    @State private var key = ""
    @State private var project = ""
    @State private var note: (text: String, bad: Bool)?
    @ObservedObject private var connect = BalanceConnect.shared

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
                Button(L("Check now", "Jetzt prüfen")) { Task { busy = true; await connect.refresh(); await load(["balances", "scan", "--json"], timeout: 300) } }.disabled(busy)
            }
            Toggle(L("Check every hour and warn me when credit runs out", "Jede Stunde prüfen und warnen, wenn Guthaben ausgeht"),
                   isOn: Binding(get: { watching }, set: { on in Task { await schedule(on ? "on" : "off") } })).disabled(busy)
            if let why = failed {
                CardFailure(text: L("That did not work. In the terminal: deploys balances", "Das hat nicht geklappt. Im Terminal: deploys balances"), why: why) { await load(["balances", "list", "--json"]) }
            }
            if let note { Text(note.text).font(.caption).foregroundStyle(note.bad ? Color.warningText : Color.secondary).textSelection(.enabled) }
            ForEach(entries) { e in
                row(e)
                if keyFor == e.id { keyRow(e) }
            }
            Text(L("Connect: sign in to the billing page once, then the amount is read from it every hour. Connect each account only once, or it counts twice. A refusal for lack of credit is found in the logs of your Vercel projects.",
                   "Verbinden: Du meldest dich einmal auf der Abrechnungsseite an, danach wird der Betrag dort jede Stunde gelesen. Verbinde jedes Konto nur einmal, sonst zählt es doppelt. Ob ein Dienst wegen leerem Guthaben ablehnt, steht in den Logs deiner Vercel-Projekte."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { await load(["balances", "list", "--json"]); await schedule("status") }
        .onChange(of: connect.saved) { Task { await load(["balances", "list", "--json"]) } }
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
                    if e.state == "key" {
                        Text(L("There is credit here, so the key there is probably another account's.", "Hier ist Guthaben, der Key dort gehört also wohl zu einem anderen Konto."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let c = connectionText(e.id) { Text(c.text).font(.caption).foregroundStyle(c.bad ? Color.warningText : Color.secondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                if let a = e.amount { Text(uiMoney(a, code: e.currency, digits: 2)).font(.callout).monospacedDigit() }
                Text(e.stateText).font(.caption).foregroundStyle(e.state == "ok" ? Color.secondary : Color.warningText)
                if let s = e.seen { Text(L("as of \(day(s))", "Stand \(day(s))")).font(.caption2).foregroundStyle(.secondary) }
                if let x = e.expires { Text(L("until \(x)", "bis \(x)")).font(.caption2).foregroundStyle(.secondary) }
            }
            if connect.stores[e.id] == nil {
                TextField(L("New amount", "Neuer Betrag"), text: Binding(get: { drafts[e.id] ?? "" }, set: { drafts[e.id] = $0 }), prompt: Text(L("Amount", "Betrag")))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 80).onSubmit { save(e) }
                    .accessibilityLabel(L("New amount for \(e.label)", "Neuer Betrag für \(e.label)"))
                if !(drafts[e.id] ?? "").isEmpty { Button(L("Save", "Sichern")) { save(e) }.font(.caption).disabled(busy) }
            }
            if e.billing != nil, connect.stores[e.id] == nil || connect.problems[e.id] != nil {
                Button(L("Connect", "Verbinden")) { Task { await connect.connect(e) } }.font(.caption).disabled(connect.waiting.contains(e.id))
            }
            Menu {
                Button(L("Open billing page in Chrome", "Abrechnungsseite in Chrome öffnen")) { Task {
                        do { _ = try await Tool.run(["balances", "open", e.id], timeout: 30); failed = nil } catch { failed = error.localizedDescription }
                    } }
                if e.service != "dataforseo" {
                    Button(L("Enter a key for a project…", "Key für ein Projekt eintragen…")) { key = ""; note = nil; project = projects(e).first ?? ""; keyFor = e.id }
                }
                if connect.stores[e.id] != nil { Button(L("Disconnect", "Trennen"), role: .destructive) { Task { await connect.disconnect(e.id) } } }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel(L("More for \(e.label)", "Mehr für \(e.label)")) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func connectionText(_ id: String) -> (text: String, bad: Bool)? {
        if connect.waiting.contains(id) { return (L("Waiting for you in the browser window", "Wartet auf dich im Browser-Fenster"), false) }
        switch connect.problems[id] {
        case .signedOut: return (L("Signed out: connect again", "Abgemeldet: neu verbinden"), true)
        case .unreadable: return (L("No clear amount found on the billing page: please enter it", "Auf der Abrechnungsseite war kein eindeutiger Betrag: bitte selbst eintragen"), true)
        case nil: return connect.stores[id] == nil ? nil : (L("Connected, read every hour", "Verbunden, wird jede Stunde gelesen"), false)
        }
    }

    /// The projects that use the service of this account, its own first.
    private func projects(_ e: BalanceEntry) -> [String] {
        e.projects + Set(entries.filter { $0.service == e.service }.flatMap(\.projects)).subtracting(e.projects).sorted()
    }

    private func keyRow(_ e: BalanceEntry) -> some View {
        HStack {
            Picker(L("Project", "Projekt"), selection: $project) { ForEach(projects(e), id: \.self) { Text(Demo.mask($0)).tag($0) } }.fixedSize()
            if e.service == "anthropic" {
                Button(L("Get a new key…", "Neuen Key holen…")) {
                    let p = project
                    Task { if let r = await connect.takeKey(e, project: p) { note = r; if !r.bad { keyFor = nil } } }
                }.disabled(busy || project.isEmpty || connect.waiting.contains(e.id))
                    .help(L("Opens the Anthropic page: create a key there and it is taken over", "Öffnet die Anthropic-Seite: Erstelle dort einen Key, er wird übernommen"))
            }
            SecureField(L("New key", "Neuer Key"), text: $key, prompt: Text(L("New key", "Neuer Key"))).labelsHidden().textFieldStyle(.roundedBorder)
            Button(L("Save at Vercel", "Bei Vercel sichern")) { Task { await saveKey(e) } }.disabled(busy || key.isEmpty || project.isEmpty)
            Button(L("Cancel", "Abbrechen")) { key = ""; keyFor = nil }
        }
    }

    private func saveKey(_ e: BalanceEntry) async {
        busy = true; defer { busy = false }
        do {
            let d = try await Tool.run(["balances", "key", e.id, project, "--json"], stdin: key.trimmingCharacters(in: .whitespacesAndNewlines), timeout: 120)
            if let r = BalanceEntry.parse(d) { entries = r }
            note = (BalanceConnect.keySaved(project), false)
            keyFor = nil
        } catch { note = (LogTools.maskSecrets(error.localizedDescription), true) }
        key = ""
    }

    private func day(_ t: Double, time: Bool = false) -> String {
        Date(timeIntervalSince1970: t).formatted(Date.FormatStyle(date: .abbreviated, time: time ? .shortened : .omitted).locale(uiLocale))
    }

    private func save(_ e: BalanceEntry) {
        let typed = (drafts[e.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        guard let v = BalanceEntry.amount(typed) else {
            failed = L("“\(typed)” is not an amount. Type it like \(uiMoney(1234.5, code: e.currency, digits: 2)).",
                       "„\(typed)“ ist kein Betrag. Schreib ihn wie \(uiMoney(1234.5, code: e.currency, digits: 2)).")
            return
        }
        Task { await load(["balances", "set", e.id, "--amount", v, "--json"]); if failed == nil { drafts[e.id] = nil } }
    }

    private func load(_ args: [String], timeout: TimeInterval = 60) async {
        busy = true; failed = nil
        let a = await Tool.answer(args, timeout: timeout)
        if let r = BalanceEntry.parse(a.data) { entries = r } else { failed = a.why }
        busy = false
    }

    private func schedule(_ what: String) async {
        if what != "status" {
            do { _ = try await Tool.run(["balances", "schedule", what], timeout: 30) } catch { failed = error.localizedDescription }
        }
        if let d = try? await Tool.run(["balances", "schedule", "status"], timeout: 30) { watching = String(decoding: d, as: UTF8.self).contains(": scheduled") }
    }
}
