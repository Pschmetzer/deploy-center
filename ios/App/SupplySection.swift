// The supply chain of one project in its detail: read when the detail opens, only shown when there is something to say.

import SwiftUI

struct SupplySection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var attested: SupplyChain.Attested?

    var body: some View {
        Section {
            if let a = attested {
                Label(SupplyChain.says(a), systemImage: a == .yes ? "checkmark.seal" : a == .no ? "seal" : "questionmark.circle")
                    .font(.callout)
            }
        } header: {
            if attested != nil { Text(L("Supply chain", "Lieferkette")) }
        } footer: {
            if attested != nil {
                Text(L("Provenance is checked for the release files of the live commit.", "Der Herkunftsnachweis wird für die Release-Dateien des Live-Commits geprüft."))
            }
        }
        .task(id: project.key + (project.liveSha ?? "")) {
            attested = nil
            attested = await store.attested(project)
        }
    }
}
