// The selection sheet: several projects at once (IDEEN-74 ui 308–336).

import SwiftUI

/// Several projects at once: pin, hide or deploy. Deploying asks once, as "Deploy all" does.
/// The system's own multiple selection (edit mode): two-finger swipe, ⇧-click on the iPad, VoiceOver's "selected".
struct SelectProjectsView: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let deploy: ([PhoneProject]) -> Void
    /// Told to the list after the sheet: the toast text and its undo.
    var feedback: (String, @escaping () -> Void) -> Void = { _, _ in }
    @State private var chosen: Set<String> = []
    @State private var query = ""
    @State private var confirmCancel = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let plan = SelectionPlan(store.projects.filter { chosen.contains($0.key) }, canDeploy: { asks.canDeploy($0, store) },
                                 reason: { $0.deployBlocked(running: store.running[$0.key] != nil, offline: store.offline) })
        let pins = Pins.all()
        let hidden = Snooze.active()
        let search = ListSearch(query)
        let labels = Tenants.labels()
        let shown = store.projects.filter {
            let client = store.client($0, labels: labels)
            return !store.clientLocked(client, search) && search.matches($0, pinned: pins.contains($0.key),
                approval: store.approvalStatus($0), center: CostLogic.center($0.name, in: store.feed?.costs?.centers), client: client, alerts: store.alerts(of: $0))
        }
        // Each repeat with the name of the project it repeats, in the order the sheet shows (IDEEN-74 ui 227).
        let names = Dictionary(store.projects.map { ($0.key, $0.shownName) }, uniquingKeysWith: { a, _ in a })
        let same = SameChanges.firstOf(sections: PhoneProject.Group.allCases.map { g in shown.filter { $0.group == g } }).compactMapValues { names[$0] }
        NavigationStack {
            Group {
                if store.projects.isEmpty {
                    ContentUnavailableView(L("No projects to select.", "Keine Projekte zum Auswählen."), systemImage: "checklist")
                } else if !Roles.current().may(.deploy) {
                    ContentUnavailableView(L("No projects with the right to deploy", "Keine Projekte mit Deploy-Recht"), systemImage: "eye",
                                           description: Text(Roles.header(Roles.current())))
                } else {
                    List(selection: $chosen) {
                        // The main list's groups and order: projects are where one knows them.
                        ForEach(PhoneProject.Group.allCases, id: \.self) { g in
                            let rows = shown.filter { $0.group == g }
                            if !rows.isEmpty {
                                Section(g.title) {
                                    ForEach(rows, id: \.key) { p in
                                        HStack {
                                            Row(p: p, running: store.running[p.key], sameAs: same[p.key], density: .compact,
                                                showHost: Set(store.projects.map(\.provider)).count > 1, opens: false)
                                            Spacer(minLength: 0)
                                            if pins.contains(p.key) {
                                                Image(systemName: "pin.fill").foregroundStyle(.secondary).accessibilityLabel(L("Pinned", "Angeheftet"))
                                            }
                                            if hidden[p.key] != nil {
                                                Image(systemName: "moon.zzz").foregroundStyle(.secondary).accessibilityLabel(L("Hidden", "Ausgeblendet"))
                                            }
                                        }
                                        .accessibilityElement(children: .combine)
                                        .tag(p.key)
                                    }
                                }
                            }
                        }
                    }
                    .environment(\.editMode, .constant(.active))
                    .searchable(text: $query, prompt: L("Search projects", "Projekte suchen"))
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 4) {
                            ClientLockRow(store: store, search: search)
                            if let note = plan.note {
                                Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 6)
                                    .background(.bar)
                            }
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: chosen)
            .onChange(of: chosen) { _, now in
                AccessibilityNotification.Announcement(L("\(now.count) selected", "\(now.count) ausgewählt")).post()
            }
            // A reload can take projects away: they leave the selection too, so the numbers stay right.
            .onChange(of: store.projects.map(\.key)) { _, keys in chosen.formIntersection(keys) }
            // iPad keyboard: ⌘A selects all, ⌘Return deploys (asks first).
            .background {
                Button("") { chosen = Set(shown.map(\.key)) }.keyboardShortcut("a").opacity(0).accessibilityHidden(true)
                Button("") { if !plan.ready.isEmpty { deploy(plan.ready); dismiss() } }.keyboardShortcut(.return).opacity(0).accessibilityHidden(true)
            }
            .navigationTitle(plan.title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!chosen.isEmpty)
            .confirmationDialog(L("Discard selection?", "Auswahl verwerfen?"), isPresented: $confirmCancel, titleVisibility: .visible) {
                Button(L("Discard", "Verwerfen"), role: .destructive) { dismiss() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "Abbrechen")) { if chosen.count >= 5 { confirmCancel = true } else { dismiss() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        let waitingKeys = shown.filter { $0.group == .waiting }.map(\.key)
                        Button(L("Select all waiting", "Alle wartenden auswählen")) { chosen.formUnion(waitingKeys) }.disabled(waitingKeys.isEmpty)
                        Button(L("Select all", "Alle auswählen")) { chosen = Set(shown.map(\.key)) }
                        Button(L("Select none", "Keine auswählen")) { chosen = [] }.disabled(chosen.isEmpty)
                    } label: { Image(systemName: "checklist") }
                    .accessibilityLabel(L("Select", "Auswählen"))
                }
                if typeSize.isAccessibilitySize {
                    // Three text buttons do not fit side by side at the largest sizes: one menu.
                    ToolbarItem(placement: sizeClass == .regular ? .primaryAction : .bottomBar) {
                        Menu(L("Actions", "Aktionen")) {
                            pinButton(plan, pins)
                            hideMenu(plan)
                            deployButton(plan)
                        }
                            .disabled(plan.picked.isEmpty)
                    }
                } else if sizeClass == .regular {
                    // iPad: a form sheet's bottom bar is far away; the actions go to the top.
                    ToolbarItemGroup(placement: .secondaryAction) { pinButton(plan, pins); hideMenu(plan) }
                    ToolbarItem(placement: .primaryAction) { deployButton(plan).buttonStyle(.borderedProminent) }
                } else {
                    ToolbarItemGroup(placement: .bottomBar) {
                        pinButton(plan, pins)
                        Spacer()
                        hideMenu(plan)
                        Spacer()
                        deployButton(plan).buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func pinButton(_ plan: SelectionPlan, _ pins: Set<String>) -> some View {
        Button(plan.pinTitle(pinned: pins)) {
            let unpin = plan.allPinned(pins)
            for p in plan.picked where pins.contains(p.key) == unpin { Pins.toggle(p.key) }
            feedback(unpin ? ListToast.unpinned(plan.picked.count) : ListToast.pinned(plan.picked.count)) { Pins.restore(pins) }
            dismiss()
        }
        .disabled(plan.picked.isEmpty)
    }

    /// Hides the chosen waiting projects, for as long as the list's own menu offers.
    private func hideMenu(_ plan: SelectionPlan) -> some View {
        Menu(plan.hideTitle) {
            ForEach(SnoozeLength.available(), id: \.self) { length in
                Button(length.title) {
                    let before = Snooze.active()
                    plan.waiting.forEach { Snooze.hide($0.key, for: length) }
                    feedback(ListToast.hiddenCount(plan.waiting.count, length)) { Snooze.restore(before) }
                    dismiss()
                }
            }
        }
        .disabled(plan.waiting.isEmpty)
    }

    private func deployButton(_ plan: SelectionPlan) -> some View {
        Button(plan.deployTitle) { deploy(plan.ready); dismiss() }.disabled(plan.ready.isEmpty)
    }
}
