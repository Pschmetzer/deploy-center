// The supply chain of one project in its detail: read when the detail opens, only shown when there is something to say.

import SwiftUI

struct SupplySection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var attested: SupplyChain.Attested?

    var body: some View {
        // "2 critical, 1 secret open": counts only, never what an alert says.
        let security = store.alerts(of: project).flatMap(SupplyChain.line)
        Section {
            if let s = security {
                Label(s, systemImage: "exclamationmark.shield").font(.callout).foregroundStyle(Color.warningText)
            }
            if let a = attested {
                Label(SupplyChain.says(a), systemImage: a == .yes ? "checkmark.seal" : a == .no ? "seal" : "questionmark.circle")
                    .font(.callout)
            }
            if project.repo != nil, !project.foreignRepo {
                NavigationLink { RepoProtectionView(store: store, p: project) } label: {
                    Label(L("Repository protection", "Repository-Schutz"), systemImage: "lock.shield").font(.callout)
                }
            }
        } header: {
            if attested != nil || security != nil { Text(L("Supply chain", "Lieferkette")) }
        } footer: {
            if attested != nil {
                Text(L("Provenance is checked for the release files of the live commit.", "Der Herkunftsnachweis wird für die Release-Dateien des Live-Commits geprüft."))
            }
        }
        .task(id: project.key + (project.liveSha ?? "")) {
            attested = nil
            _ = await store.alerts(reading: project)
            attested = await store.attested(project)
        }
    }
}
