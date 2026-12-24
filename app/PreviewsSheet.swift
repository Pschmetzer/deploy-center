// Deploy Center — every preview in one window (`deploys preview-links --all --json`, lib/x-preview-links.sh): project, pull
// request, branch and age per row, with a search field, "Open", "Copy link" and "Selected as Markdown". Reads only; it
// never starts a preview. Opened from the command palette ("Show all previews …").

import SwiftUI
import AppKit

enum PreviewsList {
    /// The rows a search keeps: every word must be in the project, platform, pull request, branch or address. Pure.
    static func filter(_ links: [PreviewLink], query: String) -> [PreviewLink] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return links }
        return links.filter { l in
            let hay = [l.project, l.platform, l.pr.map { "#\($0) \($0)" } ?? "", l.branch ?? "", l.url].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// Newest first; a row without a time goes last. Pure.
    static func sorted(_ links: [PreviewLink]) -> [PreviewLink] {
        links.enumerated().sorted { a, b in
            let x = a.element.at ?? -1, y = b.element.at ?? -1
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    /// The age of a row ("2 hours ago"), or "" when the host gave no time. Pure.
    static func age(_ l: PreviewLink, now: Date = Date()) -> String {
        guard let at = l.at, at > 0 else { return "" }
        return Row.ago(min(Date(timeIntervalSince1970: at), now))
    }

    /// The text when nothing is listed: no previews at all, or none for the search. Pure.
    static func emptyText(total: Int, query: String) -> String {
        total == 0 ? L("No previews found.", "Keine Vorschauen gefunden.")
                   : L("No preview matches “\(query)”.", "Keine Vorschau passt zu „\(query)“.")
    }
}

struct PreviewsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var links: [PreviewLink] = []
    @State private var loading = true
    @State private var failure: String?
    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var note: String?

    private var shown: [PreviewLink] { PreviewsList.filter(links, query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Previews", "Vorschauen")).font(.title3.bold())
                Spacer()
                if loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Reload", "Neu laden")) { Task { await load() } }.disabled(loading)
            }
            TextField(L("Search project, pull request or branch", "Projekt, Pull Request oder Branch suchen"), text: $query)
                .textFieldStyle(.roundedBorder)
            if let failure {
                ErrorText(failure)
            } else if loading && links.isEmpty {
                Text(L("Looking for previews … (the hosts can take up to two minutes)", "Suche Vorschauen … (die Hosts brauchen bis zu zwei Minuten)"))
                    .foregroundStyle(.secondary)
            } else if shown.isEmpty {
                Text(PreviewsList.emptyText(total: links.count, query: query)).foregroundStyle(.secondary)
            } else {
                List(shown, id: \.url, selection: $selection) { l in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Demo.mask(l.project)).font(.callout.bold()).lineLimit(1)
                            Text([l.pr.map { "PR #\($0)" }, l.branch, l.platform].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Text(PreviewsList.age(l)).font(.caption).foregroundStyle(.secondary)
                        Button(L("Open", "Öffnen")) { open(l) }.font(.caption)
                        Button(L("Copy link", "Link kopieren")) { Pasteboard.copy(l.url); note = L("Link copied", "Link kopiert") }.font(.caption)
                    }
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 200)
            }
            HStack {
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(L("Selected as Markdown", "Ausgewählte als Markdown")) {
                    let picked = shown.filter { selection.contains($0.url) }
                    Pasteboard.copy(PreviewLinks.markdown(picked))
                    note = L("\(picked.count) copied as Markdown", "\(picked.count) als Markdown kopiert")
                }.disabled(selection.isEmpty || shown.allSatisfy { !selection.contains($0.url) })
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 360)
        .task { await load() }
    }

    private func open(_ l: PreviewLink) {
        guard let u = URL(string: l.url), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else {
            note = L("This address cannot be opened.", "Diese Adresse lässt sich nicht öffnen."); return
        }
        NSWorkspace.shared.open(u)
    }

    private func load() async {
        loading = true; failure = nil
        defer { loading = false }
        do {
            let data = try await Tool.run(["preview-links", "--all", "--json"], timeout: 120)
            links = PreviewsList.sorted(PreviewLinks.parse(data))
            selection = selection.intersection(Set(links.map(\.url)))
        } catch {
            let reason = (error as? ToolError)?.message ?? error.localizedDescription
            failure = PreviewLinks.failureToast(reason)
        }
    }
}
