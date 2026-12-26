// Deploy Center — Info Center: per repo what the checks found (Codex, OSV-Scanner, gitleaks, Semgrep) and which fix
// pull requests followed. All the joining is in `deploys overview --json` (lib/x-overview.sh). The window opens with the
// last look, then reads what is on this Mac, then asks GitHub; while a run goes on only the repo that got further is read
// again. Findings: InfoFindings.swift, numbers and secrets: InfoStats.swift, "Fix all": CodexFixAll.swift.

import SwiftUI

/// `deploys overview --json`. Every field is optional, so an older or newer script still decodes.
struct Overview: Decodable, Sendable {
    /// `findings` are open; `pending` are fixed and wait for the merge of their pull request.
    struct Codex: Decodable, Sendable {
        let at: String?; let findings: [CodexScanResult.Finding]?; let pending: [CodexScanResult.Finding]?; let error: String?
        let later: [CodexScanResult.Finding]?; let settled: [CodexScanResult.Finding]?
        /// The commit Codex read, when the repo was last looked at (new commits or not), and the commits since.
        let commit: String?; let checked: String?; let newCommits: Int?
    }
    struct Check: Decodable, Sendable { let id: String?; let at: Double?; let osv: Int?; let gitleaks: Int?; let semgrep: Int?; let tools: [String: String]? }
    struct Nightly: Decodable, Sendable { let at: Double?; let newFindings: Int?; let newLeaks: Int?; let note: String? }
    struct Leaks: Decodable, Sendable { let open: Int?; let inHead: Int?; let example: Int?; let replaced: Int? }
    struct PR: Decodable, Sendable {
        let number: Int?; let title: String?; let state: String?; let url: String?
        let createdAt: String?; let mergedAt: String?; let changedFiles: Int?; let additions: Int?; let deletions: Int?
    }
    struct Repo: Decodable, Sendable, Identifiable {
        let repo: String?; let name: String?; let path: String?; let codex: Codex?; let check: Check?; let nightly: Nightly?; let leaks: Leaks?
        /// The newest fix pull requests, and how many were merged in all.
        let prs: [PR]?; let merged: Int?
        /// false: this account may not push there, so no fix pull request is possible; nil: not known.
        let push: Bool?
        let `private`: Bool?
        var id: String { repo ?? "local:\(name ?? "?")" }
        var title: String { repo ?? name ?? "?" }
        /// Without the ones Claude doubts: they are shown, but do not alarm.
        func codexCount(_ severity: String) -> Int { (codex?.findings ?? []).filter { $0.severity == severity && $0.confirmed != false }.count }
        var openLeaks: Int { leaks?.open ?? check?.gitleaks ?? 0 }
        var urgent: Bool { !reasons.isEmpty }
        /// Why it is urgent, in words: the red mark alone does not say it.
        var reasons: [String] {
            let high = codexCount("high"), new = nightly?.newLeaks ?? 0, found = nightly?.newFindings ?? 0
            let shown = `private` == false ? max(0, (leaks?.inHead ?? 0) - (leaks?.example ?? 0)) : 0
            return [shown > 0 ? L(plural(shown, "secret in a public repo", "secrets in a public repo"), plural(shown, "Secret in einem öffentlichen Repo", "Secrets in einem öffentlichen Repo")) : nil,
                    high > 0 ? L(plural(high, "high Codex finding", "high Codex findings"), plural(high, "hoher Codex-Fund", "hohe Codex-Funde")) : nil,
                    new > 0 ? L(plural(new, "new secret", "new secrets"), plural(new, "neues Secret", "neue Secrets")) : nil,
                    found > 0 ? L(plural(found, "new finding of the nightly check", "new findings of the nightly check"), plural(found, "neuer Fund der Nachtprüfung", "neue Funde der Nachtprüfung")) : nil].compactMap { $0 }
        }
        /// What "Fix all" can work on: not without a GitHub origin or push access, not while its last fix PR is open.
        var fixable: Int {
            repo == nil || push == false || !(codex?.pending ?? []).isEmpty ? 0 : codex?.findings?.count ?? 0
        }
        /// Scanned, and nothing open anywhere.
        var clean: Bool { codex?.at != nil && codex?.error == nil && !urgent && (codex?.findings ?? []).isEmpty && (codex?.pending ?? []).isEmpty && openLeaks == 0 }
    }
    let at: String?
    var repos: [Repo]?

    /// The shown repos: the filter, a severity, and a search in names and findings.
    static func filtered(_ repos: [Repo], search: String, filter: InfoText.Filter, severity: String = "", hidden: Set<String> = []) -> [Repo] {
        repos.filter { r in
            !hidden.contains(r.id) && filter.fits(r) && (severity.isEmpty || r.codexCount(severity) > 0)
                && (search.isEmpty || r.title.localizedCaseInsensitiveContains(search) || (r.codex?.findings ?? []).contains { InfoText.matches($0, search) })
        }
    }

