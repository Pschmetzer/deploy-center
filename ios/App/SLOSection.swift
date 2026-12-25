// Deploy Center for iPhone — The deploy goal of the Mac (`deploys slo`, sent in the phone feed): each project's share of
// deploys that worked and how much of its error budget the failures used. Only shown with a goal set on the Mac.

import SwiftUI

struct SLOSection: View {
    let slo: PhoneFeed.SLO
    let hideNames: Bool

    var body: some View {
        if let goal = slo.goalPercent, let rows = slo.rows, !rows.isEmpty {
            Section {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    let used = FeedWords.budgetUsed(goal: goal, deploys: r.deploys, failures: r.failures)
                    LabeledContent(hideNames ? L("Project \(i + 1)", "Projekt \(i + 1)") : (r.project ?? "–")) {
                        VStack(alignment: .trailing) {
                            Text(r.successPercent.map { String(format: "%g", $0) + " %" } ?? "–")
                                .foregroundStyle(r.met == false ? Color.errorText : Color.primary)
                            if let used {
                                Text(L("\(used) % of the budget used", "\(used) % des Budgets verbraucht")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(L("Deploy goal \(String(format: "%g", goal)) %", "Deploy-Ziel \(String(format: "%g", goal)) %"))
            } footer: {
                Text(L("Share of deploys that worked in the last \(slo.days ?? 30) days, from your Mac's journal. Not the uptime of the site.",
                       "Anteil der gelungenen Deploys der letzten \(slo.days ?? 30) Tage, aus dem Journal deines Macs. Nicht die Erreichbarkeit der Seite."))
            }
        }
    }
}
