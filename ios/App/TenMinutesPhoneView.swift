// Deploy Center for iPhone — "I have 10 minutes": one card, one action, then the next one (shared/TenMinutes.swift
// ranks them). The iPhone knows the red builds and the waiting projects; a deploy asks the usual question.

import SwiftUI

struct TenMinutesPhoneView: View {
    let projects: [PhoneProject]
    let open: (String) -> Void
    let deploy: (PhoneProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var done: Set<String> = []

    private var cards: [TenCard] {
        projects.filter { $0.failed || $0.waits }.map {
            TenCard(kind: $0.failed ? .broken : .deploy, key: $0.key, title: $0.shownName,
                    waited: Double($0.pendingCommits ?? 0))
        }
    }

    var body: some View {
        let left = TenCard.ranked(cards, done: done)
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if let c = left.first, let p = projects.first(where: { $0.key == c.key }) {
                    Text(L("\(left.count) left", "Noch \(left.count)")).font(.caption).foregroundStyle(.secondary)
                    Text(c.kind == .broken ? L("A build is red", "Ein Build ist rot") : L("Waits to go live", "Wartet aufs Live-Schalten"))
                        .font(.headline).foregroundStyle(.secondary)
                    Text(c.title).font(.largeTitle.bold())
                    Button {
                        if c.kind == .broken { open(c.key) } else { deploy(p) }
                        dismiss()
                    } label: {
                        Text(c.kind == .broken ? L("Open the project", "Projekt öffnen") : L("Review and go live …", "Ansehen und live schalten …"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { done.insert(c.id) } label: { Text(L("Next", "Weiter")).frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                } else {
                    Text(L("Nothing more to do.", "Nichts mehr zu tun.")).font(.title2.bold())
                }
                Spacer()
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .navigationTitle(L("10 minutes", "10 Minuten"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
        }
    }
}
