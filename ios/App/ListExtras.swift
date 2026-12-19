// The note of a project, pull requests and previews. The selection sheet: ListSelect.swift. The "Today" card and the build time: ListTodayBuild.swift.

import SwiftUI

/// The person's own note about a project; repeated in the question before a deploy.
struct NoteSection: View {
    let key: String
    @State private var text: String
    init(key: String) { self.key = key; _text = State(initialValue: ProjectNotes.get(key)) }
    var body: some View {
        Section {
            // With "Hide names" on a note could name the project: not shown.
            if NameMask.on {
                Text(L("Hidden while “Hide names” is on.", "Ausgeblendet, solange „Namen ausblenden“ an ist.")).foregroundStyle(.secondary)
            } else {
                TextField(L("e.g. not on Fridays", "z. B. nicht freitags"), text: $text, axis: .vertical)
                    .onChange(of: text) { _, t in ProjectNotes.set(t, for: key) }
            }
        } header: { Text(L("Note", "Notiz")) } footer: {
            Text(L("Stays on this device (and in a settings file you export) and is shown before a deploy.", "Bleibt auf diesem Gerät (und in einer exportierten Einstellungsdatei) und wird vor einem Deploy gezeigt."))
        }
    }
}

/// A list that is read when opened: spinner, rows, "nothing", or why not.
private struct LoadedList<Item: Identifiable, Row: View>: View {
    let empty: String
    let load: () async throws -> [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var items: [Item]?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Text(problem).foregroundStyle(Color.errorText)
                Button(L("Try again", "Erneut versuchen")) { Task { await read() } }
            }
            if let items {
                if items.isEmpty && problem == nil { Text(empty).foregroundStyle(.secondary) }
                ForEach(items) { row($0) }
            } else if problem == nil { HStack { Spacer(); ProgressView(); Spacer() } }
        }
        .task { await read() }
        .refreshable { await read() }
    }
    private func read() async {
        do { items = try await load(); problem = nil } catch { problem = explain(error) }
    }
}

struct PullListView: View {
    let store: PhoneStore
    let project: PhoneProject
    var body: some View {
        LoadedList(empty: L("No open pull requests. Merged changes show in the list under “Waiting”.", "Keine offenen Pull Requests. Gemergte Änderungen stehen in der Liste unter „Wartet“."), load: { try await store.openPulls(project) }) { pr in
            VStack(alignment: .leading, spacing: 4) {
                Text(pr.title).font(.callout)
                HStack(spacing: 6) {
                    Text("#\(pr.number) · \(pr.author)" + (pr.draft ? " · " + L("draft", "Entwurf") : ""))
                    if let c = pr.checks {
                        Label(c == .passed ? L("checks passed", "Checks bestanden") : c == .running ? L("checks running", "Checks laufen") : L("checks failed", "Checks fehlgeschlagen"),
                              systemImage: c == .passed ? "checkmark.circle" : c == .running ? "clock" : "xmark.octagon")
                            .foregroundStyle(c == .failed ? Color.errorText : .secondary)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let u = pr.url { Link(L("Open on GitHub", "Auf GitHub öffnen"), destination: u).font(.caption) }
            }
        }
        .navigationTitle(L("Pull requests", "Pull Requests"))
    }
}

struct PreviewListView: View {
    let store: PhoneStore
    let project: PhoneProject
    var body: some View {
        LoadedList(empty: L("No previews. Pushes to branches other than the production branch create them.", "Keine Vorschauen. Pushes auf andere Branches als den Produktions-Branch erzeugen sie."), load: { try await store.previews(project) }) { d in
            VStack(alignment: .leading, spacing: 4) {
                Text(d.title ?? d.branch).font(.callout)
                Text(d.branch + (d.at.map { " · " + relative($0) } ?? "")).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Link(L("Open preview", "Vorschau öffnen"), destination: d.url)
                    Spacer()
                    // The address carries the project's name: not handed on while "Hide names" is on.
                    if !NameMask.on { ShareLink(item: d.url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(L("Share the link", "Link teilen")) }
                }
                .font(.callout).buttonStyle(.borderless)
            }
        }
        .navigationTitle(L("Previews", "Vorschauen"))
    }
}
