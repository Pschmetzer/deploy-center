// Deploy Center — the health score of a project, 0-100, with the same four parts as `deploys health`
// (docs/CLI.md): failures 40, recovery 25, freshness 20, CI 15. A part without data is left out and
// the rest scaled to 100, so a missing fact never counts as good or bad. Read from this Mac's history.

import SwiftUI

enum HealthScore {
    struct Part: Equatable { let points: Double?; let max: Double }
    struct Result: Equatable, Identifiable {
        let platform: String
        let name: String
        /// nil when no part had data.
        let score: Int?
        let deploys: Int
        let failures: Int
        let openOutage: Bool
        let parts: [String: Part]
        var id: String { platform + "/" + name }
        var rating: String? { score.map { $0 >= 80 ? "good" : ($0 >= 50 ? "watch" : "poor") } }
        var ratingText: String {
            switch rating {
            case "good": return L("good", "gut")
            case "watch": return L("watch", "beobachten")
            case "poor": return L("poor", "schlecht")
            default: return L("no data", "keine Daten")
            }
        }
    }

    /// One project's score (the formula is shared/HealthFormula.swift). `ci`: green, none, pending or red.
    static func score(platform: String, name: String, entries: [JournalEntry], now: Date = Date(), days: Int = 30, ci: String? = nil) -> Result {
        let events: [HealthFormula.Event] = entries.filter { $0.platform == platform && $0.name == name }.compactMap { x in
            switch x.kind {
            case .live, .forced: return .init(x.at, .good)
            case .failed: return .init(x.at, .failed)
            case .rollback: return .init(x.at, .rollback)
            default: return nil
            }
        }
        let o = HealthFormula.score(events, now: now, days: days, ci: ci)
        return Result(platform: platform, name: name, score: o.score, deploys: o.deploys, failures: o.failures, openOutage: o.openOutage,
                      parts: o.parts.mapValues { Part(points: $0.points, max: $0.max) })
    }

    /// The score at the end of each of the last `weeks` weeks, oldest first (nil where nothing was known yet).
    static func history(platform: String, name: String, entries: [JournalEntry], now: Date = Date(), weeks: Int = 8, days: Int = 30, ci: String? = nil) -> [Double?] {
        // The project's own entries once, not once per week.
        let entries = entries.filter { $0.platform == platform && $0.name == name }
        return (0..<weeks).reversed().map { w in
            score(platform: platform, name: name, entries: entries, now: now.addingTimeInterval(-Double(w) * 7 * 86400), days: days, ci: w == 0 ? ci : nil).score.map(Double.init)
        }
    }

    /// CI per project for the score: "red" for a project whose repo has a pull request with failing checks,
    /// keyed "platform/name" in lower case. Nothing for the others: no data is better than a made-up "green".
    static func ciStates(items: [(platform: String, name: String, repo: String?)], redRepos: Set<String>) -> [String: String] {
        var out: [String: String] = [:]
        for i in items { if let r = i.repo, redRepos.contains(r.lowercased()) { out[i.platform.lowercased() + "/" + i.name] = "red" } }
        return out
    }

    /// Every project with a deploy or failure in the last 365 days, the worst first, and the average.
    static func all(_ entries: [JournalEntry], now: Date = Date(), days: Int = 30, ci: [String: String] = [:]) -> (rows: [Result], average: Int?) {
        let year = now.addingTimeInterval(-365 * 86400)
        var seen = Set<String>(), keys: [(String, String)] = []
        for x in entries where x.at >= year && !x.isHousekeeping && [.live, .forced, .failed].contains(x.kind) {
            if seen.insert(x.platform + "/" + x.name).inserted { keys.append((x.platform, x.name)) }
        }
        // Grouped once by project: every score then reads its own entries, not the whole journal.
        var byProject: [String: [JournalEntry]] = [:]
        for x in entries { byProject[x.platform + "/" + x.name, default: []].append(x) }
        let rows = keys.map { score(platform: $0.0, name: $0.1, entries: byProject[$0.0 + "/" + $0.1] ?? [], now: now, days: days, ci: ci[$0.0 + "/" + $0.1] ?? ci[$0.0.lowercased() + "/" + $0.1]) }
            .sorted { ($0.score ?? 101) != ($1.score ?? 101) ? ($0.score ?? 101) < ($1.score ?? 101) : $0.name < $1.name }
        // A project with one or two deploys says little: it does not pull the average as much as one with many.
        // Only when none has three, they all count.
        let solid = rows.filter { $0.deploys >= 3 }.compactMap(\.score)
        let s = solid.isEmpty ? rows.compactMap(\.score) : solid
        return (rows, s.isEmpty ? nil : Int((Double(s.reduce(0, +)) / Double(s.count)).rounded()))
    }
}

