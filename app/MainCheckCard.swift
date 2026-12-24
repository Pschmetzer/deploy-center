// Deploy Center — Main check (`deploys main-check`, lib/x-main-check.sh): is the newest main still type-correct after
// the merges? The card shows the last results and, when a main is red, the pull requests merged since the last green
// one as suspects. A warning only, never a gate. "Check now" runs the typecheck on this Mac (heavy: only on a click).

import SwiftUI
import AppKit

struct MainCheckEntry: Decodable, Equatable {
    struct Suspect: Decodable, Equatable { let pr: Int; let title: String }
    let sha: String
    let ok: Bool
    let at: Int
    let suspects: [Suspect]
}

enum MainCheck {
    /// The object `deploys main-check status --json` prints, by repo; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [String: MainCheckEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([String: MainCheckEntry].self, from: data)
    }

    /// The headline for the results. Pure.
    static func summary(_ r: [String: MainCheckEntry]) -> String {
        let red = r.values.filter { !$0.ok }.count
        if r.isEmpty { return L("No main was checked yet.", "Noch kein main geprüft.") }
        if red == 0 { return L("Main is green everywhere.", "Main ist überall grün.") }
        return red == 1 ? L("Main is red in 1 repo.", "Main ist in 1 Repo rot.") : L("Main is red in \(red) repos.", "Main ist in \(red) Repos rot.")
    }

    /// The suspects of a red main in words. Pure.
    static func suspects(_ e: MainCheckEntry) -> String {
        if e.suspects.isEmpty { return L("No merged pull request could be named.", "Kein gemergter Pull Request ließ sich nennen.") }
        return L("Suspects: ", "Verdächtige: ") + e.suspects.prefix(5).map { "#\($0.pr)" }.joined(separator: ", ")
    }

    /// The pull request's page, for a suspect. Nil when the repo name is not owner/name. Pure.
    static func prURL(repo: String, pr: Int) -> URL? {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) } }) else { return nil }
        return URL(string: "https://github.com/\(repo)/pull/\(pr)")
    }
}

struct MainCheckCard: View {
    @State private var results: [String: MainCheckEntry]?
    @State private var checking = false
    @State private var note: String?

    var body: some View {
        Section(L("Is main still green?", "Ist main noch grün?")) {
            HStack {
                Text(results.map { MainCheck.summary($0) }
                     ?? L("After merges: does the newest main still pass its typecheck? A warning only.", "Nach Merges: besteht der neueste main noch die Typprüfung? Nur eine Warnung."))
                    .font(.callout).foregroundStyle(results == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check now", "Jetzt prüfen")) { Task { await run() } }.disabled(checking)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            ForEach((results ?? [:]).sorted { $0.key < $1.key }, id: \.key) { repo, e in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Demo.mask(repo)) · " + (e.ok ? L("green", "grün") : L("red", "rot"))).font(.callout)
                    if !e.ok {
                        if e.suspects.isEmpty { Text(MainCheck.suspects(e)).font(.caption).foregroundStyle(Color.warningText) }
                        else {
                            Text(L("Suspects:", "Verdächtige:")).font(.caption).foregroundStyle(Color.warningText)
                            ForEach(e.suspects.prefix(5), id: \.pr) { s in
                                if let url = MainCheck.prURL(repo: repo, pr: s.pr) { Link("#\(s.pr) \(s.title)", destination: url).font(.caption).lineLimit(1) }
                                else { Text("#\(s.pr) \(s.title)").font(.caption).lineLimit(1) }
                            }
                        }
                        Button(L("Copy the job", "Auftrag kopieren")) { Task { await copyJob(repo) } }
                            .controlSize(.small).accessibilityHint(L("Copies the job for a fix to the clipboard", "Kopiert den Auftrag für einen Fix in die Zwischenablage"))
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if results?.values.contains(where: { !$0.ok }) == true {
                Text(L("The job for a fix: deploys main-check prompt <owner/name>. Nothing is held back or reverted.", "Der Auftrag für einen Fix: deploys main-check prompt <owner/name>. Nichts wird zurückgehalten oder zurückgedreht."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await load() }
    }

    private func load() async { results = MainCheck.parse(try? await Tool.run(["main-check", "status", "--json"], timeout: 30)) }

    /// `deploys main-check prompt <repo>` onto the clipboard; a failure is said, not silent.
    private func copyJob(_ repo: String) async {
        note = nil
        guard let data = try? await Tool.run(["main-check", "prompt", repo], timeout: 60), let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            note = L("The job could not be made: deploys main-check prompt \(repo)", "Der Auftrag ließ sich nicht erstellen: deploys main-check prompt \(repo)"); return
        }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        note = L("Job for \(repo) copied.", "Auftrag für \(repo) kopiert.")
    }

    private func run() async {
        checking = true; note = nil
        _ = try? await Tool.run(["main-check"], timeout: 1800)
        await load()
        note = L("Checked. When the Mac is busy, nothing runs: deploys main-check --force.", "Geprüft. Ist der Mac ausgelastet, läuft nichts: deploys main-check --force.")
        checking = false
    }
}
