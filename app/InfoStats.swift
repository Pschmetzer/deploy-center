// Deploy Center — Info Center: the numbers over time (`deploys codex stats --json`), the secrets of a repo (`deploys leaks`),
// and how the scan is set up (`deploys codex settings`).

import SwiftUI
import Charts

struct CodexStats: Decodable, Sendable {
    struct Day: Decodable, Sendable, Identifiable { let day: String; let found: Int; let settled: Int; let open: Int; var id: String { day } }
    struct File: Decodable, Sendable { let repo: String?; let file: String?; let findings: Int? }
    let total: Int?; let fixed: Int?; let notABug: Int?; let hitRate: Int?; let medianHours: Double?; let tokens: Int?
    let days: [Day]?; let files: [File]?; let categories: [String: Int]?

    /// The last seven days as a text to paste.
    func week(now: Date = Date()) -> String {
        let from = InfoText.day(now.addingTimeInterval(-6 * 86400))
        let week = (days ?? []).filter { $0.day >= from }
        let found = week.reduce(0) { $0 + $1.found }, settled = week.reduce(0) { $0 + $1.settled }, open = days?.last?.open ?? 0
        return L("Codex, last 7 days: \(found) found, \(settled) settled, \(open) open.", "Codex, letzte 7 Tage: \(found) gefunden, \(settled) erledigt, \(open) offen.")
    }
}

struct InfoStatsView: View {
    @State private var stats: CodexStats?
    @State private var failed: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let s = stats {
                    HStack {
                        Text(verbatim: s.week()).font(.headline)
                        Spacer()
                        Button(L("Copy", "Kopieren")) { Pasteboard.copy(s.week()) }
                    }
                    Text(line(s)).font(.callout).foregroundStyle(.secondary)
                    if let days = s.days, days.count > 1 { chart(days) }
                    if let c = s.categories, !c.isEmpty {
                        Text(c.sorted { $0.value > $1.value }.map { "\(InfoText.category($0.key) ?? L("Other", "Anderes")) \($0.value)" }.joined(separator: " · ")).font(.callout)
                    }
                    if let f = s.files, !f.isEmpty, !Demo.on {
                        Text(L("Files with the most bugs", "Dateien mit den meisten Fehlern")).font(.headline)
                        ForEach(Array(f.prefix(12).enumerated()), id: \.offset) { _, x in
                            Text(verbatim: "\(x.findings ?? 0)  \(x.repo ?? "?")/\(x.file ?? "?")").font(.caption.monospaced())
                        }
                    }
                } else if let failed { Text(failed).foregroundStyle(Color.dangerText) } else { ProgressView().accessibilityLabel(L("Loading", "Lädt")) }
            }
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
        .task {
            do { stats = try await Tool.json(["codex", "stats", "--json"], as: CodexStats.self, timeout: 60) } catch { failed = error.localizedDescription }
        }
    }

    private func line(_ s: CodexStats) -> String {
        var parts = [L("\(s.total ?? 0) found in all, \(s.fixed ?? 0) fixed, \(s.notABug ?? 0) no bug", "\(s.total ?? 0) insgesamt gefunden, \(s.fixed ?? 0) behoben, \(s.notABug ?? 0) kein Bug")]
        if let h = s.hitRate { parts.append(L("\(h) % were real", "\(h) % waren echt")) }
        if let m = s.medianHours { parts.append(L("found to merged: \(Int(m)) h (median)", "vom Fund bis zum Merge: \(Int(m)) Std. (Median)")) }
        if let t = s.tokens { parts.append(L("Codex tokens: \(t.formatted(.number.locale(uiLocale)))", "Codex-Tokens: \(t.formatted(.number.locale(uiLocale)))")) }
        return parts.joined(separator: " · ")
    }

    private func chart(_ days: [CodexStats.Day]) -> some View {
        Chart(days) { d in
            BarMark(x: .value(L("Day", "Tag"), String(d.day.suffix(5))), y: .value(L("Found", "Gefunden"), d.found)).foregroundStyle(Color.secondary.opacity(0.5))
            LineMark(x: .value(L("Day", "Tag"), String(d.day.suffix(5))), y: .value(L("Open", "Offen"), d.open)).foregroundStyle(Color.accentColor)
        }
        .frame(height: 180)
        .accessibilityLabel(L("Bars: found per day. Line: open findings.", "Balken: Funde pro Tag. Linie: offene Funde."))
        .overlay(alignment: .topTrailing) { Text(L("Bars: found · Line: open", "Balken: gefunden · Linie: offen")).font(.caption2).foregroundStyle(.secondary) }
    }
}

struct LeakHit: Decodable, Sendable {
    let repo: String?; let rule: String?; let file: String?; let line: Int?; let commit: String?
    let inHead: Bool?; let example: Bool?; let state: String?; let marked: String?; let alsoIn: [String]?
    /// Hits of one rule in one file are one thing to decide.
    var group: String { "\(rule ?? "")|\(file ?? "")" }
}

