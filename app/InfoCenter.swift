// Deploy Center — Info Center: per repo what the checks found (Codex, OSV-Scanner, gitleaks, Semgrep) and which fix
// pull requests followed. All the joining is in `deploys overview --json` (lib/x-overview.sh); this window only shows
// it and reads again every five minutes. The only thing it starts is the "Fix all" bar (CodexFixAll.swift).

import SwiftUI

/// `deploys overview --json`. Every field is optional, so an older or newer script still decodes.
struct Overview: Decodable, Sendable {
    struct Codex: Decodable, Sendable { let at: String?; let findings: [CodexScanResult.Finding]?; let error: String? }
    struct Check: Decodable, Sendable { let id: String?; let at: Double?; let osv: Int?; let gitleaks: Int?; let semgrep: Int?; let tools: [String: String]? }
    struct Nightly: Decodable, Sendable { let at: Double?; let newFindings: Int?; let newLeaks: Int?; let note: String? }
    struct PR: Decodable, Sendable {
        let number: Int?; let title: String?; let state: String?; let url: String?
        let createdAt: String?; let mergedAt: String?; let changedFiles: Int?; let additions: Int?; let deletions: Int?
    }
    struct Repo: Decodable, Sendable, Identifiable {
        let repo: String?; let name: String?; let codex: Codex?; let check: Check?; let nightly: Nightly?; let prs: [PR]?
        var id: String { repo ?? "local:\(name ?? "?")" }
        func codexCount(_ severity: String) -> Int { (codex?.findings ?? []).filter { $0.severity == severity }.count }
        /// Something a person should look at: a high Codex finding, a new secret or a new finding of the nightly check.
        var urgent: Bool { codexCount("high") > 0 || (nightly?.newLeaks ?? 0) > 0 || (nightly?.newFindings ?? 0) > 0 }
    }
    let at: String?
    let repos: [Repo]?

    /// Repos that match the search, all of them or only the urgent ones.
    static func filtered(_ repos: [Repo], search: String, urgentOnly: Bool) -> [Repo] {
        repos.filter { r in
            (!urgentOnly || r.urgent) && (search.isEmpty || (r.repo ?? r.name ?? "").localizedCaseInsensitiveContains(search))
        }
    }
}

/// `deploys check show <id>`: the parts the Info Center lists. No secret values are ever in it.
struct OverviewCheckDetails: Decodable, Sendable {
    struct Leak: Decodable, Sendable { let rule: String?; let file: String?; let line: Int? }
    struct Code: Decodable, Sendable { let rule: String?; let file: String?; let line: Int?; let severity: String?; let message: String? }
    struct Package: Decodable, Sendable { let package: String?; let version: String?; let file: String? }
    struct Leaks: Decodable, Sendable { let items: [Leak]? }
    struct CodePart: Decodable, Sendable { let items: [Code]?; let secrets: [Leak]? }
    struct Packages: Decodable, Sendable { let items: [Package]? }
    let gitleaks: Leaks?
    let semgrep: CodePart?
    let osv: Packages?
}

struct InfoCenterView: View {
    @State private var data: Overview?
    @State private var selected: String?
    @State private var search = ""
    @State private var urgentOnly = false
    /// Only repos with a Codex finding of this severity; "" is all.
    @State private var severity = ""
    @State private var loading = false
    @State private var failed: String?
    @State private var details: OverviewCheckDetails?

