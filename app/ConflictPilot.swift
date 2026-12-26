// Deploy Center — Conflict pilot (`deploys conflicts`, lib/x-conflicts.sh): open pull requests that change the same
// files, with a suggested merge order, in Settings → Deploy. A click on "Check" runs the read. Only a display: nothing
// is held back, merged, closed or rebased from here.

import SwiftUI
import AppKit

struct ConflictOverlap: Decodable, Equatable { let number: Int; let files: [String] }
struct ConflictPR: Decodable, Equatable, Identifiable {
    let number: Int
    let title: String
    let url: String
    let lines: Int
    let partial: Bool
    let draft: Bool
    let overlaps: [ConflictOverlap]
    var id: Int { number }
}
struct ConflictHotFile: Decodable, Equatable { let file: String; let prs: Int }
struct ConflictRepo: Decodable, Equatable, Identifiable {
    let repo: String
    let order: [Int]
    let hotFiles: [ConflictHotFile]
    let prs: [ConflictPR]
    var id: String { repo }
}

struct ConflictHotEntry: Decodable, Equatable, Identifiable {
    let repo: String
    let file: String
    let conflicts: Int
    let percent: Int
    var id: String { repo + " " + file }
}
/// What `deploys conflicts hot --json` prints.
struct ConflictHot: Decodable, Equatable {
    let days: Int
    let total: Int
    let share: Int
    let files: [ConflictHotEntry]
}

enum ConflictPilot {
    static func parseHot(_ data: Data?) -> ConflictHot? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ConflictHot.self, from: data)
    }

    /// The line above the files of the month; nil while nothing is noted. Pure.
    static func hotSummary(_ h: ConflictHot) -> String? {
        if h.total == 0 { return nil }
        if h.files.count == 1 { return L("One file causes \(h.share) % of the conflicts of the last \(h.days) days.", "Eine Datei verursacht \(h.share) % der Konflikte der letzten \(h.days) Tage.") }
        return L("These \(h.files.count) files cause \(h.share) % of the conflicts of the last \(h.days) days.", "Diese \(h.files.count) Dateien verursachen \(h.share) % der Konflikte der letzten \(h.days) Tage.")
    }

    /// The list `deploys conflicts --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [ConflictRepo]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([ConflictRepo].self, from: data)
    }

    /// The suggested order as "#11 → #10". Pure.
    static func order(_ r: ConflictRepo) -> String { r.order.map { "#\($0)" }.joined(separator: " → ") }

    /// What a pull request shares with others, in words. Pure.
    static func shares(_ p: ConflictPR) -> String {
        let with = p.overlaps.map { "#\($0.number)" }.joined(separator: ", ")
        let files = Array(Set(p.overlaps.flatMap(\.files))).sorted()
        let shown = files.prefix(2).joined(separator: ", ")
        let more = files.count > 2 ? L(" and \(files.count - 2) more", " und \(files.count - 2) weitere") : ""
        return L("shares \(shown)\(more) with \(with)", "teilt \(shown)\(more) mit \(with)")
    }

    /// The headline after a check. Pure.
    static func summary(_ repos: [ConflictRepo]) -> String {
        let n = repos.reduce(0) { $0 + $1.prs.count }
        switch n {
        case 0: return L("No two open pull requests change the same file.", "Keine zwei offenen Pull Requests ändern dieselbe Datei.")
        case 1: return L("1 pull request shares files with another.", "1 Pull Request teilt Dateien mit einem anderen.")
        default: return L("\(n) pull requests share files with others.", "\(n) Pull Requests teilen Dateien mit anderen.")
        }
    }
}

struct ConflictPilotCard: View {
    @State private var list: [ConflictRepo]?
    @State private var checking = false
    @State private var failed: String?
    @State private var hot: ConflictHot?
    @State private var asking: ConflictHotEntry?
    @State private var note: String?

    var body: some View {
        Section(L("Pull requests in each other's way", "Pull Requests, die sich in die Quere kommen")) {
            HStack {
                Text(list.map { ConflictPilot.summary($0) }
                     ?? L("Open pull requests that change the same files, with an order to merge them in.",
                          "Offene Pull Requests, die dieselben Dateien ändern, mit einer Reihenfolge zum Mergen."))
                    .font(.callout).foregroundStyle(list == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the pull requests. In the terminal: deploys conflicts", "Die Pull Requests ließen sich nicht lesen. Im Terminal: deploys conflicts"), why: why) { await check() }
            }
            ForEach(list ?? []) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask(r.repo)).font(.callout.weight(.semibold))
                    Text(L("Suggested order: ", "Vorschlag: ") + ConflictPilot.order(r)).font(.caption)
                    ForEach(r.prs) { p in
                        HStack {
                            Text("#\(p.number) \(Demo.mask(p.title)) · \(ConflictPilot.shares(p))").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let url = URL(string: p.url), !Demo.on { Button(L("Open", "Öffnen")) { NSWorkspace.shared.open(url) }.controlSize(.small) }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if let h = hot, let line = ConflictPilot.hotSummary(h) {
                Text(line).font(.callout.weight(.semibold))
                ForEach(h.files) { f in
                    HStack {
                        Text("\(f.percent) % · \(Demo.mask(f.repo)) · \(Demo.mask(f.file))").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if !Demo.on { Button(L("Task: split file", "Aufgabe: Datei aufteilen")) { asking = f }.controlSize(.small) }
                    }
                }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            if let l = list, !l.isEmpty {
                Text(L("A suggestion only: nothing is held back, merged or rebased from here.", "Nur ein Vorschlag: von hier aus wird nichts zurückgehalten, gemergt oder rebased."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await loadHot() }
        .confirmationDialog(L("Start a Claude session that splits this file?", "Eine Claude-Sitzung starten, die diese Datei aufteilt?"),
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { f in
            Button(L("Start session", "Sitzung starten")) { Task { await split(f) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { f in
            Text("\(f.repo) · \(f.file)")
        }
    }

    private func loadHot() async {
        let a = await Tool.answer(["conflicts", "hot", "--json"], timeout: 30)
        hot = ConflictPilot.parseHot(a.data)
    }

    private func split(_ f: ConflictHotEntry) async {
        note = L("Handing out the task …", "Die Aufgabe wird verteilt …")
        do {
            _ = try await Tool.run(["conflicts", "split", f.repo, f.file, "--yes"], timeout: 180)
            note = L("Task handed out; All Sessions shows it, or it waits for room.", "Aufgabe verteilt; „Alle Sitzungen“ zeigt sie, sonst wartet sie auf einen freien Platz.")
        } catch {
            note = (error as? ToolError)?.message ?? error.localizedDescription
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["conflicts", "--json"], timeout: 180)
        let parsed = ConflictPilot.parse(a.data)
        list = parsed; failed = parsed == nil ? a.why : nil
        await loadHot()
        checking = false
    }
}
