// Deploy Center — Scanning alerts (`deploys scan-alerts`, lib/x-scan-alerts.sh): the open secret-scanning and
// code-scanning alerts of each project's repo. A card in Settings → Platforms; it reads through the CLI (gh) on a
// click. The secret itself never reaches the app: the CLI keeps only its type, date and validity.

import SwiftUI

struct ScanAlertsReport: Decodable, Equatable {
    struct Secret: Decodable, Equatable { let number: Int; let type: String; let validity: String; let ageDays: Int?; let url: String? }
    struct Code: Decodable, Equatable { let number: Int; let rule: String; let severity: String; let path: String? }
    struct Repo: Decodable, Equatable {
        let repo: String
        let secrets: [Secret]
        let code: [Code]
        let high: Int
    }
    let repos: [Repo]
    let secrets: Int
    let active: Int
    let code: Int
    let high: Int
    let secretsOff: [String]
    let codeOff: [String]
    /// Repos where at least one of the two kinds could be read.
    var readable: Int? = nil

    /// What `deploys scan-alerts --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> ScanAlertsReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ScanAlertsReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        let n = Set(secretsOff + codeOff).count
        let off = n == 0 ? nil : n == 1 ? L("1 repo: scanning off or not readable.", "1 Repo: Scanning aus oder nicht lesbar.")
                                        : L("\(n) repos: scanning off or not readable.", "\(n) Repos: Scanning aus oder nicht lesbar.")
        if secrets + code == 0 {
            guard let off else { return L("No open secret-scanning or code-scanning alert.", "Keine offene Secret- oder Code-Scanning-Warnung.") }
            // Not one repo could be read: no word about alerts at all.
            return readable == 0 ? off : L("No open alert where it could be read.", "Keine offene Warnung, soweit lesbar.") + " " + off
        }
        var parts: [String] = []
        if secrets > 0 {
            parts.append(secrets == 1 ? L("1 leaked secret", "1 geleaktes Secret") : L("\(secrets) leaked secrets", "\(secrets) geleakte Secrets"))
        }
        if code > 0 {
            parts.append(code == 1 ? L("1 code alert", "1 Code-Warnung") : L("\(code) code alerts", "\(code) Code-Warnungen"))
        }
        let head = parts.joined(separator: ", ") + (high > 0 ? L(" (\(high) critical or high)", " (\(high) kritisch oder hoch)") : "") + "."
        return off.map { head + " " + $0 } ?? head
    }

    /// One repo, one line: "Stripe API Key (still valid) · 1 high, 1 note". Pure.
    static func line(_ r: Repo) -> String {
        var parts = r.secrets.map { s in s.type + (s.validity == "active" ? L(" (still valid)", " (noch gültig)") : "") }
        let counts = Dictionary(grouping: r.code, by: \.severity).mapValues(\.count)
        let order = ["critical", "high", "error", "medium", "warning", "low", "note"]
        let code = order.compactMap { k in counts[k].map { "\($0) \(k)" } }
        if !code.isEmpty { parts.append(code.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    static func url(_ repo: String) -> URL? { GitHost(repo: repo) == .github ? URL(string: GitHost.web(repo) + "/security") : nil }
}

struct ScanAlertsCard: View {
    @State private var report: ScanAlertsReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Scanning alerts", "Scanning-Warnungen")) {
            HStack {
                Text(report?.summary ?? L("Open secret-scanning and code-scanning alerts of each project's repo (read with gh; secrets stay hidden).",
                                          "Offene Secret- und Code-Scanning-Warnungen im Repo jedes Projekts (per gh gelesen; Secrets bleiben verborgen)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the alerts. In the terminal: deploys scan-alerts", "Die Warnungen ließen sich nicht lesen. Im Terminal: deploys scan-alerts"), why: why) { await check() }
            }
            if let r = report, !r.secretsOff.isEmpty { off(L("Secret scanning off or not readable: ", "Secret-Scanning aus oder nicht lesbar: "), r.secretsOff) }
            if let r = report, !r.codeOff.isEmpty { off(L("Code scanning off or not readable: ", "Code-Scanning aus oder nicht lesbar: "), r.codeOff) }
            ForEach(report?.repos ?? [], id: \.repo) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(r.repo)).font(.callout)
                        Text(ScanAlertsReport.line(r)).font(.caption)
                            .foregroundStyle(!r.secrets.isEmpty || r.high > 0 ? Color.warningText : Color.secondary)
                    }
                    Spacer()
                    if let u = ScanAlertsReport.url(r.repo), !Demo.on { Link(L("Open", "Öffnen"), destination: u).font(.caption) }
                }
                .accessibilityElement(children: .combine)
            }
            if (report?.secrets ?? 0) > 0 {
                Text(L("Revoke a leaked secret at its provider first; removing it from the code is not enough.",
                       "Ein geleaktes Secret zuerst beim Anbieter widerrufen; es aus dem Code zu löschen reicht nicht."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func off(_ label: String, _ repos: [String]) -> some View {
        Text(label + repos.map { Demo.mask($0) }.joined(separator: ", ")).font(.caption).foregroundStyle(Color.warningText)
    }

    private func check() async {
        checking = true; failed = nil
        // --exit-zero: an open alert is an answer here, not a failure.
        let a = await Tool.answer(["scan-alerts", "--json", "--exit-zero"], timeout: 240)
        let r = ScanAlertsReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
