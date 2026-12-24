// Deploy Center — Old environment variables (`deploys env-age`, lib/x-env-age.sh): names of variables not changed for
// 180 days, per project, as a reminder to rotate keys. In Settings → Platforms; "Check" runs the read. Names and
// dates only: no value ever reaches the app.

import SwiftUI

struct EnvAgeReport: Decodable, Equatable {
    struct Var: Decodable, Equatable { let key: String; let targets: [String]; let days: Int? }
    struct Project: Decodable, Equatable { let project: String; let platform: String; let total: Int; let old: Int; let vars: [Var]; var changed: [String]? }
    let days: Int
    let projects: [Project]

    /// What `deploys env-age --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> EnvAgeReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(EnvAgeReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        let late = projects.reduce(0) { $0 + ($1.changed?.count ?? 0) }
        let after = late == 0 ? "" : " " + L("\(late) changed since the live deploy.", "\(late) seit dem Live-Deploy geändert.")
        return age + after
    }

    private var age: String {
        let n = projects.reduce(0) { $0 + $1.old }
        switch n {
        case 0: return L("No variable is older than \(days) days.", "Keine Variable ist älter als \(days) Tage.")
        case 1: return L("1 variable unchanged for \(days) days or more.", "1 Variable seit \(days) Tagen oder länger unverändert.")
        default: return L("\(n) variables unchanged for \(days) days or more.", "\(n) Variablen seit \(days) Tagen oder länger unverändert.")
        }
    }

    /// One line per variable: "STRIPE_KEY – 462 days (production)". Pure.
    static func line(_ v: Var) -> String {
        let age = v.days.map { L("\($0) days", "\($0) Tage") } ?? L("age unknown", "Alter unbekannt")
        return "\(v.key) – \(age)" + (v.targets.isEmpty ? "" : " (\(v.targets.joined(separator: ", ")))")
    }
}

struct EnvAgeCard: View {
    @State private var report: EnvAgeReport?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Keys to rotate", "Schlüssel zum Erneuern")) {
            HStack {
                Text(report?.summary ?? L("Environment variables not changed for 180 days (names only, never a value).",
                                          "Umgebungsvariablen, die 180 Tage nicht geändert wurden (nur Namen, nie ein Wert)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the variables. In the terminal: deploys env-age", "Die Variablen ließen sich nicht lesen. Im Terminal: deploys env-age"), why: why) { await check() }
            }
            ForEach(report?.projects ?? [], id: \.project) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Demo.mask(p.project)) (\(p.platform)) – " + L("\(p.old) of \(p.total)", "\(p.old) von \(p.total)")).font(.callout.weight(.semibold))
                    if let c = p.changed, !c.isEmpty {
                        Text(L("Changed since the live deploy: ", "Seit dem Live-Deploy geändert: ") + c.joined(separator: ", "))
                            .font(.caption).foregroundStyle(Color.warningText)
                    }
                    ForEach(p.vars, id: \.key) { v in Text(EnvAgeReport.line(v)).font(.caption.monospaced()).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
            }
            if let r = report, !r.projects.isEmpty {
                Text(L("Rotate a key at its source, then set the new value on the host. Nothing is changed from here.",
                       "Erneuere einen Schlüssel an seiner Quelle und setze den neuen Wert beim Host. Hier wird nichts geändert."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["env-age", "--json"], timeout: 180)
        let r = EnvAgeReport.parse(a.data)
        report = r; failed = r == nil ? a.why : nil; checking = false
    }
}