    private var repos: [Overview.Repo] {
        Overview.filtered(data?.repos ?? [], search: search, urgentOnly: urgentOnly)
            .filter { severity.isEmpty || $0.codexCount(severity) > 0 }
    }
    private var current: Overview.Repo? { (data?.repos ?? []).first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            summary.padding(10)
            CodexFixAllBar(open: (data?.repos ?? []).reduce(0) { $0 + ($1.codex?.findings?.count ?? 0) }) { await reload() }
                .padding([.horizontal, .bottom], 10)
            Divider()
            HSplitView {
                List(repos, selection: $selected) { row($0) }
                    .frame(minWidth: 380, idealWidth: 440)
                detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .searchable(text: $search, prompt: Text(L("Repo", "Repo")))
        .task {
            var first = true
            while !Task.isCancelled {
                if first || NSApp.isActive { await reload() }
                first = false
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
            }
        }
        .task(id: current?.check?.id) { await loadDetails(current?.check?.id) }
    }

    private var summary: some View {
        let all = data?.repos ?? []
        let findings = all.reduce(0) { $0 + ($1.codex?.findings?.count ?? 0) }
        let high = all.reduce(0) { $0 + $1.codexCount("high") }
        let secrets = all.reduce(0) { $0 + ($1.check?.gitleaks ?? 0) }
        let fresh = all.reduce(0) { $0 + ($1.nightly?.newLeaks ?? 0) }
        let prs = all.flatMap { $0.prs ?? [] }
        let merged = prs.filter { $0.state == "MERGED" }.count
        let open = prs.filter { $0.state == "OPEN" }.count
        return HStack(spacing: 18) {
            figure("\(all.count)", L("repos", "Repos"))
            figure("\(findings)", L("Codex findings, \(high) high", "Codex-Funde, \(high) hoch"), warn: high > 0)
            figure("\(secrets)", L("secret hits, \(fresh) new", "Secret-Treffer, \(fresh) neu"), warn: fresh > 0)
            figure("\(merged)", L("fix PRs merged, \(open) open", "Fix-PRs gemergt, \(open) offen"))
            Spacer()
            Toggle(L("Urgent only", "Nur Dringendes"), isOn: $urgentOnly)
            Picker(L("Severity", "Schweregrad"), selection: $severity) {
                Text(L("All", "Alle")).tag("")
                ForEach(["high", "medium", "low"], id: \.self) { s in Text(CodexScanText.severity(s)).tag(s) }
            }.fixedSize()
            Menu(L("Export", "Export")) {
                Button(L("Copy as Markdown", "Als Markdown kopieren")) { Pasteboard.copy(export(csv: false)) }
                Button(L("Copy as CSV", "Als CSV kopieren")) { Pasteboard.copy(export(csv: true)) }
            }.fixedSize().disabled(repos.isEmpty)
            if loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            Button(L("Reload", "Neu laden")) { Task { await reload() } }.disabled(loading)
        }
    }

    /// The shown repos and their Codex findings. In demo mode names are stand-ins and the findings stay out.
    private func export(csv: Bool) -> String {
        // A cell a spreadsheet would read as a formula starts with ' instead.
        func q(_ s: String) -> String {
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var out = [csv ? "repo,severity,file,line,title" : "| repo | severity | file | line | title |\n| --- | --- | --- | --- | --- |"]
        for r in repos {
            let name = Demo.mask(r.repo ?? r.name ?? "?")
            let findings = Demo.on ? [] : (r.codex?.findings ?? []).filter { severity.isEmpty || $0.severity == severity }
            var rows: [[String]] = findings.map { f in [name, "\(f.severity ?? "?")", f.file ?? "?", "\(f.line ?? 0)", LogTools.maskSecrets(f.title ?? "")] }
            if rows.isEmpty { rows = [[name, "", "", "", ""]] }
            for row in rows {
                out.append(csv ? row.map(q).joined(separator: ",")
                               : "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |")
            }
        }
        return out.joined(separator: "\n")
    }

    private func figure(_ value: String, _ label: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(warn ? Color.dangerText : Color.primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func count(_ n: Int?, _ tool: String, _ r: Overview.Repo) -> String {
        if r.check?.tools?[tool] == "error" { return L("error", "Fehler") }
        return n.map(String.init) ?? "–"
    }

    private func row(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Demo.mask(r.repo ?? r.name ?? "?")).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                if r.urgent { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.dangerText).accessibilityLabel(L("urgent", "dringend")) }
            }
            Text([
                "Codex " + (r.codex?.at == nil ? "–" : "\(r.codex?.findings?.count ?? 0) (\(r.codexCount("high")) " + L("high", "hoch") + ")"),
                L("secrets", "Secrets") + " " + count(r.check?.gitleaks, "gitleaks", r),
                "Semgrep " + count(r.check?.semgrep, "semgrep", r),
                "OSV " + count(r.check?.osv, "osv", r),
                "PRs " + (r.prs.map { String($0.count) } ?? "–"),
            ].joined(separator: " · "))
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private var detail: some View {
        if let failed, data == nil {
            Text(failed).foregroundStyle(Color.dangerText).textSelection(.enabled).padding()
        } else if let r = current {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(Demo.mask(r.repo ?? r.name ?? "?")).font(.title3.weight(.semibold))
                    if r.repo == nil {
                        Text(L("The checkout has no GitHub origin.", "Der Checkout hat kein GitHub-origin.")).foregroundStyle(Color.warningText)
                    }
                    changes(r)
                    codex(r)
                    check(r)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        } else if data == nil, let failed {
            Text(failed).foregroundStyle(Color.dangerText).padding()
        } else if data == nil {
            // The first read joins all repos and takes about half a minute; say so instead of an empty window.
            VStack(spacing: 8) {
                ProgressView().accessibilityLabel(L("Loading", "Lädt"))
                Text(L("Reading all repos – takes about 30 seconds …", "Lese alle Repos – dauert etwa 30 Sekunden …")).foregroundStyle(.secondary)
            }
        } else {
            Text(L("Pick a repo.", "Ein Repo auswählen.")).foregroundStyle(.secondary)
        }
    }

    private func heading(_ text: String) -> some View { Text(text).font(.headline) }

    private func changes(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            heading(L("Changed", "Geändert"))
            if let note = r.nightly?.note { Text(Demo.on ? L("note hidden", "Hinweis ausgeblendet") : note).font(.caption).foregroundStyle(Color.warningText) }
            if r.prs == nil {
                Text(L("Pull requests could not be read (gh).", "Pull Requests nicht lesbar (gh).")).font(.caption).foregroundStyle(.secondary)
            } else if r.prs?.isEmpty == true {
                Text(L("No fix pull request yet.", "Noch kein Fix-Pull-Request.")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(r.prs ?? [], id: \.number) { pr in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(state(pr.state)).font(.caption.weight(.semibold)).foregroundStyle(pr.state == "MERGED" ? Color.good : Color.secondary)
                    if !Demo.on, let u = pr.url.flatMap(URL.init(string:)), u.scheme == "https" {
                        Link("#\(pr.number ?? 0) \(pr.title ?? "")", destination: u).font(.callout)
                    } else {
                        Text("#\(pr.number ?? 0)").font(.callout)
                    }
                    Spacer()
                    Text("\((pr.mergedAt ?? pr.createdAt ?? "").prefix(10)) · \(pr.changedFiles ?? 0) " + L("files", "Dateien") + " · +\(pr.additions ?? 0) −\(pr.deletions ?? 0)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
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
        let findings = (r.codex?.findings ?? []).sorted { CodexScanText.rank($0.severity) < CodexScanText.rank($1.severity) }
        return VStack(alignment: .leading, spacing: 6) {
            heading("Codex (\(findings.count))")
            if let e = r.codex?.error { Text(Demo.on ? L("The last scan failed.", "Die letzte Prüfung ist gescheitert.") : e).font(.caption).foregroundStyle(Color.warningText).lineLimit(3) }
            if r.codex?.at == nil { Text(L("Not scanned yet.", "Noch nicht geprüft.")).font(.caption).foregroundStyle(.secondary) }
            if !Demo.on {
                ForEach(Array(findings.enumerated()), id: \.offset) { _, f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("[\(CodexScanText.severity(f.severity))] \(f.file ?? "?"):\(f.line ?? 0)  \(f.title ?? "")")
                            .font(.callout).foregroundStyle(f.severity == "high" ? Color.dangerText : Color.primary)
                        Text(f.detail ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private func check(_ r: Overview.Repo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            heading("gitleaks · Semgrep · OSV")
            if r.check == nil {
                Text(L("Not checked yet.", "Noch nicht geprüft.")).font(.caption).foregroundStyle(.secondary)
            } else if let d = details, !Demo.on {
                let leaks = (d.gitleaks?.items ?? []) + (d.semgrep?.secrets ?? [])
                lines(L("Secrets", "Secrets"), leaks.map { "\($0.rule ?? "?") – \($0.file ?? "?"):\($0.line ?? 0)" })
                lines("Semgrep", (d.semgrep?.items ?? []).map { "[\($0.severity ?? "?")] \($0.file ?? "?"):\($0.line ?? 0)  \($0.rule ?? "")" })
                lines("OSV", (d.osv?.items ?? []).map { "\($0.package ?? "?") \($0.version ?? "") – \($0.file ?? "")" })
            }
        }
    }

    /// The first 100 of a list; the rest only as a number (`deploys check show` has all of them).
    @ViewBuilder private func lines(_ title: String, _ all: [String]) -> some View {
        if !all.isEmpty {
            DisclosureGroup("\(title) (\(all.count))") {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(all.prefix(100).enumerated()), id: \.offset) { _, l in Text(l).font(.caption.monospaced()) }
                    if all.count > 100 { Text(L("and \(all.count - 100) more", "und \(all.count - 100) weitere")).font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            data = try await Tool.json(["overview", "--json"], as: Overview.self, timeout: 120)
            failed = nil
            if selected == nil { selected = data?.repos?.first?.id }
        } catch {
            failed = error.localizedDescription
        }
    }

    private func loadDetails(_ id: String?) async {
        details = nil
        guard let id else { return }
        let d = try? await Tool.json(["check", "show", id], as: OverviewCheckDetails.self, timeout: 30)
        if !Task.isCancelled { details = d }
    }
}
