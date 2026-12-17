// Deploy Center — Suggestions in "Link … to a repo": your GitHub repos whose names look like the project's
// (`deploys repo-match <platform>:<name> --json`, lib/x-repo-match.sh). A click fills the field; nothing is linked until
// "Link" is pressed.

import SwiftUI

struct RepoMatchAnswer: Decodable, Equatable {
    struct Match: Decodable, Equatable { let repo: String; let score: Int }
    let name: String
    let matches: [Match]

    /// The suggested repos of the first project in the answer, best first. Pure.
    static func repos(_ data: Data) -> [String] {
        ((try? JSONDecoder().decode([RepoMatchAnswer].self, from: data))?.first?.matches ?? []).map(\.repo)
    }
}

struct RepoSuggestions: View {
    let item: Item
    let pick: (String) -> Void
    @State private var repos: [String] = []
    @State private var asked = false

    var body: some View {
        Group {
            if !repos.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Looks like one of yours:", "Sieht aus wie eins von deinen:")).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(repos, id: \.self) { r in
                            Button(Demo.on ? L("Repo", "Repo") : r) { pick(r) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .help(L("Put \(r) in the field", "\(r) ins Feld übernehmen"))
                        }
                    }
                }
            } else if !asked {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
        }
        .task(id: item.id) {
            let data = try? await Tool.run(["repo-match", "\(item.platform.cli):\(item.name)", "--json"], timeout: 60)
            repos = data.map(RepoMatchAnswer.repos) ?? []
            asked = true
        }
    }
}
