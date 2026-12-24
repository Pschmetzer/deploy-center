// Deploy Center — Companion check (`deploys companion-sync`, lib/x-companion-sync.sh): pull requests of a main repo that have
// neither a companion pull request nor a "Companion" section in their description. Pairs come from the config on this Mac.
// Only a display: nothing is changed.

import SwiftUI
import AppKit

struct CompanionMissing: Decodable, Equatable, Identifiable {
    let repo: String
    let number: Int
    let title: String
    let url: String
    let state: String
    var id: String { "\(repo)#\(number)" }
}

enum CompanionSync {
    /// The list `deploys companion-sync --json` prints; nil for anything else (also the "nothing configured" text). Pure.
    static func parse(_ data: Data?) -> [CompanionMissing]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([CompanionMissing].self, from: data)
    }

    /// The headline after a check. Pure.
    static func summary(_ n: Int) -> String {
        switch n {
        case 0: return L("Every pull request has its companion or a section for it.", "Jeder Pull Request hat sein Gegenstück oder einen Abschnitt dafür.")
        case 1: return L("1 pull request has no companion.", "1 Pull Request hat kein Gegenstück.")
        default: return L("\(n) pull requests have no companion.", "\(n) Pull Requests haben kein Gegenstück.")
        }
    }
}

struct CompanionSyncCard: View {
    @State private var list: [CompanionMissing]?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Companion pull requests", "Gegenstück-Pull-Requests")) {
            HStack {
                Text(list.map { CompanionSync.summary($0.count) }
                     ?? L("Pull requests without a companion pull request or a section in the description. Repos: companion-sync.json in the config folder.",
                          "Pull Requests ohne Gegenstück oder Abschnitt in der Beschreibung. Repos: companion-sync.json im Konfigurationsordner."))
                    .font(.callout).foregroundStyle(list == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Nothing to show: not configured, or gh does not answer. In the terminal: deploys companion-sync", "Nichts zu zeigen: nicht eingerichtet, oder gh antwortet nicht. Im Terminal: deploys companion-sync"), why: why) { await check() }
            }
            ForEach(list ?? []) { m in
                HStack {
                    Text("\(Demo.mask(m.repo))#\(m.number) \(Demo.mask(m.title))").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let url = URL(string: m.url), !Demo.on { Button(L("Open", "Öffnen")) { NSWorkspace.shared.open(url) }.controlSize(.small) }
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["companion-sync", "--json"], timeout: 120)
        let parsed = CompanionSync.parse(a.data)
        list = parsed; failed = parsed == nil ? a.why : nil; checking = false
    }
}
