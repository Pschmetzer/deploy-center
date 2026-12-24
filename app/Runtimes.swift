// Deploy Center — Runtimes (`deploys runtimes`, lib/x-runtimes.sh): the Node and Python version each project's repo
// pins, and when its support ends, ended first. In Settings → Platforms; "Check" runs the read (gh, the repo files).

import SwiftUI

struct RuntimesReport: Decodable, Equatable {
    struct Row: Decodable, Equatable {
        let platform: String
        let name: String
        let repo: String
        let runtime: String?
        let version: String?
        let spec: String?
        let source: String?
        let eol: String?
        let daysLeft: Int?
        let state: String
    }
    let warnDays: Int
    let projects: [Row]
    let problems: Int
    let noRepo: Int
    /// Repos gh could not read; their projects are not in `projects`. An older CLI has none.
    var unreadable: [String]? = nil

    /// What `deploys runtimes --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> RuntimesReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(RuntimesReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        let n = unreadable?.count ?? 0
        let missed = n == 0 ? nil : n == 1 ? L("1 repo could not be read.", "1 Repo ließ sich nicht lesen.")
                                           : L("\(n) repos could not be read.", "\(n) Repos ließen sich nicht lesen.")
        if projects.isEmpty { return missed ?? L("No project with a GitHub repo.", "Kein Projekt mit GitHub-Repo.") }
        let head: String
        switch problems {
        case 0: head = missed == nil ? L("Every pinned version is supported for \(warnDays) days or more.",
                                         "Jede festgelegte Version wird noch mindestens \(warnDays) Tage unterstützt.")
                                     : L("Every version that could be read is supported for \(warnDays) days or more.",
                                         "Jede lesbare Version wird noch mindestens \(warnDays) Tage unterstützt.")
        case 1: head = L("1 runtime is out of support or soon will be.", "1 Laufzeit wird nicht mehr oder bald nicht mehr unterstützt.")
        default: head = L("\(problems) runtimes are out of support or soon will be.",
                          "\(problems) Laufzeiten werden nicht mehr oder bald nicht mehr unterstützt.")
        }
        return missed.map { head + " " + $0 } ?? head
    }

    /// The rows worth showing: ended and soon. Pure.
    var shown: [Row] { projects.filter { $0.state == "ended" || $0.state == "warn" } }

    /// "Node 20 – support ended 214 days ago (2026-04-30)". Pure.
    static func line(_ r: Row) -> String {
        let name = r.runtime == "python" ? "Python" : "Node"
        let v = "\(name) \(r.version ?? "?")"
        guard let n = r.daysLeft, let eol = r.eol else { return v }
        let days = L(plural(abs(n), "day", "days"), plural(abs(n), "Tag", "Tagen"))
        if n == 0 { return v + " – " + L("support ends today (\(eol))", "Support endet heute (\(eol))") }
        return v + " – " + (n < 0 ? L("support ended " + days + " ago (\(eol))", "Support seit " + days + " beendet (\(eol))")
                                  : L("support ends in " + days + " (\(eol))", "Support endet in " + days + " (\(eol))"))
    }
}

struct RuntimesCard: View {
    @State private var report: RuntimesReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Runtimes", "Laufzeiten")) {
            HStack {
                Text(report?.summary ?? L("Which Node and Python version each repo pins, and when its support ends (reads the repos with gh).",
                                          "Welche Node- und Python-Version jedes Repo festlegt und wann ihr Support endet (liest die Repos mit gh)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the runtimes. In the terminal: deploys runtimes", "Die Laufzeiten ließen sich nicht lesen. Im Terminal: deploys runtimes"), why: why) { await check() }
            }
            if let u = report?.unreadable, !u.isEmpty {
                Text(L("Not readable: ", "Nicht lesbar: ") + u.map { Demo.mask($0) }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(report?.shown ?? [], id: \.key) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask("\(r.platform):\(r.name)")).font(.callout)
                    Text(RuntimesReport.line(r) + (r.source.map { " · \($0)" } ?? "")).font(.caption)
                        .foregroundStyle(Color.warningText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        checking = true; failed = nil
        // --exit-zero: "one has ended" is an answer here, not a failure.
        let a = await Tool.answer(["runtimes", "--json", "--exit-zero"], timeout: 180)
        let r = RuntimesReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}

extension RuntimesReport.Row {
    var key: String { "\(platform):\(name):\(runtime ?? "-")" }
}