    /// This look with the rows of a newer one for some repos.
    func with(_ new: Overview) -> Overview {
        var out = self
        let by = Dictionary((new.repos ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        out.repos = (repos ?? []).map { by[$0.id] ?? $0 }
        return out
    }
}

/// `deploys check show <id>`: the parts the Info Center lists. No secret values are ever in it.
struct OverviewCheckDetails: Decodable, Sendable {
    /// What one tool did, when it has nothing to list.
    static func verdict(_ status: String?, _ error: String?) -> String? {
        switch status {
        case "clean": return L("clean", "sauber")
        case "missing": return L("not installed", "nicht installiert")
        case "error": return L("failed", "gescheitert") + (error.map { ": \($0)" } ?? "")
        default: return nil
        }
    }
    struct Code: Decodable, Sendable { let rule: String?; let file: String?; let line: Int?; let severity: String?; let message: String? }
    struct Package: Decodable, Sendable { let package: String?; let version: String?; let file: String? }
    struct Leaks: Decodable, Sendable { let status: String?; let error: String? }
    struct CodePart: Decodable, Sendable { let status: String?; let error: String?; let items: [Code]? }
    struct Packages: Decodable, Sendable { let status: String?; let error: String?; let items: [Package]? }
    let gitleaks: Leaks?
    let semgrep: CodePart?
    let osv: Packages?
}

struct InfoCenterView: View {
    enum Tab: String { case repos, findings, live, stats }
    @ObservedObject var store: Store
    @StateObject private var actions = InfoActions()
    @ObservedObject private var watch = InfoWatch.shared
    @State private var data: Overview?
    @State private var selected: String?
    @State private var search = ""
    @AppStorage("infoTab") private var tab = Tab.repos.rawValue
    @AppStorage("infoFilter") private var filterName = InfoText.Filter.all.rawValue
    @AppStorage("infoSort") private var sortName = InfoText.Sort.urgency.rawValue
    /// Only repos with a Codex finding of this severity; "" is all.
    @AppStorage("infoSeverity") private var severity = ""
    @AppStorage("infoHidden") private var hiddenList = ""
    /// When the window was last closed: what came since is counted.
    @AppStorage("infoLastVisit") private var lastVisit = 0.0
    @State private var since = Date.distantFuture
    @State private var loading = false
    @State private var failed: String?
    @State private var details: OverviewCheckDetails?
    @State private var detailsFailed = false
    /// Counts the reloads, so that an older one that ends late does not replace a newer result.
    @State private var turn = 0
    @State private var running: String?
    @State private var picked = Set<String>()
    @State private var tidy = false
    @State private var setup = false
    @State private var repoSetup = false
    @State private var showClean = false

    private var filter: InfoText.Filter { InfoText.Filter(rawValue: filterName) ?? .all }
    private var hidden: Set<String> { Set(hiddenList.split(separator: "\n").map(String.init)) }
    private var repos: [Overview.Repo] {
        InfoText.sorted(Overview.filtered(data?.repos ?? [], search: search, filter: filter, severity: severity, hidden: hidden), by: InfoText.Sort(rawValue: sortName) ?? .urgency)
    }
    private var current: Overview.Repo? { repos.first { $0.id == selected } }
    private typealias Entry = (repo: Overview.Repo, finding: CodexScanResult.Finding)
    /// Every open finding of the shown repos, the most severe first.
    private var entries: [Entry] {
        repos.flatMap { r in (r.codex?.findings ?? []).map { (repo: r, finding: $0) } }
            .filter { (severity.isEmpty || $0.finding.severity == severity) && (InfoText.matches($0.finding, search) || $0.repo.title.localizedCaseInsensitiveContains(search)) }
            .sorted { CodexScanText.rank($0.finding.severity) < CodexScanText.rank($1.finding.severity) }
    }

    var body: some View {
        VStack(spacing: 0) {
            summary.padding(10)
            CodexFixAllBar(open: (data?.repos ?? []).reduce(0) { $0 + $1.fixable }, blocked: blocked, repos: (data?.repos ?? []).filter { $0.fixable > 0 }.count,
                           current: $running) { repo in await reload(repo: repo, local: true) }
                .padding([.horizontal, .bottom], 10)
            if let failed, data != nil {
                Text(L("Reloading failed, these are the older figures: ", "Neu laden gescheitert, das sind die älteren Zahlen: ") + failed)
                    .font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .bottom], 10)
            }
            controls.padding([.horizontal, .bottom], 10)
            Divider()
            content
            if !actions.jobs.isEmpty || actions.message != nil {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(actions.jobs) { job in
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).accessibilityLabel(L("Running", "Läuft"))
                            Text(job.what).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if job.cancellable { Button(L("Cancel", "Abbrechen")) { actions.cancel(job.id) }.controlSize(.small) }
                        }
                    }
                    if let m = actions.message {
                        Text(m).font(.caption).foregroundStyle(actions.failed ? Color.dangerText : Color.secondary).lineLimit(2).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
        }
        .frame(minWidth: 900, minHeight: 520)
        .searchable(text: $search, prompt: Text(L("Repo, file or finding", "Repo, Datei oder Fund")))
        .task {
            since = lastVisit > 0 ? Date(timeIntervalSince1970: lastVisit) : .distantFuture
            await firstLook()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                if NSApp.isActive { await reload() }
            }
        }
        .task(id: current?.check?.id) { await loadDetails(current?.check?.id) }
        .onChange(of: watch.target) { follow() }
        .onDisappear { lastVisit = Date().timeIntervalSince1970 }
        .sheet(item: $actions.page) { p in page(p) }
        .sheet(isPresented: $tidy) { InfoTidyUp(list: entries, actions: actions) { await reload(local: true) } }
    }

    @ViewBuilder private var content: some View {
        switch Tab(rawValue: tab) ?? .repos {
        case .repos:
            HSplitView {
                list.frame(minWidth: 400, idealWidth: 460)
                detail.frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            }
        case .findings: all
        case .live: LiveErrorsView(query: search)
        case .stats: InfoStatsView()
        }
    }

    /// Open findings no fix pull request can reach: no push access, or no GitHub origin.
    private var blocked: Int {
        (data?.repos ?? []).filter { $0.repo == nil || $0.push == false }.reduce(0) { $0 + ($1.codex?.findings?.count ?? 0) }
    }

    private var summary: some View {
        let all = data?.repos ?? []
        let findings = all.reduce(0) { $0 + ($1.codex?.findings?.count ?? 0) }
        let high = all.reduce(0) { $0 + $1.codexCount("high") }
        let secrets = all.reduce(0) { $0 + $1.openLeaks }
        let inHead = all.reduce(0) { $0 + ($1.leaks?.inHead ?? 0) }
        let merged = all.reduce(0) { $0 + ($1.merged ?? 0) }
        let open = all.reduce(0) { $0 + ($1.prs ?? []).filter { $0.state == "OPEN" }.count }
        return HStack(spacing: 18) {
            figure("\(all.count)", L("repos", "Repos")) { show(.repos, .all) }
            figure("\(findings)", L("Codex findings, \(high) high", "Codex-Funde, \(high) hoch"), warn: high > 0) { show(.findings, .all) }
            figure("\(secrets)", L("secret hits, \(inHead) still in the code", "Secret-Treffer, \(inHead) noch im Code"), warn: inHead > 0) { show(.repos, .leaks) }
            figure(all.contains { $0.merged != nil } ? "\(merged)" : "–", L("fix PRs merged, \(open) open", "Fix-PRs gemergt, \(open) offen")) { show(.repos, .openPRs) }
            if let n = news { Text(n).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if let at = InfoText.date(data?.at) { Text(L("As of ", "Stand ") + uiTimeOrDay(at)).font(.caption).foregroundStyle(.secondary) }
            if loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            Button(L("Reload", "Neu laden")) { Task { await reload() } }.disabled(loading).keyboardShortcut("r")
        }
    }

    /// "Since your last visit": new, fixed.
    private var news: String? {
        guard since != .distantFuture, let all = data?.repos else { return nil }
        let new = all.flatMap { $0.codex?.findings ?? [] }.filter { InfoText.date($0.first).map { $0 > since } ?? false }.count
        let fixed = all.flatMap { $0.codex?.settled ?? [] }.filter { $0.result == "fixed" && (InfoText.date($0.merged).map { $0 > since } ?? false) }.count
        return new + fixed == 0 ? nil : L("Since your last visit: \(new) new, \(fixed) fixed", "Seit deinem letzten Besuch: \(new) neu, \(fixed) behoben")
    }

    private func show(_ t: Tab, _ f: InfoText.Filter) { tab = t.rawValue; filterName = f.rawValue }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker(L("View", "Ansicht"), selection: $tab) {
                Text(L("Repos", "Repos")).tag(Tab.repos.rawValue)
                Text(L("All findings", "Alle Funde")).tag(Tab.findings.rawValue)
                Text(L("Live errors", "Live-Fehler")).tag(Tab.live.rawValue)
                Text(L("Numbers", "Zahlen")).tag(Tab.stats.rawValue)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker(L("Show", "Zeigen"), selection: $filterName) { ForEach(InfoText.Filter.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }.labelsHidden().fixedSize()
            Picker(L("Severity", "Schweregrad"), selection: $severity) {
                Text(L("Every severity", "Jeder Schweregrad")).tag("")
                ForEach(["high", "medium", "low"], id: \.self) { s in Text(CodexScanText.severity(s)).tag(s) }
            }.labelsHidden().fixedSize()
            Picker(L("Sort", "Sortieren"), selection: $sortName) { ForEach(InfoText.Sort.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }.labelsHidden().fixedSize()
            Spacer()
            Button(L("Tidy up …", "Aufräumen …")) { tidy = true }.disabled(entries.isEmpty || Demo.on)
                .help(L("One finding after the other: fix, no bug or later", "Ein Fund nach dem anderen: beheben, kein Bug oder später"))
            Menu(L("More", "Mehr")) {
                Button(L("Only scan, fix nothing", "Nur prüfen, nichts beheben")) { actions.run(L("Codex reads the new commits …", "Codex liest die neuen Commits …"), ["codex", "--no-notify"], timeout: 6 * 3600) { await reload(local: true) } }.disabled(actions.busy(["codex", "--no-notify"]))
                Button(L("Fix only the high ones", "Nur die hohen beheben")) { actions.run(L("Starting …", "Starte …"), ["codex", "fix-all", "--severity", "high"]) }
                Button(L("Fix in the cloud instead of on this Mac", "In der Cloud statt auf diesem Mac beheben")) { actions.run(L("Handing over …", "Übergebe …"), ["codex", "fix-all", "--cloud"], timeout: 600) { await reload(local: true) } }.disabled(actions.busy(["codex", "fix-all", "--cloud"]))
                Divider()
                Button(L("How the scan works …", "So arbeitet die Prüfung …")) { setup = true }
                if !hidden.isEmpty { Button(L("Show the hidden repos again (\(hidden.count))", "Ausgeblendete Repos wieder zeigen (\(hidden.count))")) { hiddenList = "" } }
                Divider()
                Button(L("Copy as Markdown", "Als Markdown kopieren")) { Pasteboard.copy(export(csv: false)) }
                Button(L("Copy as CSV", "Als CSV kopieren")) { Pasteboard.copy(export(csv: true)) }
                Button(L("Save as CSV …", "Als CSV sichern …")) { save() }
            }.fixedSize()
            .popover(isPresented: $setup) { InfoSetup(repo: nil, actions: actions) }
        }
    }

    private func figure(_ value: String, _ label: String, warn: Bool = false, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: value).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(warn ? Color.dangerText : Color.primary)
                Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain).help(L("Show these", "Diese zeigen")).accessibilityElement(children: .combine)
    }

    // MARK: The list

    private var list: some View {
        let shown = repos, busy = shown.filter { !$0.clean }, clean = shown.filter(\.clean)
        return List(selection: $selected) {
            ForEach(busy) { row($0) }
            if !clean.isEmpty {
                Section(isExpanded: $showClean) { ForEach(clean) { row($0) } } header: {
                    Button(L("Nothing open (\(clean.count))", "Nichts offen (\(clean.count))")) { showClean.toggle() }.buttonStyle(.plain)
                }
            }
        }
        .overlay {
            if data != nil, shown.isEmpty {
                VStack(spacing: 8) {
                    Text(L("No repo fits.", "Kein Repo passt.")).foregroundStyle(.secondary)
                    Button(L("Show all", "Alle zeigen")) { filterName = InfoText.Filter.all.rawValue; severity = ""; search = "" }
                }
            }
        }
    }

    private func count(_ n: Int?, _ tool: String, _ r: Overview.Repo) -> String {
        if r.check?.tools?[tool] == "error" { return L("error", "Fehler") }
        return n.map(String.init) ?? "–"
    }
    private func cell(_ label: String, _ value: String, _ width: CGFloat) -> some View {
        HStack(spacing: 3) { Text(verbatim: label).foregroundStyle(.tertiary); Text(verbatim: value) }.frame(width: width, alignment: .leading)
    }

    private func row(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if let g = InfoText.grade(r) { Text(verbatim: g).font(.caption.weight(.bold).monospaced()).foregroundStyle(g == "A" || g == "B" ? Color.successText : g == "F" || g == "D" ? Color.dangerText : Color.warningText).accessibilityLabel(L("Grade \(g)", "Note \(g)")) }
                Text(verbatim: Demo.mask(r.title)).font(.callout.weight(.semibold)).lineLimit(1)
                if let running, running.components(separatedBy: ", ").contains(r.name ?? "") { ProgressView().controlSize(.mini).accessibilityLabel(L("At work here", "Hier wird gearbeitet")) }
                if r.push == false { InfoBadge(text: L("read only", "nur lesen")) }
                Spacer()
                if r.clean { Image(systemName: "checkmark.circle").foregroundStyle(Color.good).accessibilityLabel(L("nothing open", "nichts offen")) }
                if let e = r.codex?.error {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.warningText)
                        .help(Demo.on ? L("The last Codex scan failed.", "Die letzte Codex-Prüfung ist gescheitert.") : e)
                        .accessibilityLabel(L("The last Codex scan failed.", "Die letzte Codex-Prüfung ist gescheitert."))
                }
                if r.urgent {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.dangerText)
                        .help(r.reasons.joined(separator: ", "))
                        .accessibilityLabel(L("urgent", "dringend") + ": " + r.reasons.joined(separator: ", "))
                }
            }
            HStack(spacing: 0) {
                cell("Codex", r.codex?.at == nil ? "–" : "\(r.codex?.findings?.count ?? 0) (\(r.codexCount("high")))", 90)
                cell(L("Secrets", "Secrets"), r.leaks.map { "\($0.open ?? 0)" } ?? count(r.check?.gitleaks, "gitleaks", r), 88)
                cell("Code", count(r.check?.semgrep, "semgrep", r), 92)
                cell("OSV", count(r.check?.osv, "osv", r), 60)
                cell("PRs", r.prs.map { "\($0.count)" } ?? "–", 56)
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .tag(r.id)
        .contextMenu {
            Button(L("Hide this repo", "Dieses Repo ausblenden")) { hiddenList = hidden.union([r.id]).sorted().joined(separator: "\n") }
        }
    }

    // MARK: All findings

    private var all: some View {
        let e = entries
        let sel = InfoText.selection(picked, shown: e.map(\.finding.id), all: (data?.repos ?? []).flatMap { ($0.codex?.findings ?? []).map(\.id) })
        let ids = sel.shown.sorted().joined(separator: ",")
        return VStack(spacing: 0) {
            if !sel.shown.isEmpty || sel.hidden > 0 {
                HStack {
                    Text(L("\(sel.shown.count) selected", "\(sel.shown.count) ausgewählt")).font(.callout)
                    if sel.hidden > 0 {
                        Text(L("(\(sel.hidden) more filtered out, left alone)", "(\(sel.hidden) weitere ausgefiltert, bleiben unberührt)")).font(.caption).foregroundStyle(.secondary)
                    }
                    Group {
                        Button(L("Fix these", "Diese beheben")) { act(["codex", "fix-all", "--id", ids], on: sel.shown) }
                        Button(L("No bug", "Kein Bug")) { act(["codex", "mark", ids, "not-a-bug"], on: sel.shown) }
                        Button(L("Accept", "Akzeptieren")) { act(["codex", "mark", ids, "accepted"], on: sel.shown) }
                    }.disabled(sel.shown.isEmpty)
                    Button(L("Clear", "Leeren")) { picked = [] }
                    Spacer()
                }.padding(8).disabled(sel.shown.contains(where: actions.marking))
                Divider()
            }
            if Demo.on { Text(L("Findings are hidden in demo mode.", "Funde sind im Demo-Modus ausgeblendet.")).foregroundStyle(.secondary).frame(maxHeight: .infinity) }
            else if e.isEmpty { Text(data == nil ? L("Loading …", "Lädt …") : L("No open finding fits.", "Kein offener Fund passt.")).foregroundStyle(.secondary).frame(maxHeight: .infinity) }
            else {
                List(e, id: \.finding.id) { x in
                    InfoFindingRow(finding: x.finding, repo: x.repo, fate: .open, actions: actions, showRepo: true, marked: Binding(
                        get: { picked.contains(x.finding.id ?? "") },
                        set: { on in if let id = x.finding.id { if on { picked.insert(id) } else { picked.remove(id) } } })) { await reload(repo: x.repo.repo) }
                }
            }
        }
    }
    private func act(_ args: [String], on ids: Set<String>) { actions.run(L("Working …", "Arbeite …"), args) { picked.subtract(ids); await reload(local: true) } }

    // MARK: One repo

    @ViewBuilder private var detail: some View {
        if let failed, data == nil {
            Text(failed).foregroundStyle(Color.dangerText).textSelection(.enabled).padding()
        } else if let r = current {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    head(r)
                    codex(r)
                    changes(r)
                    if let repo = r.repo, r.check != nil, !Demo.on {
                        DisclosureGroup(L("Secrets (\(r.openLeaks) open, \(r.leaks?.replaced ?? 0) done)", "Secrets (\(r.openLeaks) offen, \(r.leaks?.replaced ?? 0) erledigt)")) {
                            InfoLeaks(repo: repo, actions: actions) { await reload(repo: repo) }.frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.headline)
                    }
                    check(r)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
        } else if data == nil {
            VStack(spacing: 8) {
                ProgressView().accessibilityLabel(L("Loading", "Lädt"))
                Text(L("Reading all repos …", "Lese alle Repos …")).foregroundStyle(.secondary)
            }
        } else {
            Text(L("Pick a repo.", "Ein Repo auswählen.")).foregroundStyle(.secondary)
        }
    }

    private func head(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: Demo.mask(r.title)).font(.title3.weight(.semibold)).textSelection(.enabled)
                Spacer()
                Button(L("Fix this repo (\(r.fixable))", "Dieses Repo beheben (\(r.fixable))")) { actions.run(L("Starting …", "Starte …"), ["codex", "fix-all", "--only", r.path ?? ""]) }
                    .disabled(r.fixable == 0 || r.path == nil || actions.busy(["codex", "fix-all", "--only", r.path ?? ""]))
                Menu(L("More", "Mehr")) {
                    Button(L("Scan now", "Jetzt prüfen")) { actions.run(L("Codex reads …", "Codex liest …"), ["codex", "--no-notify", "--only", r.path ?? ""], timeout: 7200) { await reload(repo: r.repo) } }
                        .disabled(actions.busy(["codex", "--no-notify", "--only", r.path ?? ""]))
                    Button(L("Scan the whole repo again", "Ganzes Repo neu prüfen")) { actions.run(L("Codex reads …", "Codex liest …"), ["codex", "--no-notify", "--full", "--only", r.path ?? ""], timeout: 7200) { await reload(repo: r.repo) } }
                        .disabled(actions.busy(["codex", "--no-notify", "--full", "--only", r.path ?? ""]))
                    Divider()
                    Button(L("Suggest rules for CLAUDE.md", "Regeln für CLAUDE.md vorschlagen")) { actions.run(L("Claude reads …", "Claude liest …"), ["codex", "rules", r.path ?? ""], page: L("Rules for CLAUDE.md", "Regeln für CLAUDE.md"), timeout: 900) }
                    Button(L("Make Semgrep rules from the fixed bugs", "Semgrep-Regeln aus den behobenen Fehlern")) { actions.run(L("Claude writes …", "Claude schreibt …"), ["codex", "semgrep", r.path ?? "", "--save"], timeout: 900) }
                    Divider()
                    Button(L("Settings for this repo …", "Einstellungen für dieses Repo …")) { repoSetup = true }
                }.fixedSize().disabled(r.path == nil)
                .popover(isPresented: $repoSetup) { InfoSetup(repo: r, actions: actions) }
            }
            if r.urgent { Text(verbatim: L("Urgent: ", "Dringend: ") + r.reasons.joined(separator: ", ")).font(.callout).foregroundStyle(Color.dangerText) }
            if let l = scanned(r) { Text(verbatim: l).font(.caption).foregroundStyle(.secondary) }
            if let l = live(r) { Text(verbatim: l).font(.caption).foregroundStyle(Color.warningText) }
            if r.push == false { Text(L("No push access: Fix all leaves this repo out.", "Kein Schreibrecht: „Alles beheben“ lässt dieses Repo aus.")).font(.caption).foregroundStyle(.secondary) }
            if r.repo == nil { Text(L("The checkout has no GitHub origin.", "Der Checkout hat kein GitHub-origin.")).font(.caption).foregroundStyle(Color.warningText) }
        }
    }

    private func scanned(_ r: Overview.Repo) -> String? {
        guard let c = r.codex, let at = InfoText.date(c.at) else { return r.codex == nil ? nil : L("Codex has not read this repo yet.", "Codex hat dieses Repo noch nicht gelesen.") }
        var t = L("Codex read it on ", "Codex las es am ") + uiDate(at, date: .abbreviated, time: .shortened)
        if let s = c.commit { t += L(" up to ", " bis ") + s.prefix(7) }
        if let n = c.newCommits { t += n == 0 ? L(", nothing new since", ", seitdem nichts Neues") : L(", " + plural(n, "commit since", "commits since"), ", seitdem " + plural(n, "Commit", "Commits")) }
        return t
    }

    /// The projects of this repo: are its open bugs live, and are merged fixes still waiting for a deploy?
    private func live(_ r: Overview.Repo) -> String? {
        guard let repo = r.repo else { return nil }
        let items = store.allItems.filter { $0.repo?.lowercased() == repo.lowercased() && $0.lastSha != nil }
        guard !items.isEmpty else { return nil }
        var out: [String] = []
        let waiting = items.filter { i in i.changed == true && (r.prs ?? []).contains { p in InfoText.date(p.mergedAt).map { m in i.lastAt.map { m > $0 } ?? false } ?? false } }
        if !waiting.isEmpty { out.append(L("Fixes are merged but not live yet: ", "Fixes sind gemergt, aber noch nicht live: ") + waiting.map { Demo.mask($0.name) }.joined(separator: ", ")) }
        // Only when the newest commit is what runs; otherwise it is not known which bugs are out.
        let same = items.filter { $0.headSha != nil && $0.headSha == $0.lastSha }
        if r.codexCount("high") > 0, !same.isEmpty { out.append(L("The open high findings are live in ", "Die offenen hohen Funde sind live in ") + same.map { Demo.mask($0.name) }.joined(separator: ", ")) }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    private func heading(_ text: String) -> some View { Text(verbatim: text).font(.headline) }

    private func changes(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            heading(L("Changed", "Geändert") + (r.merged.map { " (" + L("\($0) merged", "\($0) gemergt") + ")" } ?? ""))
            if let note = r.nightly?.note { Text(verbatim: Demo.on ? L("note hidden", "Hinweis ausgeblendet") : note).font(.caption).foregroundStyle(Color.warningText) }
            if r.prs == nil {
                Text(L("Pull requests could not be read (gh).", "Pull Requests nicht lesbar (gh).")).font(.caption).foregroundStyle(.secondary)
            } else if r.prs?.isEmpty == true {
                Text(L("No fix pull request yet.", "Noch kein Fix-Pull-Request.")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach((r.prs ?? []).prefix(10), id: \.number) { pr in prLine(pr) }
            if let n = r.prs?.count, n > 10 { Text(L("and \(n - 10) older", "und \(n - 10) ältere")).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func prLine(_ pr: Overview.PR) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(state(pr.state)).font(.caption.weight(.semibold)).foregroundStyle(pr.state == "MERGED" ? Color.successText : Color.secondary)
            if !Demo.on, let u = pr.url.flatMap(URL.init(string:)), u.scheme == "https" {
                // verbatim: a plain Text writes 1656 as 1.656.
                Link(destination: u) { Text(verbatim: "#\(pr.number ?? 0) \(pr.title ?? "")") }.font(.callout)
                Button(L("Change", "Änderung")) { actions.run(L("Loading …", "Lade …"), ["codex", "diff", u.absoluteString], page: pr.title ?? "") }.buttonStyle(.link).font(.caption)
            } else {
                Text(verbatim: "#\(pr.number ?? 0)").font(.callout)
            }
            Spacer()
            Text(verbatim: [InfoText.date(pr.mergedAt ?? pr.createdAt).map { uiDate($0) } ?? "", "\(pr.changedFiles ?? 0) " + L("files", "Dateien"), "+\(pr.additions ?? 0) −\(pr.deletions ?? 0)"].joined(separator: " · "))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func state(_ s: String?) -> String {
        switch s {
        case "MERGED": return L("merged", "gemergt")
        case "OPEN": return L("open", "offen")
        case "CLOSED": return L("closed", "geschlossen")
        default: return s ?? "?"
        }
    }

    private func codex(_ r: Overview.Repo) -> some View {
        func shown(_ all: [CodexScanResult.Finding]?) -> [CodexScanResult.Finding] {
            (all ?? []).filter { (severity.isEmpty || $0.severity == severity) && (InfoText.matches($0, search) || r.title.localizedCaseInsensitiveContains(search)) }
                .sorted { CodexScanText.rank($0.severity) < CodexScanText.rank($1.severity) }
        }
        let open = shown(r.codex?.findings)
        return VStack(alignment: .leading, spacing: 6) {
            heading("Codex (\(open.count))")
            if let e = r.codex?.error {
                Text(verbatim: Demo.on ? L("The last scan failed.", "Die letzte Prüfung ist gescheitert.") : e).font(.caption).foregroundStyle(Color.warningText).lineLimit(3).textSelection(.enabled)
            }
            if r.codex?.at == nil { Text(L("Not scanned yet.", "Noch nicht geprüft.")).font(.caption).foregroundStyle(.secondary) }
            if !Demo.on {
                byFile(open, r)
                group(L("Fixed, pull request not merged yet", "Behoben, Pull Request noch nicht gemergt"), shown(r.codex?.pending), r, .pending)
                group(L("Put off", "Zurückgestellt"), shown(r.codex?.later), r, .later)
                group(L("Settled", "Erledigt"), shown(r.codex?.settled), r, .settled)
            }
        }
    }

    /// Open findings, those of one file together when a file has several.
    @ViewBuilder private func byFile(_ all: [CodexScanResult.Finding], _ r: Overview.Repo) -> some View {
        let files = all.reduce(into: [String]()) { if !$0.contains($1.file ?? "?") { $0.append($1.file ?? "?") } }
        ForEach(files, id: \.self) { f in
            let own = all.filter { ($0.file ?? "?") == f }
            if own.count > 1 { Text(verbatim: "\(f) (\(own.count))").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            ForEach(Array(own.enumerated()), id: \.element.id) { _, x in
                InfoFindingRow(finding: x, repo: r, fate: .open, actions: actions) { await reload(repo: r.repo) }.padding(.leading, own.count > 1 ? 10 : 0)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ all: [CodexScanResult.Finding], _ r: Overview.Repo, _ fate: InfoFindingRow.Fate) -> some View {
        if !all.isEmpty {
            DisclosureGroup("\(title) (\(all.count))") {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(all, id: \.id) { x in InfoFindingRow(finding: x, repo: r, fate: fate, actions: actions) { await reload(repo: r.repo) } }
                }
            }.font(.callout)
        }
    }

    @ViewBuilder private func check(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("Semgrep · OSV")
            if r.check == nil {
                Text(L("Not checked yet.", "Noch nicht geprüft.")).font(.caption).foregroundStyle(.secondary)
            } else if let d = details, !Demo.on {
                let gone = [("gitleaks", OverviewCheckDetails.verdict(d.gitleaks?.status, d.gitleaks?.error)),
                            ("Semgrep", OverviewCheckDetails.verdict(d.semgrep?.status, d.semgrep?.error)),
                            ("OSV", OverviewCheckDetails.verdict(d.osv?.status, d.osv?.error))].compactMap { n, v in v.map { "\(n): \($0)" } }
                if !gone.isEmpty { Text(verbatim: gone.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                lines("Code", (d.semgrep?.items ?? []).map { "[\($0.severity ?? "?")] \($0.file ?? "?"):\($0.line ?? 0)  \($0.rule ?? "")" })
                lines("OSV", (d.osv?.items ?? []).map { "\($0.package ?? "?") \($0.version ?? "") – \($0.file ?? "")" })
            } else if detailsFailed {
                Text(L("The saved check could not be read.", "Die gespeicherte Prüfung ist nicht lesbar.")).font(.caption).foregroundStyle(Color.warningText)
            }
        }
    }

    /// All of a list, drawn as it is scrolled to.
    @ViewBuilder private func lines(_ title: String, _ all: [String]) -> some View {
        if !all.isEmpty {
            DisclosureGroup("\(title) (\(all.count))") {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(all.enumerated()), id: \.offset) { _, l in Text(verbatim: l).font(.caption.monospaced()).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func page(_ p: InfoActions.Page) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: LogTools.maskSecrets(p.title)).font(.headline).lineLimit(3)
            ScrollView { Text(verbatim: p.text.isEmpty ? L("Nothing to show.", "Nichts zu zeigen.") : p.text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Button(L("Copy", "Kopieren")) { Pasteboard.copy(p.text) }
                Spacer()
                Button(L("Close", "Schließen")) { actions.page = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 680, height: 440)
    }

    // MARK: Export

    /// The shown repos and their Codex findings. In demo mode names are stand-ins and the findings stay out.
    private func export(csv: Bool) -> String {
        // A cell a spreadsheet would read as a formula starts with ' instead.
        func q(_ s: String) -> String {
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let head = ["repo", "severity", "file", "line", "title", "detail", "found", "commit"]
        var out = [csv ? head.joined(separator: ",") : "| " + head.joined(separator: " | ") + " |\n|" + String(repeating: " --- |", count: head.count)]
        for r in repos {
            let name = Demo.mask(r.title)
            let findings = Demo.on ? [] : (r.codex?.findings ?? []).filter { severity.isEmpty || $0.severity == severity }
            var rows: [[String]] = findings.map { f in
                [name, f.severity ?? "?", f.file ?? "?", "\(f.line ?? 0)", LogTools.maskSecrets(f.title ?? ""), LogTools.maskSecrets(f.detail ?? ""), String((f.first ?? "").prefix(10)), String((f.commit ?? "").prefix(10))]
            }
            if rows.isEmpty { rows = [[name] + Array(repeating: "", count: head.count - 1)] }
            for row in rows {
                out.append(csv ? row.map(q).joined(separator: ",")
                               : "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |")
            }
        }
        return out.joined(separator: "\n")
    }
    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "codex-findings-\(InfoText.day(Date())).csv"
        guard panel.runModal() == .OK, let u = panel.url else { return }
        do { try export(csv: true).write(to: u, atomically: true, encoding: .utf8) } catch { actions.failed = true; actions.message = error.localizedDescription }
    }

    // MARK: Loading

    /// The last look at once, then what is on this Mac, then GitHub.
    private func firstLook() async {
        if let old = try? await Tool.json(["overview", "--cached"], as: Overview.self, timeout: 10) { data = old; follow() }
        await reload(local: true)
        await reload()
    }

    /// `repo`: only this one is read again, with its pull requests. `local`: without GitHub.
    private func reload(repo: String? = nil, local: Bool = false) async {
        turn += 1
        let mine = turn
        loading = true
        defer { if mine == turn { loading = false } }
        let one = data != nil ? repo : nil
        do {
            // A named repo asks GitHub too, unless `local`.
            var args = ["overview", "--json"]
            if let one { args += ["--repo", one] }
            if local { args.append("--local") }
            let new = try await Tool.json(args, as: Overview.self, timeout: 180)
            // The row of one repo is right whatever else is loading; a whole look only when no newer one started.
            if one != nil { data = data?.with(new) } else { guard mine == turn else { return }; data = new }
            failed = nil
            if selected == nil { selected = repos.first?.id }
            follow()
            await watch.refresh()
        } catch {
            if mine == turn { failed = error.localizedDescription }
        }
    }

    /// A link or a notification names a repo or a finding: show it, whatever is filtered.
    private func follow() {
        guard let t = watch.target, let all = data?.repos else { return }
        guard let r = all.first(where: { r in t.finding.map { id in ((r.codex?.findings ?? []) + (r.codex?.pending ?? []) + (r.codex?.settled ?? [])).contains { $0.id == id } } ?? (r.repo?.lowercased() == t.repo?.lowercased()) }) else { return }
        watch.target = nil
        tab = Tab.repos.rawValue; filterName = InfoText.Filter.all.rawValue; severity = ""; search = ""
        hiddenList = hidden.subtracting([r.id]).sorted().joined(separator: "\n")
        selected = r.id
    }

    private func loadDetails(_ id: String?) async {
        details = nil
        detailsFailed = false
        guard let id else { return }
        let d = try? await Tool.json(["check", "show", id], as: OverviewCheckDetails.self, timeout: 30)
        if !Task.isCancelled { details = d; detailsFailed = d == nil }
    }
}
