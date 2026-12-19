// Deploy Center for iPhone — The list of environment variable names of one project (names only).
// Search, sort, groups, the comparison and the offline copy are in EnvNamesList.swift (IDEEN-74 B 918-950).
// A value is never read: the hosts are asked with decrypt=false, and only names and targets are kept or shared.

import SwiftUI

struct EnvNamesView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @State private var names: [EnvName]?
    @State private var problem: String?
    /// The names on screen are the saved copy from this time (offline, or a read that failed).
    @State private var savedAt: Date?
    @State private var loading = false
    @State private var query = ""
    @AppStorage("envSort") private var sort = EnvList.Sort.name.rawValue
    @AppStorage("envGrouping") private var grouping = EnvList.Grouping.none.rawValue
    @State private var compareWith: PhoneProject?
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group {
            if width == .regular, let names, !names.isEmpty, hasDifferences(names) {
                // iPad: differences on the left, the names on the right.
                HStack(spacing: 0) {
                    List { overview(names) }.frame(maxWidth: 380)
                    Divider()
                    List { nameSections(names) }
                }
            } else {
                List {
                    if let names { overview(names); nameSections(names) }
                    else if problem == nil { ProgressView(L("Reading names …", "Namen werden gelesen …")).frame(maxWidth: .infinity) }
                }
            }
        }
        .overlay { emptyOrFailed }
        .searchable(text: $query, prompt: L("Search names", "Namen suchen"))
        .navigationTitle(L("Environment variables", "Umgebungsvariablen"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(L("Environment variables", "Umgebungsvariablen")).font(.headline)
                    Text(project.shownName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .primaryAction) { menu }
        }
        .sheet(item: $compareWith) { other in EnvCompareView(store: store, project: project, names: names ?? [], other: other) }
        .task { if names == nil { await load() } }
        .refreshable { await load() }
    }

    // MARK: Parts

    @ViewBuilder private var emptyOrFailed: some View {
        if let problem, names == nil {
            ContentUnavailableView {
                Label(L("Names not read", "Namen nicht gelesen"), systemImage: "exclamationmark.triangle")
            } description: { Text(problem) } actions: {
                if project.provider == .render && store.token(.render) == nil {
                    Text(L("Add a Render key in Settings.", "Render-Schlüssel in den Einstellungen hinzufügen.")).font(.footnote)
                } else {
                    Button(L("Try again", "Erneut versuchen")) { Task { await load() } }.buttonStyle(.bordered)
                }
            }
        } else if let names, names.isEmpty {
            ContentUnavailableView(L("No environment variables", "Keine Umgebungsvariablen"), systemImage: "key",
                                   description: Text(L("This project has none set.", "Für dieses Projekt ist keine gesetzt.")))
        }
    }

    @ViewBuilder private func overview(_ names: [EnvName]) -> some View {
        if let problem {
            // Names from earlier stay; the failure is said in context above them.
            Section {
                Label(L("Could not refresh: ", "Konnte nicht aktualisieren: ") + problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.errorText)
                Button(L("Try again", "Erneut versuchen")) { Task { await load() } }.disabled(loading)
            }
        }
        if let at = savedAt {
            Label(L("Saved from ", "Gespeichert von ") + relative(at), systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(.secondary)
        }
        let recent = names.filter { EnvList.fresh($0) }.sorted { ($0.changed ?? .distantPast) > ($1.changed ?? .distantPast) }
        if !recent.isEmpty {
            Section {
                let suspects = Set(EnvList.changedAfterLastGood(names, records: HistoryCache.load(project.key) ?? []))
                ForEach(recent) { n in
                    HStack {
                        Text(n.name).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(n.changed.map(relative) ?? "").font(.caption).foregroundStyle(Color.warningText)
                    }
                    .accessibilityElement(children: .combine).accessibilityLabel(EnvList.spoken(n.name) + ", " + (n.changed.map(relative) ?? ""))
                }
                if !suspects.isEmpty {
                    Label(L("Changed after the last good deploy: ", "Nach dem letzten guten Deploy geändert: ") + suspects.sorted().joined(separator: ", "),
                          systemImage: "exclamationmark.magnifyingglass").font(.footnote).foregroundStyle(Color.warningText)
                }
            } header: { Text(L("Recently changed", "Kürzlich geändert")) }
        }
        let d = EnvName.differences(names)
        if hasDifferences(names) {
            Section {
                ForEach(d.productionOnly, id: \.self) { differenceRow($0, L("Production only", "Nur Production")) }
                ForEach(d.previewOnly, id: \.self) { differenceRow($0, L("Preview only", "Nur Preview")) }
            } header: { Text(L("Differences", "Unterschiede")) } footer: {
                Text(L("A name missing in one place often explains “works on preview”.", "Ein fehlender Name erklärt oft „geht in Preview“."))
            }
        }
    }

    private func differenceRow(_ name: String, _ tag: String) -> some View {
        HStack {
            Text(name).font(.callout.monospaced()).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8)
            Spacer()
            Text(tag).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15), in: Capsule())
        }
        .accessibilityElement(children: .combine).accessibilityLabel(EnvList.spoken(name) + ", " + tag)
    }

    @ViewBuilder private func nameSections(_ names: [EnvName]) -> some View {
        let shown = EnvList.sorted(EnvList.search(names, query), by: EnvList.Sort(rawValue: sort) ?? .name)
        let groups = EnvList.groups(shown, by: EnvList.Grouping(rawValue: grouping) ?? .none)
        ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
            Section {
                ForEach(g.names) { nameRow($0) }
            } header: {
                Text(g.title.isEmpty ? L("Names · \(shown.count)", "Namen · \(shown.count)") : g.title + " · \(g.names.count)")
            } footer: {
                if i == groups.count - 1 { Text(L("Values are never shown.", "Werte werden nie gezeigt.")) }
            }
        }
        if shown.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
    }

    private func nameRow(_ n: EnvName) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(n.name).font(.callout.monospaced()).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8)
            HStack(spacing: 4) {
                if n.targets.isEmpty {
                    Text(EnvList.targetsText(n)).font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(n.targets, id: \.self) { targetCapsule($0) }
                }
                if let k = n.kindLabel { Text(k).font(.caption).foregroundStyle(.secondary) }
                if let c = n.changed {
                    Text(L("changed ", "geändert ") + relative(c)).font(.caption)
                        .foregroundStyle(EnvList.fresh(n) ? Color.warningText : Color.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([EnvList.spoken(n.name), EnvList.targetsText(n), n.kindLabel, n.changed.map { L("changed ", "geändert ") + relative($0) }]
            .compactMap { $0 }.joined(separator: ", "))
        .contextMenu {
            Button(L("Copy name", "Namen kopieren"), systemImage: "doc.on.doc") { UIPasteboard.general.string = n.name }
        }
    }

    /// Production, preview and development in their own colours, the word always written.
    private func targetCapsule(_ t: String) -> some View {
        let tint: Color = t == "production" ? .successText : t.hasPrefix("preview") ? .activeText : .secondary
        return Text(EnvName.targetLabel(t)).font(.caption2.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var menu: some View {
        Menu {
            Picker(L("Sort", "Sortierung"), selection: $sort) {
                ForEach(EnvList.Sort.allCases, id: \.rawValue) { Text(EnvList.sortTitle($0)).tag($0.rawValue) }
            }
            Picker(L("Groups", "Gruppen"), selection: $grouping) {
                ForEach(EnvList.Grouping.allCases, id: \.rawValue) { Text(EnvList.groupingTitle($0)).tag($0.rawValue) }
            }
            if let names, !names.isEmpty {
                ShareLink(item: EnvList.shareText(project: project.shownName, names)) { Label(L("Share names", "Namen teilen"), systemImage: "square.and.arrow.up") }
                let others = EnvList.compareCandidates(project, in: store.projects)
                if !others.isEmpty {
                    Menu {
                        ForEach(others) { o in Button(o.shownName + " · " + o.provider.rawValue) { compareWith = o } }
                    } label: { Label(L("Compare with …", "Vergleichen mit …"), systemImage: "arrow.left.arrow.right") }
                }
            }
            if !store.demo, let url = EnvList.editURL(project) {
                Link(destination: url) { Label(L("Edit in the dashboard", "Im Dashboard bearbeiten"), systemImage: "safari") }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(L("More", "Mehr"))
    }

    private func hasDifferences(_ names: [EnvName]) -> Bool {
        let d = EnvName.differences(names)
        return !d.productionOnly.isEmpty || !d.previewOnly.isEmpty
    }

    private func load() async {
        if store.demo { names = DemoData.envNames(project); return }
        if project.provider == .render && store.token(.render) == nil {
            problem = L("No Render key on this device.", "Kein Render-Schlüssel auf diesem Gerät."); return
        }
        loading = true
        defer { loading = false }
        do {
            let read = try await EnvNamesView.read(store, project)
            names = read; problem = nil; savedAt = nil
            EnvNameCache.save(read, for: project.key)
        } catch {
            problem = explain(error)
            // Offline or failing: the names read last time, marked with their time.
            if names == nil, let saved = EnvNameCache.get(project.key) { names = saved.names; savedAt = saved.at }
        }
    }

    static func read(_ store: PhoneStore, _ p: PhoneProject) async throws -> [EnvName] {
        switch p.provider {
        case .vercel: return try await store.vercel().envNames(p)
        case .render: return try await Render(key: store.token(.render) ?? "").envNames(p)
        }
    }
}

/// Names in this project and not in the other (and the other way round): staging against production.
struct EnvCompareView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    let names: [EnvName]
    let other: PhoneProject
    @State private var theirs: [EnvName]?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText) }
                if let theirs {
                    let c = EnvList.compare(names, theirs)
                    Section(L("Only in \(project.shownName)", "Nur in \(project.shownName)")) { rows(c.onlyHere) }
                    Section(L("Only in \(other.shownName)", "Nur in \(other.shownName)")) { rows(c.onlyThere) }
                } else if problem == nil { ProgressView(L("Reading names …", "Namen werden gelesen …")) }
            }
            .navigationTitle(L("Compare", "Vergleich")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .task {
                if store.demo { theirs = DemoData.envNames(other); return }
                do { theirs = try await EnvNamesView.read(store, other); EnvNameCache.save(theirs ?? [], for: other.key) }
                catch { problem = explain(error); theirs = EnvNameCache.get(other.key)?.names }
            }
        }
    }

    @ViewBuilder private func rows(_ list: [String]) -> some View {
        if list.isEmpty { Text(L("None", "Keine")).foregroundStyle(.secondary) }
        ForEach(list, id: \.self) { Text($0).font(.callout.monospaced()).accessibilityLabel(EnvList.spoken($0)) }
    }
}
