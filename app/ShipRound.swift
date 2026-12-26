// Deploy Center — the ship round (command palette, "Ship round"): every waiting project one after the other, one card
// each, riskiest first. L asks "Put this live now?" (DeployConfirmSheet, the same question as everywhere), P builds a
// preview, S puts the project off, N goes on. No key deploys by itself. The end lists what went live.

import SwiftUI

struct ShipRoundView: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var round = ShipRoundState(order: [])
    @State private var started = false
    @State private var asking: Item?
    @State private var confirmed = false

    private var all: [String: Item] { Dictionary(store.allItems.map { (Store.key($0), $0) }, uniquingKeysWith: { a, _ in a }) }
    private var item: Item? { round.current.flatMap { all[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Ship round", "Live-Runde")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if round.current != nil { Text(L("\(round.index + 1) of \(round.order.count)", "\(round.index + 1) von \(round.order.count)")).foregroundStyle(.secondary) }
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let i = item { card(i) }
                    else if round.current != nil {
                        Text(L("This project is no longer in the list.", "Dieses Projekt ist nicht mehr in der Liste."))
                        Button(L("Next (N)", "Nächstes (N)")) { round.pass(.next) }.keyboardShortcut("n", modifiers: [])
                    } else { summary }
                }
                .padding(32).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .frame(width: (NSScreen.main?.visibleFrame.width ?? 900) * 0.9, height: (NSScreen.main?.visibleFrame.height ?? 700) * 0.85)
        .onAppear {
            guard !started else { return }
            started = true
            round = ShipRoundState(order: ShipRoundState.ordered(store.allItems.filter { store.isWaiting($0) && $0.deployable && !$0.state.isActive }
                .map { (key: Store.key($0), score: RiskRank.score($0)) }))
        }
        .sheet(item: $asking, onDismiss: {
            // Only after the question's own "Go live". The store asks the rest as for any row (Touch ID, deploy window, typed name).
            guard confirmed else { return }
            confirmed = false
            if let i = item { store.deployOne(i, preview: false); round.pass(.deploy) }
        }) { i in
            DeployConfirmSheet(items: [i], platforms: true, costNote: store.costNote(for:), marks: store.confirmMarks,
                               onDeploy: { confirmed = true },
                               onPreview: canPreview(i) ? { preview(i) } : nil,
                               canPreview: { canPreview($0) }, atHead: true,
                               onLater: { store.deployLater($0); round.pass(.later) }, critical: { store.isCritical($0) })
        }
    }

    private func canPreview(_ i: Item) -> Bool { !store.observer && store.provider(i.platform)?.caps.preview == true }
    private func preview(_ i: Item) { store.deployOne(i, preview: true); round.pass(.preview) }

    @ViewBuilder private func card(_ i: Item) -> some View {
        Text(Demo.mask(i.name)).font(.system(size: 34, weight: .bold)).accessibilityAddTraits(.isHeader)
        Text(i.platform.rawValue + " · " + Row.waitingText(i)).foregroundStyle(.secondary)
        if i.risk?.isRed == true || SearchFilter.hasMigration(i) || RiskRank.isRisky(i) {
            Label(SearchFilter.hasMigration(i) ? L("Risk: changes the database", "Risiko: ändert die Datenbank")
                                               : L("Risk: look closely before it goes live", "Risiko: vor dem Live-Schalten genau ansehen"),
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
            Text(DeployConfirm.riskNote([i]).trimmingCharacters(in: .whitespacesAndNewlines)).font(.caption)
        }
        // Names and titles come from the repo: none of them in demo mode.
        if !Demo.on {
            if let prs = i.pendingList, !prs.isEmpty {
                ForEach(prs.prefix(5)) { p in Text("• \(p.title) (#\(p.n))") }
                if prs.count > 5 { Text(L("and \(prs.count - 5) more", "und \(prs.count - 5) weitere")).foregroundStyle(.secondary) }
            } else if let m = i.headMsg, !m.isEmpty { Text(m) }
        }
        HStack(spacing: 12) {
            Button(L("Go live … (L)", "Live schalten … (L)")) { asking = i }
                .keyboardShortcut("l", modifiers: []).buttonStyle(.borderedProminent)
                .disabled(store.observer || !i.deployable || i.state.isActive)
            Button(L("Later (S)", "Später (S)")) { round.pass(.later) }.keyboardShortcut("s", modifiers: [])
            Button(L("Preview (P)", "Vorschau (P)")) { preview(i) }.keyboardShortcut("p", modifiers: []).disabled(!canPreview(i))
            Button(L("Next (N)", "Nächstes (N)")) { round.pass(.next) }.keyboardShortcut("n", modifiers: [])
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var summary: some View {
        let asked = round.keys(.deploy).compactMap { all[$0] }
        Text(round.order.isEmpty ? L("Nothing is waiting.", "Nichts wartet.") : L("Round finished", "Runde beendet")).font(.title2.bold())
        if !asked.isEmpty {
            // What the row says now, not what was pressed: a refused or failed deploy is not "live".
            ForEach(asked, id: \.id) { i in
                switch i.state {
                case .done: Label(L("\(Demo.mask(i.name)) is live", "\(Demo.mask(i.name)) ist live"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
                case .queued, .starting, .running: Label(L("\(Demo.mask(i.name)) is still building", "\(Demo.mask(i.name)) baut noch"), systemImage: "clock")
                case .failed: Label(L("\(Demo.mask(i.name)) failed", "\(Demo.mask(i.name)) ist fehlgeschlagen"), systemImage: "xmark.octagon.fill").foregroundStyle(Color.warningText)
                case .idle, .skipped: Label(L("\(Demo.mask(i.name)) was not started", "\(Demo.mask(i.name)) wurde nicht gestartet"), systemImage: "circle")
                }
            }
        }
        line(L("Preview asked for", "Vorschau angefordert"), round.keys(.preview))
        line(L("Later", "Später"), round.keys(.later))
        line(L("Passed on", "Übersprungen"), round.keys(.next))
        Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
    }

    @ViewBuilder private func line(_ title: String, _ keys: [String]) -> some View {
        let names = keys.compactMap { all[$0].map { Demo.mask($0.name) } }
        if !names.isEmpty { Text(title + ": " + names.joined(separator: ", ")).foregroundStyle(.secondary) }
    }
}