/// One project's line in the card.
struct HealthScoreRow: View {
    let row: HealthScore.Result
    private var label: String {
        let score: String = row.score.map { L("score \($0)", "Wert \($0)") } ?? ""
        return Demo.mask(row.name) + ", " + score + ", " + row.ratingText
    }
    var body: some View {
        HStack {
            Text(Demo.mask(row.name)).lineLimit(1)
            Spacer()
            if row.openOutage { Text(L("failure open", "Fehler offen")).font(.caption).foregroundStyle(Color.warningText) }
            Text(row.score.map(String.init) ?? "–").monospacedDigit().bold()
            Text(row.ratingText).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}

/// The four parts of one score.
struct HealthPartsView: View {
    let row: HealthScore.Result
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Demo.mask(row.name)).font(.callout.weight(.semibold))
            ForEach(["failures", "recovery", "freshness", "ci"], id: \.self) { key in
                if let p = row.parts[key] {
                    HStack(spacing: 16) {
                        Text(Self.title(key)); Spacer()
                        Text(p.points.map { "\(decimal($0)) / \(Int(p.max))" } ?? L("no data", "keine Daten")).monospacedDigit()
                    }
                    .font(.callout).accessibilityElement(children: .combine)
                }
            }
        }
        .padding(12).frame(minWidth: 220)
    }
    static func title(_ key: String) -> String {
        switch key {
        case "failures": return L("Failures", "Fehler")
        case "recovery": return L("Recovery", "Wiederherstellung")
        case "freshness": return L("Freshness", "Aktualität")
        default: return "CI"
        }
    }
}