struct InfoLeaks: View {
    let repo: String
    @ObservedObject var actions: InfoActions
    let changed: () async -> Void
    @State private var hits: [LeakHit]?
    @State private var showDone = false
    /// The read failed: not the same as no hits.
    @State private var failed = false

    private var groups: [(first: LeakHit, count: Int)] {
        let shown = (hits ?? []).filter { showDone || $0.state == "open" }
        var order: [String] = [], by: [String: [LeakHit]] = [:]
        for h in shown { if by[h.group] == nil { order.append(h.group) }; by[h.group, default: []].append(h) }
        return order.compactMap { k in by[k].map { ($0.first { $0.inHead == true } ?? $0[0], $0.count) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if failed {
                HStack {
                    Text(L("The secrets could not be read.", "Die Secrets ließen sich nicht lesen.")).font(.caption).foregroundStyle(Color.dangerText)
                    Button(L("Try again", "Erneut versuchen")) { Task { await load() } }.controlSize(.small)
                }
            } else if hits == nil { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            if let hits, hits.isEmpty { Text(L("None found.", "Keine gefunden.")).font(.caption).foregroundStyle(.secondary) }
            LazyVStack(alignment: .leading, spacing: 4) { ForEach(groups, id: \.first.group) { g in row(g.first, g.count) } }
            if let hits, hits.contains(where: { $0.state != "open" }) {
                Toggle(L("Show the ones that are done", "Erledigte zeigen"), isOn: $showDone).font(.caption)
            }
        }
        .task(id: repo) { await load() }
    }

    private func load() async {
        failed = false
        do { hits = try await Tool.json(["leaks", repo, "--all", "--json"], as: [LeakHit].self, timeout: 30) }
        catch { if !Task.isCancelled { hits = nil; failed = true } }
    }

    private func row(_ h: LeakHit, _ n: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if h.inHead == true { InfoBadge(text: L("still in the code", "noch im Code"), color: .dangerText) }
            else if h.inHead == false { InfoBadge(text: L("only in the history", "nur im Verlauf")) }
            if h.example == true { InfoBadge(text: L("example?", "Beispiel?")) }
            if let a = h.alsoIn, !a.isEmpty { InfoBadge(text: L("same key in \(a.count) more", "gleicher Schlüssel in \(a.count) weiteren"), color: .warningText).help(a.map(Demo.mask).joined(separator: ", ")) }
            if h.state != "open" { InfoBadge(text: h.state == "replaced" ? L("replaced", "ersetzt") : L("no key", "kein Schlüssel"), color: .good) }
            Text(verbatim: "\(h.rule ?? "?") – \(h.file ?? "?"):\(h.line ?? 0)" + (n > 1 ? "  ×\(n)" : "")).font(.caption.monospaced()).textSelection(.enabled)
            Spacer(minLength: 4)
            if let p = InfoText.replaceAt(h.rule), h.state == "open" { Link(L("Replace at \(p.name)", "Ersetzen bei \(p.name)"), destination: p.url).font(.caption) }
            Menu {
                if h.state == "open" {
                    Button(L("Replaced where it was issued", "Beim Aussteller ersetzt")) { mark(h, "replaced") }
                    Button(L("Not a real key", "Kein echter Schlüssel")) { mark(h, "no-key") }
                } else { Button(L("Open again", "Wieder öffnen")) { mark(h, "open") } }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel(L("What to do with it", "Was damit tun")) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(actions.jobs.contains { $0.args.first == "leaks" })
        }
    }

    private func mark(_ h: LeakHit, _ state: String) {
        actions.run(L("Saving …", "Sichere …"), ["leaks", "mark", repo, h.rule ?? "", h.file ?? "", state]) { await load(); await changed() }
    }
}

/// How the scan works, and the night shift. Each switch is one `deploys codex set`.
struct InfoSetup: View {
    struct Values: Decodable { let secondOpinion: Bool?; let review: Bool?; let standIn: Bool?; let proof: Bool?; let parallel: Int?; let model: String?; let effort: String?; let skip: [String]?; let repos: [String: Repo]? }
    struct Repo: Decodable { let model: String?; let effort: String?; let skip: [String]? }
    /// nil: for all repos.
    let repo: Overview.Repo?
    @ObservedObject var actions: InfoActions
    @State private var v: Values?
    @State private var time = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var model = ""
    @State private var skip = ""
    /// What runs by itself now, read from the CLI (`codex schedule status --json`, `codex night status`); nil: not read yet.
    struct Plan: Decodable { let scheduled: Bool?; let at: String? }
    @State private var plan: Plan?
    @State private var night = false
    @State private var planFailed = false
    /// The picker takes the stored time once, when the window opens; later reloads keep what the person chose.
    @State private var timeRead = false

    private var own: Repo? { repo?.path.flatMap { v?.repos?[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(repo.map { L("Scan of ", "Prüfung von ") + Demo.mask($0.title) } ?? L("How the scan works", "So arbeitet die Prüfung")).font(.headline)
            if repo == nil {
                toggle(L("Claude checks high findings before they count as sure", "Claude prüft hohe Funde, bevor sie als sicher gelten"), "secondOpinion", v?.secondOpinion)
                toggle(L("Codex reads each fix before its pull request", "Codex liest jeden Fix vor seinem Pull Request"), "review", v?.review)
                toggle(L("A failing test first, then the fix", "Erst ein Test, der scheitert, dann der Fix"), "proof", v?.proof)
                toggle(L("Claude scans while Codex is at its limit", "Claude prüft, solange Codex am Limit ist"), "standIn", v?.standIn)
                Picker(L("Repos at once (while the Mac has room)", "Repos gleichzeitig (solange der Mac Luft hat)"), selection: Binding(get: { v?.parallel ?? 1 }, set: { set("parallel", "\($0)") })) {
                    ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                }.fixedSize()
                Divider()
                Text(planText).font(.callout).foregroundStyle(planFailed ? Color.dangerText : Color.secondary)
                    .accessibilityLabel(planText)
                DatePicker(L("Every day at", "Täglich um"), selection: $time, displayedComponents: .hourAndMinute).fixedSize()
                HStack {
                    Button(L("Scan daily", "Täglich prüfen")) { actions.run(L("Saving …", "Sichere …"), ["codex", "schedule", "on", clock]) { await load() } }
                    Button(L("Night shift: scan, fix, cross-check", "Nachtschicht: prüfen, beheben, gegenprüfen")) { actions.run(L("Saving …", "Sichere …"), ["codex", "night", "on", clock]) { await load() } }
                    Button(L("Off", "Aus")) { actions.run(L("Saving …", "Sichere …"), ["codex", "night", "off"]) { await load() } }
                }
            }
            Picker(L("How thorough", "Gründlichkeit"), selection: Binding(get: { (repo == nil ? v?.effort : own?.effort) ?? "" }, set: { set("effort", $0) })) {
                Text(L("Default", "Standard")).tag("")
                ForEach(["low", "medium", "high", "xhigh"], id: \.self) { Text($0).tag($0) }
            }.fixedSize()
            HStack { TextField(L("Codex model (empty: default)", "Codex-Modell (leer: Standard)"), text: $model); Button(L("Save", "Sichern")) { set("model", model) } }
            HStack { TextField(L("Leave out folders, comma separated", "Ordner auslassen, mit Komma"), text: $skip); Button(L("Save", "Sichern")) { set("skip", skip) } }
            if let m = actions.message { Text(m).font(.caption).foregroundStyle(actions.failed ? Color.dangerText : Color.secondary) }
        }
        .padding(14).frame(width: 460).disabled(actions.saving)
        .task { await load() }
    }

    private var clock: String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", locale: Locale(identifier: "en_US_POSIX"), c.hour ?? 6, c.minute ?? 0)
    }
    private func toggle(_ title: String, _ key: String, _ on: Bool?) -> some View {
        Toggle(title, isOn: Binding(get: { on == true }, set: { set(key, $0 ? "on" : "off") }))
    }
    private func set(_ key: String, _ value: String) {
        actions.run(L("Saving …", "Sichere …"), ["codex", "set", key, value] + (repo?.path.map { ["--repo", $0] } ?? [])) { await load() }
    }
    private var planText: String {
        if planFailed { return L("Could not read what runs at night.", "Was nachts läuft, ließ sich nicht lesen.") }
        guard let plan else { return L("Reading …", "Lese …") }
        guard plan.scheduled == true else { return L("Now: off", "Jetzt: aus") }
        let at = plan.at ?? "?"
        return night ? L("Now: night shift at \(at)", "Jetzt: Nachtschicht um \(at)") : L("Now: daily at \(at)", "Jetzt: täglich um \(at)")
    }
    private func loadPlan() async {
        let p = try? await Tool.json(["codex", "schedule", "status", "--json"], as: Plan.self, timeout: 20)
        let n = try? await Tool.run(["codex", "night", "status"])
        planFailed = p == nil || n == nil
        plan = p
        night = n.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) == "on"
        // Show the set time in the picker, so the window never claims 06:00 while another time runs.
        if !timeRead, let at = p?.at, p?.scheduled == true, let t = Self.parse(at) { time = t }
        if p != nil { timeRead = true }
    }
    private static func parse(_ hm: String) -> Date? {
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }
    private func load() async {
        await loadPlan()
        v = try? await Tool.json(["codex", "settings", "--json"], as: Values.self, timeout: 20)
        model = (repo == nil ? v?.model : own?.model) ?? ""
        skip = ((repo == nil ? v?.skip : own?.skip) ?? []).joined(separator: ", ")
    }
}
