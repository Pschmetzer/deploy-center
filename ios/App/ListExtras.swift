// The note of a project, pull requests, previews, the selection sheet, the "Today" card and the build time.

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

/// Several projects at once: pin, hide until tomorrow or deploy. Deploying asks once, as "Deploy all" does.
struct SelectProjectsView: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let deploy: ([PhoneProject]) -> Void
    /// Told to the list after the sheet: the toast text and its undo.
    var feedback: (String, @escaping () -> Void) -> Void = { _, _ in }
    @State private var chosen: Set<String> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let picked = store.projects.filter { chosen.contains($0.key) }
        let ready = picked.filter { asks.canDeploy($0, store) }
        let waiting = picked.filter { $0.group == .waiting }
        NavigationStack {
            List(store.projects) { p in
                Button {
                    if chosen.remove(p.key) == nil { chosen.insert(p.key) }
                } label: {
                    HStack {
                        Image(systemName: chosen.contains(p.key) ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.accentColor)
                        Row(p: p, running: store.running[p.key])
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen.contains(p.key) ? .isSelected : [])
            }
            // iPad keyboard: ⌘A selects all, ⌘Return deploys (asks first).
            .background {
                Button("") { chosen = Set(store.projects.map(\.key)) }.keyboardShortcut("a").opacity(0).accessibilityHidden(true)
                Button("") { if !ready.isEmpty { deploy(ready); dismiss() } }.keyboardShortcut(.return).opacity(0).accessibilityHidden(true)
            }
            .navigationTitle(L("Select projects", "Projekte auswählen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(L("Pin", "Anheften")) {
                        let pins = Pins.all()
                        for p in picked where !pins.contains(p.key) { Pins.toggle(p.key) }
                        feedback(ListToast.pinned(picked.count)) { Pins.restore(pins) }
                        dismiss()
                    }.disabled(picked.isEmpty)
                    Spacer()
                    Button(L("Hide today", "Heute ausblenden")) {
                        let before = Snooze.active()
                        waiting.forEach { Snooze.hide($0.key) }
                        feedback(ListToast.hiddenCount(waiting.count)) { Snooze.restore(before) }
                        dismiss()
                    }.disabled(waiting.isEmpty)
                    Spacer()
                    Button(L("Deploy \(ready.count) …", "\(ready.count) deployen …")) { deploy(ready); dismiss() }.disabled(ready.isEmpty)
                }
            }
        }
    }
}

/// Today's numbers as a picture and as text, to share. Numbers only, no project names.
struct TodayCardView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var image: Image?

    var body: some View {
        let s = TodaySummary(store.projects)
        NavigationStack {
            ScrollView {
                card(s).padding()
                VStack(spacing: 12) {
                    if let image {
                        ShareLink(item: image, preview: SharePreview(L("Deploy Center today", "Deploy Center heute"), image: image)) {
                            Label(L("Share as picture", "Als Bild teilen"), systemImage: "photo")
                        }
                    }
                    ShareLink(item: s.text) { Label(L("Share as text", "Als Text teilen"), systemImage: "text.alignleft") }
                }
                .buttonStyle(.bordered)
            }
            .navigationTitle(L("Today", "Heute"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .task(id: s.text) {
                let r = ImageRenderer(content: card(s).frame(width: 340).environment(\.colorScheme, .light))
                r.scale = 3
                image = r.uiImage.map(Image.init(uiImage:))
            }
        }
    }

    private func card(_ s: TodaySummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Deploy Center today", "Deploy Center heute")).font(.headline)
            Text(Date().formatted(Date.FormatStyle(date: .long, time: .omitted).locale(appLocale))).font(.caption).foregroundStyle(.secondary)
            ForEach(s.rows, id: \.0) { row in
                HStack { Text(row.0); Spacer(); Text("\(row.1)").monospacedDigit().bold() }
            }
            if store.demo { Text(L("Demo data", "Demodaten")).font(.caption).foregroundStyle(.secondary) }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// This month's build time on Vercel, worked out from the deploys, and the Mac's figure for the saving.
struct BuildTimeView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var usage: BuildUsage?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let problem {
                        Text(problem).foregroundStyle(Color.errorText)
                        Button(L("Try again", "Erneut versuchen")) { Task { await read() } }
                    } else if let u = usage {
                        LabeledContent(L("Build minutes", "Build-Minuten"), value: "≈ \(u.totalMinutes)" + (u.partial ? "+" : ""))
                        LabeledContent(L("Builds", "Builds"), value: "\(u.builds)" + (u.partial ? "+" : ""))
                    } else { HStack { Spacer(); ProgressView(); Spacer() } }
                } header: { Text(L("Vercel, this month", "Vercel, dieser Monat")) } footer: {
                    Text(L("An estimate from the deploys (start of the build to ready), not your bill.",
                           "Eine Schätzung aus den Deploys (Build-Start bis fertig), nicht deine Rechnung."))
                }
                if let u = usage, !u.seconds.isEmpty {
                    Section(L("By project", "Nach Projekt")) {
                        ForEach(u.seconds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }, id: \.key) { name, seconds in
                            LabeledContent(shown(name), value: "≈ \(Int((seconds / 60).rounded())) min")
                        }
                    }
                }
                Section {
                    if !store.demo, !store.ignoreLink, let m = store.linked?.savingPerMonth, m > 0 {
                        LabeledContent(L("Saved by auto-deploy off", "Gespart durch Auto-Deploy aus"),
                                       value: m.formatted(.currency(code: "USD").locale(appLocale)) + L(" a month", " im Monat"))
                    }
                    if let url = URL(string: "https://vercel.com/dashboard") {
                        Link(L("Real costs in the Vercel dashboard", "Echte Kosten im Vercel-Dashboard"), destination: url)
                    }
                }
            }
            .navigationTitle(L("Build time", "Build-Zeit"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .task { await read() }
        }
    }

    /// The project's name, or its stand-in while "Hide names" is on.
    private func shown(_ name: String) -> String {
        if let p = store.projects.first(where: { $0.provider == .vercel && $0.name == name }) { return p.shownName }
        return NameMask.on ? NameMask.alias("Vercel/" + name) : name
    }

    private func read() async {
        problem = nil
        let month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        do { usage = try await store.buildTime(since: month) } catch { problem = explain(error) }
    }
}
