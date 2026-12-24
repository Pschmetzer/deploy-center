// Deploy Center — small history-driven helpers: the cleanup journal with a monthly sum, the week-over-week
// "who eats my space?" comparison, the best time to deploy (one line from the journal's weekday × hour
// grid), "for the 4th time" for a failure cause that keeps coming back, and triggers for scheduled tasks
// (after a failure, Friday 16:00). Pure rules first (tested in tests/app/deploy-insights.swift), views after.
// Nothing here starts a deploy.

import SwiftUI

// MARK: - Cleanup journal

/// What a cleanup freed, kept on this Mac (cleanup.jsonl in Application Support); read for the month's sum.
struct CleanupEntry: Codable, Equatable {
    let at: Date
    let id: String      // the disk category ("caches", "docker" …) or "all" for "Free space"
    let kb: Int
}

enum CleanupLog {
    static var url: URL { AppDirs.support.appendingPathComponent("cleanup.jsonl") }

    static func record(id: String, kb: Int, at: Date = Date(), file: URL? = nil) {
        guard kb > 0 else { return }
        let f = file ?? url
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(CleanupEntry(at: at, id: id, kb: kb)) else { return }
        let line = data + Data("\n".utf8)
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: f) {
            defer { try? h.close() }
            _ = try? h.seekToEnd(); try? h.write(contentsOf: line)
        } else {
            FileManager.default.createFile(atPath: f.path, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }

    /// The app's own file, read again only when it changed: the card asks on every redraw.
    nonisolated(unsafe) private static var cache: (stamp: Date?, list: [CleanupEntry])?
    static func cached() -> [CleanupEntry] {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache, c.stamp == stamp { return c.list }
        let list = load()
        cache = (stamp, list)
        return list
    }

    static func load(file: URL? = nil) -> [CleanupEntry] {
        guard let text = try? String(contentsOf: file ?? url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? dec.decode(CleanupEntry.self, from: Data($0.utf8)) }
    }

    /// Freed KB per calendar month, newest month first: ("2026-12", kb).
    nonisolated static func monthly(_ list: [CleanupEntry], calendar: Calendar = .current) -> [(month: String, kb: Int)] {
        var by: [String: Int] = [:]
        for e in list {
            let c = calendar.dateComponents([.year, .month], from: e.at)
            guard let y = c.year, let m = c.month else { continue }
            by[String(format: "%04d-%02d", y, m), default: 0] += e.kb
        }
        return by.map { (month: $0.key, kb: $0.value) }.sorted { $0.month > $1.month }
    }

    /// The month's sum in one line, nil without anything freed this month.
    nonisolated static func monthLine(_ list: [CleanupEntry], now: Date = Date(), calendar: Calendar = .current) -> String? {
        let c = calendar.dateComponents([.year, .month], from: now)
        let key = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
        guard let kb = monthly(list, calendar: calendar).first(where: { $0.month == key })?.kb else { return nil }
        let n = list.filter { calendar.isDate($0.at, equalTo: now, toGranularity: .month) }.count
        return L("This month: \(DiskText.gb(kb)) freed in \(n) cleanups", "Diesen Monat: \(DiskText.gb(kb)) freigegeben in \(n) Aufräumläufen")
    }
}

// MARK: - Who eats my space? (this week against last week)

enum DiskWeekly {
    /// `skipped`: categories whose measuring ran out of time. Their number is no reading, so nothing compares with it.
    struct Snapshot: Codable, Equatable { let t: Int; let kb: [String: Int]; var skipped: [String]? = nil }
    struct Change: Equatable { let id: String; let now: Int; let before: Int; var delta: Int { now - before } }
    static let key = "diskWeeklySnapshots"

    /// Adds today's reading (at most one per 12 hours), keeps 6 weeks.
    nonisolated static func adding(_ cats: [String: Int], skipped: [String] = [], to list: [Snapshot], now: Date = Date()) -> [Snapshot] {
        let t = Int(now.timeIntervalSince1970)
        var out = list
        // The first reading of a window stays: replacing it with every later one would never keep an older one.
        if let last = out.last, t - last.t < 12 * 3600 { return out.filter { t - $0.t < 42 * 86400 } }
        out.append(Snapshot(t: t, kb: cats.filter { !skipped.contains($0.key) }, skipped: skipped.isEmpty ? nil : skipped))
        return out.filter { t - $0.t < 42 * 86400 }
    }