/// The score's course over the last weeks. A week without a score is a gap in the line: the weeks keep their places.
struct ScoreSparkline: View {
    let values: [Double?]
    var body: some View {
        let v = values.compactMap { $0 }
        if v.count >= 2 {
            GeometryReader { g in
                let n = max(values.count - 1, 1)
                let point: (Int, Double) -> CGPoint = { i, x in CGPoint(x: g.size.width * CGFloat(i) / CGFloat(n), y: g.size.height * (1 - CGFloat(x / 100))) }
                Path { p in
                    for (i, x) in values.enumerated() {
                        guard let x else { continue }
                        // A line only between neighbouring weeks; a lone week is a dot.
                        let joined = i > 0 && values[i - 1] != nil
                        let alone = !joined && !(i + 1 < values.count && values[i + 1] != nil)
                        let pt = point(i, x)
                        if alone { p.addEllipse(in: CGRect(x: pt.x - 1.5, y: pt.y - 1.5, width: 3, height: 3)) }
                        else if joined, let prev = values[i - 1] { p.move(to: point(i - 1, prev)); p.addLine(to: pt) }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 60, height: 14)
            .accessibilityLabel(L("Score over the last weeks", "Wert der letzten Wochen"))
            .accessibilityValue(values.map { $0.map { String(Int($0)) } ?? L("no score", "kein Wert") }.joined(separator: ", "))
        }
    }
}

/// The card in Settings → Platforms: the average and the weakest projects.
struct HealthScoreCard: View {
    @State private var result: (rows: [HealthScore.Result], average: Int?)?
    @State private var course: [String: [Double?]] = [:]
    /// Projects whose score fell by more than 15 points within a week, by row id.
    @State private var drops: [String: Int] = [:]
    @ObservedObject private var prs = PRsWatch.shared
    @ObservedObject var store: Store
    /// Counts the journal's new lines, so a deploy that ended is scored without a new red pull request.
    @State private var appended = 0
    @State private var showAll = false
    /// The row whose points are shown.
    @State private var detail: String?

    var body: some View {
        Section(L("Health score (30 days)", "Gesundheitswert (30 Tage)")) {
            if let r = result, !r.rows.isEmpty {
                if let a = r.average {
                    Text(L("Average \(a) of 100", "Durchschnitt \(a) von 100")).font(.callout.weight(.semibold))
                }
                ForEach(r.rows.filter { drops[$0.id] != nil }) { row in
                    let n = drops[row.id] ?? 0
                    Label(L("\(Demo.mask(row.name)): down \(n) points in a week", "\(Demo.mask(row.name)): in einer Woche \(n) Punkte gefallen"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Color.warningText)
                }
                ForEach(showAll ? r.rows : Array(r.rows.prefix(5))) { row in
                    HStack {
                        HealthScoreRow(row: row); ScoreSparkline(values: course[row.id] ?? [])
                        Button { detail = row.id } label: { Image(systemName: "info.circle") }
                            .buttonStyle(.borderless).help(L("Where the points come from", "Woher die Punkte kommen"))
                            .accessibilityLabel(L("Points of \(Demo.mask(row.name))", "Punkte von \(Demo.mask(row.name))"))
                            .popover(isPresented: Binding(get: { detail == row.id }, set: { if !$0 && detail == row.id { detail = nil } })) {
                                HealthPartsView(row: row)
                            }
                    }
                    if let s = row.score, s < 80, let tip = HealthScore.tip(row) {
                        HStack {
                            Text(tip).font(.caption).foregroundStyle(.secondary)
                            Button(L("Show project", "Projekt zeigen")) { store.pendingShow = .init(name: row.name, key: nil); NotifyRouter.shared.onOpen?(nil) }
                                .buttonStyle(.link).font(.caption)
                        }
                    }
                }
                if r.rows.count > 5 {
                    Button(showAll ? L("Show the 5 weakest", "Die 5 schwächsten zeigen") : L("Show all \(r.rows.count)", "Alle \(r.rows.count) zeigen")) { showAll.toggle() }
                        .buttonStyle(.link)
                }
                Text(L("Failures 40, recovery 25, freshness 20, CI 15 points; CI counts when a pull request of the repo is red. Same formula as `deploys health`.",
                       "Fehler 40, Wiederherstellung 25, Aktualität 20, CI 15 Punkte; CI zählt, wenn ein Pull Request des Repos rot ist. Dieselbe Formel wie `deploys health`."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("No deploys in the history yet.", "Noch keine Deploys im Verlauf.")).foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Journal.didAppend)) { _ in appended += 1 }
        .task(id: "\(prs.report?.summary?.red ?? -1)/\(appended)/\(showAll)") {
            // Many deploys in a day append many lines: a new line waits two seconds, and a second one within them replaces it.
            if appended > 0 { try? await Task.sleep(nanoseconds: 2_000_000_000); if Task.isCancelled { return } }
            let red = Set((prs.report?.conflicts ?? []).filter { $0.state == "red" }.map { $0.repo.lowercased() })
            let ci = HealthScore.ciStates(items: store.items.values.flatMap { $0 }.map { ($0.platform.cli, $0.name, $0.repo) }, redRepos: red)
            let everything = showAll
            let (r, c, fell) = await Task.detached(priority: .userInitiated) {
                let entries = Journal.load(limit: .max)
                let r = HealthScore.all(entries, ci: ci)
                var c: [String: [Double?]] = [:]
                for row in everything ? r.rows : Array(r.rows.prefix(5)) {
                    c[row.id] = HealthScore.history(platform: row.platform, name: row.name, entries: entries, ci: ci[row.platform.lowercased() + "/" + row.name])
                }
                var fell: [String: Int] = [:]
                for row in r.rows {
                    let two = HealthScore.history(platform: row.platform, name: row.name, entries: entries, weeks: 2, ci: ci[row.platform.lowercased() + "/" + row.name])
                    if two.count == 2, let before = two[0], let after = two[1], before - after > 15 { fell[row.id] = Int(before - after) }
                }
                return (r, c, fell)
            }.value
            guard !Task.isCancelled else { return }
            result = r; course = c; drops = fell
        }
    }
}

extension HealthScore {
    /// "How the score goes up": the one largest deduction, in words.
    static func tip(_ r: Result) -> String? {
        let lost = r.parts.compactMap { k, p in p.points.map { (k, p.max - $0) } }.filter { $0.1 >= 1 }
        guard let top = lost.max(by: { $0.1 < $1.1 || ($0.1 == $1.1 && $0.0 > $1.0) }) else { return nil }
        let n = Int(top.1.rounded())
        switch top.0 {
        case "failures": return L("Up to +\(n): fewer failed builds", "Bis zu +\(n): weniger fehlgeschlagene Builds")
        case "recovery": return L("Up to +\(n): fix a failed build sooner", "Bis zu +\(n): fehlgeschlagene Builds schneller beheben")
        case "freshness": return L("Up to +\(n): deploy what waits", "Bis zu +\(n): Wartendes ausliefern")
        case "ci": return L("Up to +\(n): get the red pull request checks green", "Bis zu +\(n): rote Pull-Request-Prüfungen grün bekommen")
        default: return nil
        }
    }
}
