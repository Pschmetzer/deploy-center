// Deploy Center for iPhone — Settings › Policy in force: the rules that count for a project, merged from the company's
// device management and deploy-center.json with their sources, and "What if I deploy it now?". Read only: it starts
// no build, asks for no Face ID and writes no audit entry. The words come from PolicyPreview.swift.

import SwiftUI

struct PolicyView: View {
    @ObservedObject var store: PhoneStore
    @State private var key = ""
    /// Each result with the project it was read for, so a switch never shows the other one's.
    @State private var inForce: (key: String, value: PolicyPreview.InForce)?
    @State private var answer: (key: String, value: PolicyPreview.Simulation)?
    @State private var asking = false

    private var projects: [PhoneProject] { store.projects.filter(\.deployable) }
    private var project: PhoneProject? { projects.first { $0.key == key } ?? projects.first }

    var body: some View {
        List {
            if let p = project {
                Section {
                    Picker(L("Project", "Projekt"), selection: Binding(get: { p.key }, set: { key = $0 })) {
                        ForEach(projects, id: \.key) { Text(verbatim: $0.shownName).tag($0.key) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    if store.demo { Text(L("Demo: the rules of a made-up company.", "Demo: die Regeln einer erfundenen Firma.")) }
                }
                simulation(p)
                rules(p)
            }
        }
        .overlay {
            if project == nil {
                ContentUnavailableView(L("No project to deploy", "Kein Projekt zum Deployen"), systemImage: "checklist",
                                       description: Text(L("The rules show here once the list holds a project this iPhone can deploy.",
                                                           "Die Regeln erscheinen, sobald die Liste ein Projekt enthält, das dieses iPhone deployen kann.")))
            }
        }
        .navigationTitle(L("Policy in force", "Geltende Regeln"))
        .task(id: project?.key) { await load() }
        .refreshable { answer = nil; await load() }
    }

    @ViewBuilder private func simulation(_ p: PhoneProject) -> some View {
        Section {
            Button {
                asking = true
                Task {
                    let value = await store.simulateDeploy(p)
                    answer = (p.key, value); asking = false
                    AccessibilityNotification.Announcement(headline(value)).post()
                }
            } label: {
                Label(L("What if I deploy \(p.shownName) now?", "Was wäre, wenn ich \(p.shownName) jetzt deploye?"), systemImage: "questionmark.circle")
            }
            .disabled(asking)
            if asking {
                ProgressView(L("Checking the rules …", "Regeln werden geprüft …"))
            } else if let a = answer, a.key == p.key {
                Label(headline(a.value), systemImage: a.value.wouldDeploy ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(a.value.wouldDeploy ? Color.successText : Color.errorText).font(.headline)
                ForEach(a.value.reasons, id: \.self) { Text(verbatim: $0).font(.callout) }
                if a.value.need > 0 {
                    Text(L("Approvals: \(a.value.have) of \(a.value.need)", "Freigaben: \(a.value.have) von \(a.value.need)")).font(.callout)
                }
                if a.value.wouldDeploy {
                    Text(L("A real deploy would still ask for Face ID or the code.", "Ein echter Deploy fragt noch nach Face ID oder dem Code.")).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(L("Only reads. Nothing is started and nothing goes to the audit log. The answer is for this moment.",
                   "Liest nur. Es wird nichts gestartet und nichts ins Audit-Log geschrieben. Die Antwort gilt für diesen Moment."))
        }
    }

    private func headline(_ s: PolicyPreview.Simulation) -> String {
        s.wouldDeploy ? L("The rules allow it", "Die Regeln erlauben es") : L("It would be refused", "Es würde abgelehnt")
    }

    @ViewBuilder private func rules(_ p: PhoneProject) -> some View {
        if let f = inForce, f.key == p.key {
            Section(L("In force", "Gültig")) {
                if let note = f.value.note { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText) }
                ForEach(f.value.lines, id: \.self) { Text(verbatim: $0).font(.callout).textSelection(.enabled) }
            }
            if !f.value.drift.isEmpty {
                Section(L("Stricter than the team file", "Strenger als die Teamdatei")) {
                    ForEach(f.value.drift, id: \.self) { Text(verbatim: $0).font(.callout) }
                }
            }
            Section {
                ShareLink(item: PolicyPreview.shareText(f.value, shown: p.shownName)) {
                    Label(L("Send to your IT", "An die IT senden"), systemImage: "square.and.arrow.up")
                }
                .disabled(!ManagedConfig.current.shareSheet(user: true))
            }
        } else {
            Section { ProgressView(L("Reading the rules …", "Regeln werden gelesen …")) }
        }
    }

    private func load() async {
        guard let p = project else { return }
        let input = await store.policyInput(p)
        guard !Task.isCancelled else { return }
        inForce = (p.key, PolicyPreview.inForce(input, shown: p.shownName))
    }
}
