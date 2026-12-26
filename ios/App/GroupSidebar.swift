// Deploy Center for iPad — The leading column: a group picked here narrows the list beside it. It starts nothing.

import Combine
import SwiftUI

struct GroupSidebar: View {
    @ObservedObject var store: PhoneStore
    @Binding var group: SidebarGroup
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Pins and hidden projects live in UserDefaults: read again when they change.
    @State private var pins = Pins.all()
    @State private var hidden = Snooze.active()

    var body: some View {
        let projects = store.projects
        let hosts = ProviderKind.allCases.filter { h in projects.contains { $0.provider == h } }
        let repos = RepoGroups.groups(projects).map(\.repo)
        // Only projects that can be hidden are away, as in the list.
        let away = Set(projects.filter { hidden[$0.key] != nil && ($0.group == .waiting || $0.failed) }.map(\.key))
        let running = Set(store.running.keys)
        let counts = SidebarGroup.counts(projects, pins: pins, running: running, away: away)
        func row(_ g: SidebarGroup, _ title: String, _ icon: String) -> some View {
            Label {
                Text(title).lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
            } icon: {
                Image(systemName: icon).accessibilityHidden(true)
            }
            .badge(counts[g] ?? 0)
            .tag(g)
        }
        return List(selection: Binding<SidebarGroup?>(get: { group }, set: { group = $0 ?? .all })) {
            Section {
                row(.all, L("All projects", "Alle Projekte"), "square.grid.2x2")
                if !projects.isEmpty {
                    row(.waiting, L("Waiting", "Wartend"), "clock")
                    row(.building, L("Building", "Baut"), "hammer")
                    row(.failed, L("Failed", "Fehlgeschlagen"), "xmark.octagon")
                    row(.pinned, L("Pinned", "Angeheftet"), "pin")
                }
            } footer: {
                if projects.isEmpty { Text(L("Groups appear once projects are loaded.", "Gruppen erscheinen, sobald Projekte geladen sind.")) }
            }
            if hosts.count > 1 {
                Section(L("Platforms", "Plattformen")) {
                    ForEach(hosts, id: \.self) { row(.host($0), $0.rawValue, "server.rack") }
                }
            }
            if !repos.isEmpty {
                Section(L("Repositories", "Repositories")) {
                    ForEach(repos, id: \.self) { r in
                        row(.repo(r), r == RepoGroups.noRepo ? L("No repository", "Kein Repository") : (NameMask.on ? NameMask.repoAlias(r) : r), "folder")
                    }
                }
            }
        }
        .navigationTitle(L("Groups", "Gruppen"))
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            let p = Pins.all(), h = Snooze.active()
            if p != pins { pins = p }
            if h != hidden { hidden = h }
        }
        // A repository or host that left the list: back to all, not an empty list with no row picked.
        .onChange(of: store.loadedAt, initial: true) { _, at in
            guard at != nil, !store.loading, !projects.isEmpty else { return }
            switch group {
            case .repo(let r) where !repos.contains(r): group = .all
            case .host(let h) where !hosts.contains(h): group = .all
            default: break
            }
        }
    }
}
