// Deploy Center — a video about a merged pull request, made of cards (VideoCards.swift): a title card, the points of
// its description, and a picture before and after when two are chosen. The list comes from the GitHub CLI.

import AppKit
import SwiftUI

struct MergedPull: Decodable, Identifiable, Equatable {
    let number: Int, title: String, body: String
    var id: Int { number }
}

enum PullCards {
    /// The bullets of a pull request's description as they read: at most six, each short enough for a card.
    /// Test plans, check lists under such a heading and the lines tools add are left out.
    static func points(_ body: String) -> [String] {
        var out: [String] = [], skip = false, open = false
        for line in body.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression).components(separatedBy: .newlines) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") {
                skip = text.range(of: #"(?i)\b(test|tests|testing|checks?|checklist|how to|verification)\b"#, options: .regularExpression) != nil
                open = false
            } else if skip || text.isEmpty || text.contains("Generated with") || text.hasPrefix("Co-Authored-By") {
                open = false
            } else if let mark = line.range(of: #"^([-*]|\d+\.) +(\[[ xX]\] +)?"#, options: .regularExpression) {
                out.append(plain(String(line[mark.upperBound...]))); open = true
            } else if open, line.hasPrefix("  "), !text.hasPrefix("-"), !text.hasPrefix("*") {
                out[out.count - 1] += " " + plain(text)   // a bullet wrapped onto the next line
            } else { open = false }
        }
        return out.filter { !$0.isEmpty }.prefix(6).map { $0.count > 120 ? String($0.prefix(119)).trimmingCharacters(in: .whitespaces) + "…" : $0 }
    }
    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// The pull requests merged last in `repo` ("owner/name"), newest first.
    static func merged(_ repo: String) async throws -> [MergedPull] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Tool.searchPath
        env["GH_PROMPT_DISABLED"] = "1"
        let r = await Tool.exec("/usr/bin/env", ["gh", "pr", "list", "--repo", repo, "--state", "merged", "--limit", "20", "--json", "number,title,body"], env: env, timeout: 40)
        guard r.status == 0 else { throw CocoaError(.executableLoad) }
        return try JSONDecoder().decode([MergedPull].self, from: r.out)
    }
}

extension CardCuts {
    /// The picture behind a path or an https address.
    @MainActor static func picture(_ source: String) async -> Data? {
        if source.hasPrefix("/") {
            guard let image = NSImage(contentsOfFile: source), let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        }
        guard !Demo.on, let url = URL(string: source.contains("://") ? source : "https://" + source), url.scheme == "https", await SiteShot.allowed(url) else { return nil }
        return await SiteShot.Shooter().png(url)
    }

    /// Writes pictures beside `json` and returns their cards.
    static func shots(_ pictures: [(data: Data, label: String)], beside json: URL) throws -> [CardSpec] {
        let folder = json.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("cards"), withIntermediateDirectories: true)
        return try pictures.map { p in
            let name = "cards/shot-\(UUID().uuidString.prefix(8)).png"
            try p.data.write(to: folder.appendingPathComponent(name))
            return CardSpec(.shot, p.label, picture: name)
        }
    }
}

/// The sheet behind "A merged pull request …" (VideoCardsMake.swift).
struct PullVideoSheet: View {
    let show: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [(name: String, repo: String)]?
    @State private var chosen = 0
    @State private var pulls: [MergedPull]?
    @State private var pull: Int?
    @State private var before = ""
    @State private var after = ""
    @State private var portrait = false
    @State private var error = ""
    @State private var busy = false

    private var repo: String? { projects.flatMap { $0.indices.contains(chosen) ? $0[chosen].repo : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let projects, !projects.isEmpty {
                Picker(L("Project", "Projekt"), selection: $chosen) {
                    ForEach(Array(projects.enumerated()), id: \.offset) { i, p in Text(Demo.mask(p.name)).tag(i) }
                }
            } else {
                Text(projects == nil ? L("Looking for projects …", "Suche Projekte …") : L("No project has a repository.", "Kein Projekt hat ein Repository."))
                    .foregroundStyle(.secondary)
            }
            if let pulls {
                Picker(L("Pull request", "Pull-Request"), selection: $pull) {
                    ForEach(pulls) { p in Text(Demo.on ? "#\(p.number)" : "#\(p.number) \(p.title)").tag(Optional(p.number)) }
                }
            } else if repo != nil && error.isEmpty {
                ProgressView().controlSize(.small).accessibilityLabel(L("Reading pull requests", "Liest Pull-Requests"))
            }
            side(L("Picture before (optional)", "Bild vorher (optional)"), $before)
            side(L("Picture after (optional)", "Bild nachher (optional)"), $after)
            Picker(L("Format", "Format"), selection: $portrait) {
                Text(L("Landscape 16:9", "Querformat 16:9")).tag(false)
                Text(L("Portrait 9:16", "Hochformat 9:16")).tag(true)
            }.pickerStyle(.segmented)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Create …", "Anlegen …")) { Task { busy = true; await create(); busy = false } }.keyboardShortcut(.defaultAction).disabled(busy || pull == nil)
            }
        }
        .padding(16).frame(width: 460)
        .task {
            projects = (Store.current?.allItems ?? []).compactMap { item in
                guard let repo = item.repo.flatMap(RepoLink.normalize) else { return nil }
                return (item.name, repo)
            }
        }
        .task(id: repo) { await list() }
    }

    private func list() async {
        pulls = nil; pull = nil; error = ""
        guard let repo else { return }
        if Demo.on { pulls = []; return }
        do {
            let found = try await PullCards.merged(repo)
            if Task.isCancelled { return }
            pulls = found; pull = found.first?.number
            if found.isEmpty { error = L("No merged pull request here.", "Hier ist kein Pull-Request gemergt.") }
        } catch {
            if !Task.isCancelled { self.error = L("The pull requests could not be read. Is the GitHub CLI signed in?", "Die Pull-Requests ließen sich nicht lesen. Ist die GitHub CLI angemeldet?") }
        }
    }

    private func side(_ name: String, _ source: Binding<String>) -> some View {
        HStack {
            TextField(name, text: source, prompt: Text(verbatim: "https://example.com"))
            Button(L("Picture …", "Bild …")) { if let u = VideoProject.pickMedia([.image], message: name).first { source.wrappedValue = u.path } }
        }
    }

    private func create() async {
        error = ""
        guard let p = pulls?.first(where: { $0.number == pull }), projects?.indices.contains(chosen) == true, let name = projects?[chosen].name else { return }
        var pictures: [(data: Data, label: String)] = []
        for (source, label) in [(before, L("Before", "Vorher")), (after, L("After", "Nachher"))] {
            let source = source.trimmingCharacters(in: .whitespaces)
            if source.isEmpty { continue }
            guard let data = await CardCuts.picture(source) else {
                error = L("No picture from “\(source)”. Use a picture file or a public https address.", "Kein Bild von „\(source)“. Nimm eine Bilddatei oder eine öffentliche https-Adresse."); return
            }
            pictures.append((data, label))
        }
        guard let json = CardCuts.ask() else { return }
        do {
            var cards = CardCuts.news(Demo.mask(name), p.title, PullCards.points(p.body))
            cards.insert(contentsOf: try CardCuts.shots(pictures, beside: json), at: cards.count - 1)
            try CardCuts.write(cards, portrait ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080), to: json)
            dismiss(); show(json.path)
        } catch { self.error = error.localizedDescription }
    }
}
