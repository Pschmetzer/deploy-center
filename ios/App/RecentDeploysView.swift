// Recent deploys of all projects in one timeline, newest first, grouped by day (read only).

import SwiftUI

struct RecentDeploysView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var days: [DeployTimeline.Day] = []
    @State private var loading = true
    @State private var unread = 0
    /// The newest read: a pull to refresh while the first one runs leaves only one writing the list.
    @State private var generation = 0
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        NavigationStack {
            List {
                if days.isEmpty {
                    if loading {
                        // Rows in the shape of the real ones while the first lists are read.
                        Section {
                            ForEach(0..<5, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: "shop-web").font(.headline)
                                    Text(verbatim: "Ready · Fix the login form").font(.caption)
                                }
                                .redacted(reason: .placeholder)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L("Loading history", "Verlauf wird geladen"))
                    } else {
                        ContentUnavailableView {
                            Label(L("No deploys in the last 7 days", "Keine Deploys in den letzten 7 Tagen"), systemImage: "clock")
                        } description: {
                            Text(L("Deploys appear after a history was loaded.", "Deploys erscheinen, sobald ein Verlauf geladen wurde."))
                        }
                    }
                }
                if !loading || !days.isEmpty { todaySection }
                ForEach(days) { day in
                    Section {
                        ForEach(day.items) { item in
                            if let p = store.projects.first(where: { $0.key == item.projectKey }) {
                                NavigationLink { BuildLogView(store: store, project: p, record: item.record) } label: { row(item) }
                                    .contextMenu {
                                        Button(L("Open the project", "Projekt öffnen"), systemImage: "square.stack.3d.up") { open(p) }
                                    }
                                    .accessibilityAction(named: L("Open the project", "Projekt öffnen")) { open(p) }
                            } else { row(item) }
                        }
                    } header: {
                        Text(title(day)).accessibilityAddTraits(.isHeader)
                    } footer: {
                        if day.failures > 0 {
                            Text(L("\(day.failures) failed", "\(day.failures) fehlgeschlagen")).foregroundStyle(Color.warningText)
                        }
                    }
                }
                if unread > 0 {
                    Text(unread == 1 ? L("1 project could not be read: the list may be incomplete.", "1 Projekt konnte nicht gelesen werden: die Liste kann unvollständig sein.")
                                     : L("\(unread) projects could not be read: the list may be incomplete.", "\(unread) Projekte konnten nicht gelesen werden: die Liste kann unvollständig sein."))
                        .font(.footnote).foregroundStyle(Color.warningText)
                }
            }
            .navigationTitle(L("Recent deploys", "Letzte Deploys"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(L("Done", "Fertig")) { dismiss() } } }
            .task { await load() }
            .refreshable { await load() }
        }
        // Room for a log opened from here: a half sheet that grows, and a page-sized one on iPad.
        .presentationDetents([.medium, .large])
        .presentationSizing(.page)
    }

    private func open(_ p: PhoneProject) {
        store.openKey = p.key
        dismiss()
    }

    /// The day at a glance: what went live, what failed, what waits.
    private var todaySection: some View {
        let t = DeployTimeline.today(days), waiting = store.projects.waitingOnly
        return Section {
            LabeledContent(L("Went live", "Live gegangen"), value: "\(t.live)")
            LabeledContent(L("Failed", "Fehlgeschlagen"), value: "\(t.failed)")
            LabeledContent(L("Waiting", "Warten"), value: plural(waiting.count, ("project", "Projekt"), ("projects", "Projekte")))
            if !waiting.isEmpty {
                Text(waiting.map(\.shownName).joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(L("Today at a glance", "Heute im Überblick")).accessibilityAddTraits(.isHeader)
        }
    }

    private func title(_ d: DeployTimeline.Day) -> String {
        switch d.label {
        case .today: return L("Today", "Heute")
        case .yesterday: return L("Yesterday", "Gestern")
        case .date(let date): return date.formatted(Date.FormatStyle(date: .complete, time: .omitted).locale(appLocale))
        }
    }

    private func row(_ item: DeployTimeline.Item) -> some View {
        let r = item.record
        let scale = AdaptiveLayout.TextScale(size)
        let name = Text(item.projectName).font(.headline).lineLimit(AdaptiveLayout.titleLines(scale))
        let time = Text(item.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))).font(.caption).foregroundStyle(.secondary)
        return VStack(alignment: .leading, spacing: 2) {
            // Side by side while both fit; at accessibility sizes the time goes under the name.
            if AdaptiveLayout.timeBesideName(scale) { HStack { name; Spacer(); time } }
            else { name; time }
            HStack(spacing: 6) {
                Text(PhoneProject.stateWord(r.state)).foregroundStyle(r.failed ? Color.errorText : r.current ? Color.successText : Color.secondary)
                if let t = r.title { Text(t).lineLimit(AdaptiveLayout.titleLines(scale)) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The cached lists first (offline), then the newest few projects once more; the list grows as each one answers.
    private func load() async {
        generation += 1
        let g = generation
        var read: [String: [DeployRecord]] = [:]
        for p in store.projects { if let c = HistoryCache.load(p.key) { read[p.key] = c } }
        func show() {
            days = DeployTimeline.build(store.projects.compactMap { p in read[p.key].map { DeployTimeline.Source(key: p.key, name: p.shownName, records: $0) } }, now: Date())
        }
        show()
        var failed = 0
        for p in store.projects.sorted(by: { ($0.latestAt ?? .distantPast) > ($1.latestAt ?? .distantPast) }).prefix(8) {
            let r = await store.history(p, quiet: true, failed: { failed += 1 })
            guard g == generation else { return }
            if let r { read[p.key] = r; show() }
        }
        unread = failed
        loading = false
    }
}
