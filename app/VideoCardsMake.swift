// Deploy Center — whole cuts made of cards (VideoCards.swift), started on the video editor's start page: "What's
// new" from a project's changelog, the week from the deploy history, and before/after from two pictures or pages.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum CardCuts {
    /// `deploys changelog <project> --json`: what is merged and not live yet, by kind of change.
    struct Waiting: Decodable {
        struct Group: Decodable { struct Item: Decodable { let text: String }; let items: [Item] }
        let groups: [Group]
        var points: [String] { Array(groups.flatMap(\.items).map(\.text).prefix(10)) }
    }

    /// The newest section of a changelog that has bullets: its heading and at most ten of them.
    static func changelog(_ text: String) -> (heading: String, points: [String])? {
        var heading = "", points: [String] = []
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                if !points.isEmpty { break }
                heading = plain(String(line.dropFirst(3)))
            } else if !heading.isEmpty, line.hasPrefix("- ") || line.hasPrefix("* ") {
                points.append(plain(String(line.dropFirst(2))))
            } else if !points.isEmpty, line.hasPrefix("  "), !line.trimmingCharacters(in: .whitespaces).hasPrefix("-") {
                points[points.count - 1] += " " + plain(line)   // a bullet wrapped onto the next line
            }
        }
        return points.isEmpty ? nil : (heading, Array(points.prefix(10)))
    }
    /// Markdown as it reads: links by their text, without `code` and **bold** marks.
    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
    }

    static func news(_ project: String, _ heading: String, _ points: [String]) -> [CardSpec] {
        [CardSpec(.title, L("What's new in \(project)", "Neu in \(project)"), heading, style: .blue)]
            + points.enumerated().map { CardSpec(.text, "\($0.offset + 1) / \(points.count)", $0.element) }
            + [CardSpec(.title, project, L("Thanks for watching", "Danke fürs Zuschauen"), style: .blue)]
    }

    static func week(deploys: Int, failed: Int, rollbacks: Int, busiest: String?, projects: [(name: String, count: Int)]) -> [CardSpec] {
        var out = [CardSpec(.title, L("The week", "Die Woche"), L("The last seven days", "Die letzten sieben Tage"), style: .blue),
                   CardSpec(.title, "\(deploys)", L("deploys", "Deploys")),
                   CardSpec(.title, "\(failed)", L("of them failed", "davon fehlgeschlagen"))]
        if rollbacks > 0 { out.append(CardSpec(.title, "\(rollbacks)", L("rollbacks", "Rollbacks"))) }
        if let busiest { out.append(CardSpec(.title, busiest, L("the busiest day", "der vollste Tag"))) }
        if !projects.isEmpty { out.append(CardSpec(.text, L("Most deployed", "Am häufigsten deployt"), projects.map { "\($0.name)  ·  \($0.count)" }.joined(separator: "\n"))) }
        return out + [CardSpec(.title, L("Until next week", "Bis nächste Woche"), style: .blue)]
    }

    /// Writes the cards' pictures beside `json` and the cut that plays them one after another.
    @MainActor static func write(_ cards: [CardSpec], _ size: CGSize, to json: URL) throws {
        let folder = json.deletingLastPathComponent()
        var cuts: [[String: Any]] = [], said: [String: Any] = [:], ids: Set<String> = []
        for c in cards {
            let name = try CardDraw.write(c, size, folder: folder), id = VideoProject.freeID("card", ids)
            ids.insert(id); said[name] = c.written
            cuts.append(["id": id, "source": name, "in_seconds": 0.0, "out_seconds": c.kind == .text ? 4.0 : 3.0])
        }
        try VideoProject.write(["version": "1.0", "render_runtime": "ffmpeg", "cuts": cuts,
                                "metadata": ["resolution": "\(Int(size.width))x\(Int(size.height))", "cards": said]], to: json)
    }

    /// Where to keep the new cut; nil when the person cancels.
    @MainActor static func ask() -> URL? {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]; p.nameFieldStringValue = "edit_decisions.json"
        p.message = L("Where to keep the new cut and its pictures", "Wo der neue Schnitt und seine Bilder liegen sollen")
        return p.runModal() == .OK ? p.url : nil
    }
}