    /// The categories that grew since the snapshot nearest to a week ago (5 to 10 days old), biggest growth first.
    /// Nil when there is no such snapshot yet. Growth under 50 MB is noise and left out.
    nonisolated static func changes(now cats: [String: Int], snapshots: [Snapshot], at: Date = Date()) -> [Change]? {
        let t = Int(at.timeIntervalSince1970), week = 7 * 86400
        let candidates = snapshots.filter { (5 * 86400)...(10 * 86400) ~= t - $0.t }
        guard let ref = candidates.min(by: { abs(t - $0.t - week) < abs(t - $1.t - week) }) else { return nil }
        return cats.filter { ref.skipped?.contains($0.key) != true }.map { Change(id: $0.key, now: $0.value, before: ref.kb[$0.key] ?? 0) }
            .filter { $0.delta >= 50 * 1024 }.sorted { $0.delta > $1.delta }
    }

    /// What grew since the reading nearest to a day ago (12 to 48 hours old); nil when there is none.
    nonisolated static func sinceYesterday(now cats: [String: Int], snapshots: [Snapshot], at: Date = Date()) -> [Change]? {
        let t = Int(at.timeIntervalSince1970), day = 86400
        guard let ref = snapshots.filter({ (12 * 3600)...(2 * day) ~= t - $0.t })
            .min(by: { abs(t - $0.t - day) < abs(t - $1.t - day) }) else { return nil }
        return cats.filter { ref.skipped?.contains($0.key) != true }.map { Change(id: $0.key, now: $0.value, before: ref.kb[$0.key] ?? 0) }
            .filter { $0.delta >= 50 * 1024 }.sorted { $0.delta > $1.delta }
    }

    static func load(_ d: UserDefaults = .standard) -> [Snapshot] {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode([Snapshot].self, from: $0) } ?? []
    }
    static func record(_ report: DiskReport, _ d: UserDefaults = .standard, now: Date = Date()) {
        let cats = Dictionary(report.categories.map { ($0.id, $0.kb) }, uniquingKeysWith: max)
        let late = report.categories.filter { $0.timedOut == true }.map(\.id)
        if let data = try? JSONEncoder().encode(adding(cats, skipped: late, to: load(d), now: now)) { d.set(data, forKey: key) }
    }
}

