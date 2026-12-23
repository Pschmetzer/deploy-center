// Deploy Center for iPhone — Are the tags on the newest commit signed? Read only, from GitHub (SupplyChain.TagCheck).

import SwiftUI

struct TagSection: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    private enum Read: Equatable { case loading, unknown, done(SupplyChain.TagCheck) }
    @State private var read = Read.loading

    var body: some View {
        // A repository without any tag has nothing to say here.
        if read != .done(.noTags) {
            Section(L("Tags on the newest commit", "Tags am neuesten Commit")) {
                switch read {
                case .loading:
                    ProgressView(L("Reading tags …", "Tags werden gelesen …"))
                        .task { read = await store.tagCheck(project).map(Read.done) ?? .unknown }
                case .unknown:
                    note(store.token(.github) == nil ? L("Not known without a GitHub token.", "Ohne GitHub-Token unbekannt.")
                                                     : L("The tags could not be read.", "Die Tags ließen sich nicht lesen."))
                    Button(L("Try again", "Erneut versuchen")) { read = .loading }
                case .done(.noneOnCommit(let partial)):
                    note(partial ? L("No tag among the first 100 of the repository.", "Kein Tag unter den ersten 100 des Repositories.")
                                 : L("The newest commit has no tag.", "Der neueste Commit hat kein Tag."))
                case .done(.tags(let tags)):
                    ForEach(tags, id: \.name) { row($0) }
                case .done(.noTags):
                    EmptyView()
                }
            }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }

    private func row(_ t: SupplyChain.Tag) -> some View {
        // A tag name can carry the project's name.
        let name = NameMask.on ? PullOrder.masked(t.name, name: project.name, alias: project.shownName) : t.name
        let signed = t.signature == .signed
        return Label {
            Text(SupplyChain.says(t, shown: name)).font(.callout)
        } icon: {
            // The words say it; the symbol is for the eye only.
            Image(systemName: signed ? "checkmark.seal" : t.signature == .unknown ? "questionmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(signed ? Color.successText : t.signature == .unknown ? Color.secondary : Color.warningText)
                .accessibilityHidden(true)
        }
    }
}
