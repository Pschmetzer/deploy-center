// Deploy Center for iPhone — the clients of an agency in the list (IDEEN-74 R): an overview row with the clients that
// failed first, a tap shows one client only (client:nord), Face ID first for a sensitive client, and the label of a
// project's client. The logic is in Tenants.swift. Shows nothing until two clients are known; starts nothing.

import SwiftUI

extension PhoneStore {
    /// The client of <p>: its label on this iPhone, else its cost center from the Mac (Tenants.client).
    func client(_ p: PhoneProject, labels: [String: String]) -> String? {
        Tenants.client(key: p.key, labels: labels, center: CostLogic.center(p.name, in: feed?.costs?.centers))
    }
}

/// Above the list: "Clients with failures: …" and the clients with their counts. Hidden while one client is shown
/// (that is the screenshot of one client: nothing of another client is on the screen) and while names are hidden.
struct ClientOverview: View {
    @ObservedObject var store: PhoneStore
    @Binding var query: String
    @State private var expanded = false
    @State private var opened: Set<String> = []
    @State private var sensitive = Tenants.sensitive()

    var body: some View {
        let labels = Tenants.labels()
        let groups = Tenants.groups(store.projects.map { p in
            Tenants.Item(client: store.client(p, labels: labels), failed: p.failed, waiting: p.group == .waiting, building: p.building)
        })
        if Tenants.shows(groups) && ListSearch(query).clients.isEmpty && !PhoneStore.hideNames {
            if let line = Tenants.failingLine(groups), let first = groups.first(where: { $0.failed > 0 && $0.name != Tenants.none }) {
                Button { show(first.name) } label: {
                    Label(line, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Color.errorText)
                }
                .accessibilityHint(L("Shows the first of these clients only", "Zeigt nur den ersten dieser Kunden"))
            }
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(groups.filter { $0.name != Tenants.none }, id: \.name) { g in
                    Button { show(g.name) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(g.name, systemImage: sensitive.contains(g.name.lowercased()) ? "lock.fill" : "building.2")
                            Text(Tenants.line(g)).font(.footnote).foregroundStyle(g.failed > 0 ? Color.errorText : .secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .contextMenu {
                        Button {
                            let on = !sensitive.contains(g.name.lowercased())
                            Tenants.setSensitive(g.name, on); sensitive = Tenants.sensitive()
                        } label: {
                            sensitive.contains(g.name.lowercased())
                                ? Label(L("Show without Face ID", "Ohne Face ID zeigen"), systemImage: "lock.open")
                                : Label(L("Ask for Face ID first", "Erst nach Face ID zeigen"), systemImage: "faceid")
                        }
                    }
                }
                if let note = Tenants.sameNameNote(Tenants.sameNames(store.projects.map { ($0.name, store.client($0, labels: labels)) })) {
                    Label(note, systemImage: "exclamationmark.2").font(.footnote).foregroundStyle(Color.warningText)
                }
            } label: {
                Label(Tenants.summary(groups), systemImage: "person.2.crop.square.stack")
            }
        }
    }

    private func show(_ client: String) {
        guard Tenants.needsFaceID(client, sensitive: sensitive, opened: opened) else { query = Tenants.query(client); return }
        Task {
            if await store.authenticate(L("Show the projects of \(client)", "Die Projekte von \(client) zeigen")) {
                opened.insert(client.lowercased())
                query = Tenants.query(client)
            }
        }
    }
}

/// The project menu's "Client …": a label kept on this iPhone only, never sent anywhere.
struct ClientLabelEditor: ViewModifier {
    @Binding var project: PhoneProject?
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert(L("Client", "Kunde"), isPresented: Binding(get: { project != nil }, set: { if !$0 { project = nil } })) {
                TextField(L("Client, e.g. North", "Kunde, z. B. Nord"), text: $text)
                Button(L("Save", "Sichern")) { if let p = project { Tenants.set(text, for: p.key) }; project = nil }
                Button(L("Remove", "Entfernen"), role: .destructive) { if let p = project { Tenants.set(nil, for: p.key) }; project = nil }
                Button(L("Cancel", "Abbrechen"), role: .cancel) { project = nil }
            } message: {
                Text(L("Kept on this iPhone only. Without a label, the project's cost center from the Mac is its client.",
                       "Nur auf diesem iPhone. Ohne Etikett ist die Kostenstelle vom Mac der Kunde."))
            }
            .onChange(of: project?.key) { _, key in text = key.flatMap { Tenants.labels()[$0] } ?? "" }
    }
}