/// In the disk panel: the month's cleanup sum and what grew since last week.
struct DiskInsightsCard: View {
    @ObservedObject var disk = DiskModel.shared
    var body: some View {
        let month = CleanupLog.monthLine(CleanupLog.cached())
        // A category that ran out of time now has no number to compare either.
        let cats = Dictionary((disk.report?.categories ?? []).filter { $0.timedOut != true }.map { ($0.id, $0.kb) }, uniquingKeysWith: max)
        let grew = DiskWeekly.changes(now: cats, snapshots: DiskWeekly.load())
        if month != nil || grew != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let month { Text(month).font(.callout) }
                SinceYesterdayButton(categories: cats)
                if let grew {
                    Text(L("Who eats my space? Since last week", "Wer frisst meinen Platz? Seit letzter Woche")).font(.caption).foregroundStyle(.secondary)
                    if grew.isEmpty {
                        Text(L("Nothing grew noticeably.", "Nichts ist merklich gewachsen.")).font(.callout)
                    }
                    ForEach(grew.prefix(5), id: \.id) { c in
                        HStack { Text(DiskText.name(c.id)); Spacer(); Text("+" + DiskText.gb(c.delta)).monospacedDigit() }.font(.callout)
                            .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

// MARK: - When to deploy

enum DeployAdvice {
    /// One line about the best hour to deploy, from the journal's own history: the hour of the day (all weekdays
    /// together) with the lowest failure share, with at least 3 deploys in it and 20 in all, and only when it
    /// beats the overall share. Nil otherwise: no advice from thin data.
    nonisolated static func bestTimeLine(_ list: [JournalEntry], now: Date = Date(), calendar: Calendar = .current) -> String? {
        let g = JournalStats.grid(list, calendar: calendar)
        var hours: [Int: (all: Int, failed: Int)] = [:]
        for (_, byHour) in g { for (h, v) in byHour { let o = hours[h] ?? (0, 0); hours[h] = (o.all + v.all, o.failed + v.failed) } }
        let total = hours.values.reduce(0) { $0 + $1.all }, failed = hours.values.reduce(0) { $0 + $1.failed }
        guard total >= 20 else { return nil }
        let overall = Double(failed) / Double(total)
        struct Slot { let hour: Int; let n: Int; let f: Int; let rate: Double }
        var ranked: [Slot] = []
        for (h, v) in hours where v.all >= 3 { ranked.append(Slot(hour: h, n: v.all, f: v.failed, rate: Double(v.failed) / Double(v.all))) }
        ranked.sort { (a: Slot, b: Slot) -> Bool in
            if a.rate != b.rate { return a.rate < b.rate }
            if a.n != b.n { return a.n > b.n }
            return a.hour < b.hour
        }
        guard let best = ranked.first, best.rate < overall else { return nil }
        let at = String(format: "%02d:00", best.hour)
        var line = L("Best time by your history: around \(at) (\(best.f) of \(best.n) failed).", "Beste Zeit laut deinem Verlauf: gegen \(at) Uhr (\(best.f) von \(best.n) fehlgeschlagen).")
        let h = calendar.component(.hour, from: now)
        if let cur = ranked.first(where: { $0.hour == h }), cur.rate >= overall * 1.5, cur.rate > best.rate {
            line += L(" Now is weaker (\(cur.f) of \(cur.n) failed).", " Jetzt ist es schwächer (\(cur.f) von \(cur.n) fehlgeschlagen).")
        }
        return line
    }
}

extension DeployAdvice {
    /// One sentence about the weekday that fails most, from `JournalStats.grid` (the data of the heat map):
    /// at least 20 deploys in all, at least 5 and 2 failures on that day, and a failure share of at least twice
    /// that of the other days together. Nil otherwise: no verdict from thin data. `locale` names the weekday.
    nonisolated static func weekdayLine(_ list: [JournalEntry], calendar: Calendar = .current, locale: Locale = .current) -> String? {
        let g = JournalStats.grid(list, calendar: calendar)
        var days: [Int: (all: Int, failed: Int)] = [:]
        for (w, byHour) in g { for (_, v) in byHour { let o = days[w] ?? (0, 0); days[w] = (o.all + v.all, o.failed + v.failed) } }
        let total = days.values.reduce(0) { $0 + $1.all }, failed = days.values.reduce(0) { $0 + $1.failed }
        guard total >= 20 else { return nil }
        var worst: (w: Int, n: Int, f: Int)?
        for (w, v) in days where v.all >= 5 && v.failed >= 2 {
            let rest = (all: total - v.all, failed: failed - v.failed)
            guard rest.all >= 5 else { continue }
            let own = Double(v.failed) / Double(v.all), other = Double(rest.failed) / Double(rest.all)
            guard own >= 2 * other else { continue }
            if let b = worst, Double(b.f) / Double(b.n) >= own { continue }
            worst = (w, v.all, v.failed)
        }
        guard let b = worst else { return nil }
        var named = calendar; named.locale = locale
        let day = named.weekdaySymbols[b.w - 1]
        let restAll = total - b.n, restFailed = failed - b.f
        let own = Double(b.f) / Double(b.n), other = Double(restFailed) / Double(restAll)
        if restFailed == 0 {
            return L("\(day): \(b.f) of \(b.n) deploys failed, the other days none.", "\(day): \(b.f) von \(b.n) Deploys fehlgeschlagen, an den anderen Tagen keiner.")
        }
        let times = max(2, Int((own / other).rounded()))
        return L("On \(day) \(times)× as many deploys fail as on the other days (\(b.f) of \(b.n) against \(restFailed) of \(restAll)).",
                 "Am \(day) scheitern \(times)× so viele Deploys wie an den anderen Tagen (\(b.f) von \(b.n) gegen \(restFailed) von \(restAll)).")
    }
}

// MARK: - The same cause again

extension JournalStats {
    /// For each failed entry: how many times this project failed with the same cause so far, itself included
    /// (oldest first). Entries without a cause are left out. Keyed by `JournalEntry.id`.
    nonisolated static func recurrences(_ list: [JournalEntry]) -> [String: Int] {
        var seen: [String: Int] = [:], out: [String: Int] = [:]
        for e in list.sorted(by: { $0.at < $1.at }) where e.kind == .failed {
            guard let c = cause(e.detail) else { continue }
            let k = e.platform.lowercased() + "/" + e.name + "|" + c
            seen[k, default: 0] += 1
            out[e.id] = seen[k]
        }
        return out
    }

    /// "4th time" in words, from the 3rd time on (a second one can be chance); nil below.
    nonisolated static func recurrenceText(_ n: Int) -> String? {
        guard n >= 3 else { return nil }
        // The English ordinal (3rd, 21st) has no German twin: "zum 3. Mal" is the number and a dot.
        return L("Same cause for the " + ordinal(n) + " time", "Dieselbe Ursache zum \(n). Mal")
    }
    /// 1st, 2nd, 3rd, 4th, 11th, 12th, 13th, 21st, 22nd, 23rd. Pure.
    nonisolated static func ordinal(_ n: Int) -> String {
        let h = n % 100, t = n % 10
        let suffix = (11...13).contains(h) ? "th" : t == 1 ? "st" : t == 2 ? "nd" : t == 3 ? "rd" : "th"
        return "\(n)\(suffix)"
    }
}

// MARK: - Triggers for scheduled tasks

/// Besides the clock, a task can wait for a deploy to fail. Kept in the app (the script's tasks file knows only
/// times); a trigger sends the task at most once in `cooldown`, and only for the project's own repo.
enum TaskTriggers {
    static let key = "taskFailureTriggers"
    static let cooldown: TimeInterval = 6 * 3600

    /// task id → the last time it was sent by a trigger (epoch seconds); presence of the id in `enabled` switches it on.
    static func enabled(_ d: UserDefaults = .standard) -> Set<String> { Set(d.stringArray(forKey: key) ?? []) }
    static func set(_ id: String, on: Bool, _ d: UserDefaults = .standard) {
        var s = enabled(d); if on { s.insert(id) } else { s.remove(id) }
        d.set(s.sorted(), forKey: key)
    }
    static let lastKey = "taskFailureTriggersLast"
    static func last(_ d: UserDefaults = .standard) -> [String: Double] { d.dictionary(forKey: lastKey) as? [String: Double] ?? [:] }

    /// Triggers being sent right now: a second failure meanwhile does not send them again.
    @MainActor private static var sending: Set<String> = []

    /// Which tasks a failure of a project in `repo` fires: switched on, same repo (case-insensitive), not sent within the cooldown.
    nonisolated static func due(tasks: [(id: String, repo: String, on: Bool)], failedRepo: String?, enabled: Set<String>, last: [String: Double], now: Date = Date()) -> [String] {
        guard let r = failedRepo?.lowercased(), !r.isEmpty else { return [] }
        let t = now.timeIntervalSince1970
        var out: [String] = []
        for task in tasks where task.on && enabled.contains(task.id) && task.repo.lowercased() == r {
            let sent: Double = last[task.id] ?? 0
            if t - sent >= cooldown { out.append(task.id) }
        }
        return out
    }

    /// A failure happened: sends the tasks that wait for it, through `deploys tasks run <id> --yes` (the task opens
    /// pull requests; nothing is deployed). Fire and forget; a failed send is logged.
    @MainActor static func failed(repo: String?, now: Date = Date()) {
        let d = UserDefaults.standard
        let on = enabled(d)
        guard !on.isEmpty else { return }
        Task {
            guard let st = try? await Tool.json(["tasks", "status", "--json"], as: TasksStatus.self, timeout: 30, background: true) else { return }
            let ids = due(tasks: st.tasks.map { ($0.id, $0.repo, $0.on ?? false) }, failedRepo: repo, enabled: on, last: last(d), now: now)
                .filter { !sending.contains($0) }
            guard !ids.isEmpty else { return }
            sending.formUnion(ids)
            for id in ids {
                defer { sending.remove(id) }
                do {
                    _ = try await Tool.run(["tasks", "run", id, "--yes"], timeout: 60)
                    // The pause starts only once the task went out: a failed start is tried at the next failure.
                    var l = last(d); l[id] = now.timeIntervalSince1970; d.set(l, forKey: lastKey)
                } catch { Log.write("tasks: trigger \(id) failed (\(error.localizedDescription))") }
            }
        }
    }
}

/// "Friday 16:00" for the editor: the weekly schedule it stands for.
enum TaskPresets {
    static func fridayAfternoon(_ s: TaskSchedule) -> TaskSchedule {
        var t = s; t.kind = "weekly"; t.at = "16:00"; t.date = nil; t.minute = nil; t.days = [5]; return t
    }
}