/// "From data" on the start page.
struct VideoMakeMenu: View {
    let show: (String) -> Void
    @State private var what: What?
    @State private var pullRequest = false
    enum What: String, Identifiable { case news, week, compare; var id: String { rawValue } }

    var body: some View {
        Menu(L("From data", "Aus Daten")) {
            Button(L("What's new in a project …", "Neu in einem Projekt …")) { what = .news }
            Button(L("A merged pull request …", "Ein gemergter Pull-Request …")) { pullRequest = true }
            Button(L("The week as a video …", "Die Woche als Video …")) { what = .week }
            Button(L("Before and after …", "Vorher und nachher …")) { what = .compare }
        }
        .fixedSize()
        .sheet(item: $what) { VideoMakeSheet(what: $0, show: show) }
        .sheet(isPresented: $pullRequest) { PullVideoSheet(show: show) }
    }
}

private struct VideoMakeSheet: View {
    let what: VideoMakeMenu.What
    let show: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var portrait = false
    /// Every project the app lists, with the CHANGELOG.md of its folder on this Mac when there is one.
    @State private var projects: [(name: String, changelog: URL?)]?
    @State private var chosen = 0
    @State private var file: URL?
    @State private var shots: [(name: String, key: String)] = []
    @State private var before = ""
    @State private var after = ""
    @State private var labels = (L("Before", "Vorher"), L("After", "Nachher"))
    @State private var error = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch what {
            case .news: news
            case .week: Text(L("Cards with the numbers of the last seven days from the deploy history.", "Karten mit den Zahlen der letzten sieben Tage aus dem Deploy-Verlauf."))
            case .compare: compare
            }
            Picker(L("Format", "Format"), selection: $portrait) {
                Text(L("Landscape 16:9", "Querformat 16:9")).tag(false)
                Text(L("Portrait 9:16", "Hochformat 9:16")).tag(true)
            }.pickerStyle(.segmented)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Create …", "Anlegen …")) { Task { busy = true; await create(); busy = false } }.keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(16).frame(width: 460)
    }

    @ViewBuilder private var news: some View {
        if let projects, !projects.isEmpty {
            Picker(L("Project", "Projekt"), selection: Binding(get: { file == nil ? chosen : -1 }, set: { chosen = $0; file = nil })) {
                ForEach(Array(projects.enumerated()), id: \.offset) { i, p in Text(Demo.mask(p.name)).tag(i) }
                if let file { Text(Demo.mask(file.lastPathComponent)).tag(-1) }
            }
        } else {
            Text(projects == nil ? L("Looking for projects …", "Suche Projekte …")
                 : file.map { Demo.mask($0.lastPathComponent) } ?? L("The app lists no project.", "Die App führt kein Projekt."))
                .foregroundStyle(.secondary)
                .task {
                    await LocalCheckouts.shared.loadIfOld()
                    let origins = LocalCheckouts.shared.origins
                    projects = (Store.current?.allItems ?? []).map { item in
                        let u = LocalCheckout.path(for: item.repo, in: origins).map { URL(fileURLWithPath: $0).appendingPathComponent("CHANGELOG.md") }
                        return (item.name, u.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil })
                    }
                }
        }
        Button(L("Choose a changelog file …", "Changelog-Datei wählen …")) {
            file = VideoProject.pickMedia([.plainText, UTType(filenameExtension: "md") ?? .text], message: L("Choose a changelog", "Changelog wählen")).first ?? file
        }
    }

    @ViewBuilder private var compare: some View {
        // The app's own pictures of each site, for both sides at once.
        if !shots.isEmpty {
            Picker(L("Project", "Projekt"), selection: Binding(get: { shots.first { SiteShot.file($0.key, before: true).path == before }?.key ?? "" }, set: { k in
                guard !k.isEmpty else { return }
                before = SiteShot.file(k, before: true).path; after = SiteShot.file(k, before: false).path
            })) {
                Text(L("Own pictures or addresses", "Eigene Bilder oder Adressen")).tag("")
                ForEach(shots, id: \.key) { Text(Demo.mask($0.name)).tag($0.key) }
            }
        }
        Color.clear.frame(height: 0).task {
            guard !Demo.on else { return }
            shots = (Store.current?.allItems ?? []).map { (name: $0.name, key: Store.key($0)) }
                .filter { SiteShot.exists($0.key, before: true) && SiteShot.exists($0.key, before: false) }
        }
        side(L("First", "Erstes"), $before, $labels.0)
        side(L("Second", "Zweites"), $after, $labels.1)
        Text(L("A picture file or a public https address, which is opened once to take its picture.", "Eine Bilddatei oder eine öffentliche https-Adresse, die einmal geöffnet wird, um sie zu fotografieren."))
            .font(.caption).foregroundStyle(.secondary)
    }
    private func side(_ name: String, _ source: Binding<String>, _ label: Binding<String>) -> some View {
        HStack {
            TextField(name, text: source, prompt: Text(verbatim: "https://example.com"))
            Button(L("Picture …", "Bild …")) { if let u = VideoProject.pickMedia([.image], message: name).first { source.wrappedValue = u.path } }
            TextField(L("Label", "Beschriftung"), text: label).labelsHidden().frame(width: 100)
        }
    }

    private func create() async {
        error = ""
        var cards: [CardSpec] = [], pictures: [Data] = []
        switch what {
        case .news:
            let from = file ?? projects.flatMap { $0.indices.contains(chosen) ? $0[chosen].changelog : nil }
            let name = file.map { $0.deletingLastPathComponent().lastPathComponent } ?? projects.flatMap { $0.indices.contains(chosen) ? $0[chosen].name : nil }
            guard let name else { error = L("Choose a project or a changelog file.", "Wähle ein Projekt oder eine Changelog-Datei."); return }
            var found = from.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap(CardCuts.changelog)
            // No CHANGELOG.md: what waits to go live, from the commit titles.
            if found == nil, file == nil, let w = try? await Tool.json(["changelog", name, "--json"], as: CardCuts.Waiting.self, timeout: 60), !w.points.isEmpty {
                found = (L("Coming next", "Als Nächstes"), w.points)
            }
            guard let found else {
                error = L("No points found: nothing waits to go live, and there is no changelog with “## ” headings and “- ” points.",
                          "Keine Punkte gefunden: nichts wartet aufs Live-Gehen, und es gibt kein Changelog mit „## “-Überschriften und „- “-Punkten."); return
            }
            cards = CardCuts.news(Demo.mask(name), found.heading, found.points.map { Demo.on ? "…" : $0 })
        case .week:
            let d = WeekDigest.make(Journal.load(limit: 5000))
            guard !d.isEmpty else { error = L("No deploys in the last seven days.", "Keine Deploys in den letzten sieben Tagen."); return }
            cards = CardCuts.week(deploys: d.deploys, failed: d.failed, rollbacks: d.rollbacks,
                                  busiest: d.busiestWeekday.map { WeekDigest.weekdayName($0) }, projects: d.projects.map { (Demo.mask($0.name), $0.count) })
        case .compare:
            for source in [before, after] {
                guard let data = await CardCuts.picture(source.trimmingCharacters(in: .whitespaces)) else {
                    error = L("No picture from “\(source)”. Use a picture file or a public https address.", "Kein Bild von „\(source)“. Nimm eine Bilddatei oder eine öffentliche https-Adresse."); return
                }
                pictures.append(data)
            }
        }
        guard let json = CardCuts.ask() else { return }
        do {
            if what == .compare {
                cards = try CardCuts.shots(zip(pictures, [labels.0, labels.1]).map { ($0, $1) }, beside: json)
            }
            try CardCuts.write(cards, portrait ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080), to: json)
            dismiss(); show(json.path)
        } catch { self.error = error.localizedDescription }
    }
}
