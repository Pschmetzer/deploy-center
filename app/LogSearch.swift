// Deploy Center — Search the logs of the failed projects, and group the ones that fail the same way.
// Reads only (`logs`); nothing here starts a build or a deploy.

import SwiftUI
import AppKit

enum LogGroups {
    struct Group: Equatable { var signature: String; var sample: String; var projects: [String] }
    /// `log`: which of the searched logs.
    struct Hit: Equatable { var project: String; var line: Int; var text: String; var log = 0 }

    private static let steps: [(NSRegularExpression, String)] = [
        (#"https?://\S+"#, "<url>"),
        // A path starts a word (/x, ./x, ~/x) or ends in a file name (src/a.ts): "and/or" is neither.
        (#"(?<![\w@.+\-])(?:~|\.{1,2})?/[\w@.+\-/]+|\b[\w@.\-]+(?:/[\w@.\-]+)*/[\w@\-]+\.[a-z]{1,5}\b"#, "<path>"),
        // A hash has a digit (or is long): a word such as "defaced" or "effaced" is made of hex letters only and stays.
        (#"\b(?:(?=[0-9a-f]*\d)[0-9a-f]{7,11}|[0-9a-f]{12,40})\b"#, "<hash>"),
        (#"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(\.\d+)?Z?"#, "<time>"),
        (#"\d+"#, "#"),
        (#"\s+"#, " "),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    /// An error line without what differs between projects (paths, hashes, times, numbers), so the same failure reads the same.
    static func signature(_ line: String) -> String {
        var s = LogTools.clean(line).lowercased()
        for (re, rep) in steps { s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: rep) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// Projects whose first error line has the same signature, the biggest group first. A log without an error is left out.
    static func group(_ logs: [(project: String, text: String)]) -> [Group] {
        var order: [String] = [], by: [String: Group] = [:]
        for l in logs {
            let lines = l.text.components(separatedBy: "\n").map { LogTools.clean($0) }
            guard let i = LogTools.firstErrorLine(lines) else { continue }
            let sig = signature(lines[i])
            if by[sig] == nil { by[sig] = Group(signature: sig, sample: lines[i].trimmingCharacters(in: .whitespaces), projects: []); order.append(sig) }
            if !by[sig]!.projects.contains(l.project) { by[sig]!.projects.append(l.project) }
        }
        return order.compactMap { by[$0] }.sorted { $0.projects.count > $1.projects.count }
    }

    /// The hits as one block: "project:line: text".
    static func block(_ hits: [Hit]) -> String { hits.map { "\($0.project):\($0.line): \($0.text)" }.joined(separator: "\n") }

    /// One prompt for a whole group: its projects and the first of their logs, masked by `claudePrompt`.
    static func prompt(_ g: Group, logs: [(project: String, text: String)]) -> String {
        LogTools.claudePrompt(name: g.projects.joined(separator: ", "), repo: nil, ref: nil, sha: nil, message: nil,
                              log: logs.first { g.projects.contains($0.project) }?.text ?? g.sample)
    }

    /// Lines that contain the query (every word, any case, accents ignored), at most `perProject` of each project.
    /// True when the expression finds something in `line`; gives up (false) after `deadline`, so a pattern with
    /// endless backtracking cannot hold a core for good.
    static func found(_ re: NSRegularExpression, in line: String, deadline: Date) -> Bool {
        var hit = false
        re.enumerateMatches(in: line, options: [.reportProgress], range: NSRange(line.startIndex..., in: line)) { m, flags, stop in
            if m != nil { hit = true; stop.pointee = true }
            else if flags.contains(.progress), Date() > deadline { stop.pointee = true }
        }
        return hit
    }

    /// A word with a leading "-" (`timeout -warning`) leaves out the lines that contain it; a query of only such words finds nothing.
    /// `seconds`: how long an own expression may search in all (the words search is quick and not limited).
    static func search(_ query: String, in logs: [(project: String, text: String)], perProject: Int = 20, regex: Bool = false, seconds: Double = 5) -> [Hit] {
        let deadline = Date().addingTimeInterval(seconds)
        let all = paletteFold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let words = regex ? all : all.filter { !($0.hasPrefix("-") && $0.count > 1) }
        let excluded = regex ? [] : all.filter { $0.hasPrefix("-") && $0.count > 1 }.map { String($0.dropFirst()) }
        guard !words.isEmpty else { return [] }
        let re = regex ? try? NSRegularExpression(pattern: query, options: .caseInsensitive) : nil
        if regex && re == nil { return [] }
        var out: [Hit] = []
        for (at, l) in logs.enumerated() {
            var n = 0
            for (i, raw) in l.text.components(separatedBy: "\n").enumerated() {
                let line = LogTools.clean(raw)
                if let re {
                    if Date() > deadline { return out }
                    guard found(re, in: line, deadline: deadline) else { continue }
                } else {
                    let folded = paletteFold(line)
                    guard words.allSatisfy({ folded.contains($0) }), !excluded.contains(where: { folded.contains($0) }) else { continue }
                }
                out.append(Hit(project: l.project, line: i + 1, text: line.trimmingCharacters(in: .whitespaces), log: at))
                n += 1; if n >= perProject { break }
            }
        }
        return out
    }
}

/// When each error signature was first seen on this Mac; kept 30 days after it was last seen.
enum LogFirstSeen {
    static let key = "logFirstSeen"
    static func update(_ held: [String: [Double]], signatures: [String], now: Double) -> [String: [Double]] {
        var out = held.filter { $0.value.count == 2 && now - $0.value[1] < 30 * 86400 }
        for s in signatures { out[s] = [out[s]?.first ?? now, now] }
        return out
    }
    static func record(_ signatures: [String], _ d: UserDefaults = .standard, now: Date = Date()) -> [String: Date] {
        let new = update(d.dictionary(forKey: key) as? [String: [Double]] ?? [:], signatures: signatures, now: now.timeIntervalSince1970)
        d.set(new, forKey: key)
        return new.compactMapValues { $0.first.map(Date.init(timeIntervalSince1970:)) }
    }
}

/// The logs read before, per project: an unchanged last failure is not read again on "Reload".
@MainActor enum LogCache {
    private static var held: [String: (stamp: String, text: String)] = [:]
    /// What changes with a new build; nil (nothing to tell by) is never cached.
    nonisolated static func stamp(latestId: String?, lastAt: Date?) -> String? {
        guard latestId != nil || lastAt != nil else { return nil }
        return "\(latestId ?? "")|\(lastAt?.timeIntervalSince1970 ?? 0)"
    }
    static func text(_ key: String, stamp: String?) -> String? {
        guard let stamp, let h = held[key], h.stamp == stamp else { return nil }
        return h.text
    }
    /// Oldest first: past `limit` logs the oldest go, so the full texts do not pile up while the app runs for weeks.
    private static var order: [String] = []
    static let limit = 40
    static func put(_ key: String, stamp: String?, text: String) {
        guard let stamp, !text.isEmpty else { return }
        held[key] = (stamp, text)
        order.removeAll { $0 == key }; order.append(key)
        while order.count > limit { held[order.removeFirst()] = nil }
    }
}

struct LogSearchView: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var logs: [(project: String, text: String)] = []
    @State private var loading = true
    /// Also the newest build of the projects that did not fail: where a warning shows before anything breaks.
    @State private var everyProject = false
    static let newestLimit = 30
    @State private var query = ""
    @State private var regex = false
    /// Only builds of the last so many hours; 0 is any time.
    @State private var hours = 0

    private func inWindow(_ hit: LogGroups.Hit) -> Bool {
        guard hours > 0 else { return true }
        guard sources.indices.contains(hit.log), let at = sources[hit.log].lastAt else { return false }
        return Date().timeIntervalSince(at) <= Double(hours) * 3600
    }
    /// The logs of the chosen time span, for the groups.
    private var windowLogs: [(project: String, text: String)] {
        var out = logs
        if hours > 0, sources.count == logs.count {
            let cut = Date().addingTimeInterval(-Double(hours) * 3600)
            out = logs.indices.filter { (sources[$0].lastAt ?? .distantPast) >= cut }.map { logs[$0] }
        }
        return only.isEmpty ? out : out.filter { only.contains($0.project) }
    }
    /// "Only these projects" of an error group; empty is all.
    @State private var only: Set<String> = []
    /// Grouped off the main thread, once per read and filter; nil until the first time.
    @State private var groups: [LogGroups.Group]?
    private var groupKey: String { "\(hours)|\(only.sorted())|\(readAt?.timeIntervalSince1970 ?? 0)" }
    @State private var unreadable = 0
    @State private var readAt: Date?
    @FocusState private var searchFocused: Bool
    @AppStorage("demoMode") private var demoMode = false

    /// The failed rows, taken once per read (`shown` runs for every line and every match).
    @State private var failed: [Item] = []
    @State private var firstSeen: [String: Date] = [:]
    /// The project of each log read, and the hit whose log is open.
    @State private var sources: [Item] = []
    @State private var opened: Opened?
    private struct Opened: Identifiable { let item: Item; let line: Int; var id: String { "\(item.id)|\(line)" } }
    /// The hits, searched off the main thread (a pattern can backtrack for a long time), and what they were for.
    @State private var found: [LogGroups.Hit] = []
    @State private var foundFor = ""
    private var searchKey: String { "\(query)|\(regex)|\(everyProject)|\(readAt?.timeIntervalSince1970 ?? 0)" }
    private func shown(_ s: String) -> String { Demo.scrub(LogTools.maskSecrets(s), items: failed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(everyProject ? L("Newest builds", "Neueste Builds") : L("Failed builds", "Fehlgeschlagene Builds")).font(.headline)
                Spacer()
                Button(L("Reload", "Neu laden")) { Task { loading = true; await load() } }.disabled(loading)
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Picker(L("Search in", "Suchen in"), selection: $everyProject) {
                Text(L("Failed", "Fehlgeschlagene")).tag(false)
                Text(L("Newest \(Self.newestLimit), successful too", "Neueste \(Self.newestLimit), auch erfolgreiche")).tag(true)
            }
            .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 8).disabled(loading)
            .onChange(of: everyProject) { _, _ in loading = true; Task { await load() } }
            TextField(L("Search the logs", "Logs durchsuchen"), text: $query)
                .textFieldStyle(.roundedBorder).padding(.horizontal, 16).padding(.bottom, 10)
                .focused($searchFocused)
                .accessibilityLabel(L("Search the logs", "Logs durchsuchen"))
            HStack {
                Toggle(L("Regular expression", "Regulärer Ausdruck"), isOn: $regex).toggleStyle(.checkbox)
                Spacer()
                Picker(L("Built", "Gebaut"), selection: $hours) {
                    Text(L("Any time", "Jederzeit")).tag(0)
                    Text(L("Last 24 hours", "Letzte 24 Stunden")).tag(24)
                    Text(L("Last 7 days", "Letzte 7 Tage")).tag(168)
                }.fixedSize()
            }.padding(.horizontal, 16).padding(.bottom, 8)
            if regex && !query.isEmpty && (try? NSRegularExpression(pattern: query)) == nil {
                Text(L("This is not a regular expression.", "Das ist kein regulärer Ausdruck.")).font(.caption).foregroundStyle(Color.warningText).padding(.horizontal, 16)
            }
            if !only.isEmpty {
                HStack(spacing: 8) {
                    Text(L("Only " + plural(only.count, "project", "projects"), "Nur " + plural(only.count, "Projekt", "Projekte"))).font(.caption)
                    Button(L("Show all", "Alle zeigen")) { only = [] }.buttonStyle(.link).font(.caption)
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            Color.clear.frame(height: 0).task(id: groupKey) {
                let all = windowLogs
                let g = await Task.detached(priority: .userInitiated) { LogGroups.group(all) }.value
                if !Task.isCancelled, readAt != nil { groups = g }
            }
            Color.clear.frame(height: 0).task(id: searchKey) {
                // A pause between keystrokes: not one search per letter.
                if !query.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
                if Task.isCancelled { return }
                let key = searchKey, text = query, all = logs, pattern = regex
                let hits = await Task.detached(priority: .userInitiated) { LogGroups.search(text, in: all, regex: pattern) }.value
                if !Task.isCancelled { found = hits; foundFor = key }
            }
            Divider()
            if loading {
                ProgressView(L("Reading the logs …", "Lese die Logs …")).padding(24).frame(maxWidth: .infinity)
            } else if logs.isEmpty {
                Text(everyProject ? L("No build log could be read.", "Kein Build-Log war lesbar.")
                     : L("No project has failed, so there is nothing to search.", "Kein Projekt ist fehlgeschlagen, also gibt es nichts zu durchsuchen."))
                    .foregroundStyle(.secondary).padding(24).frame(maxWidth: .infinity)
            } else {
                List {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        if groups?.isEmpty == true {
                            Text(L("No error line found in these logs.", "In diesen Logs steht keine Fehlerzeile.")).foregroundStyle(.secondary)
                        }
                        ForEach(groups ?? [], id: \.signature) { g in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shown(g.sample)).font(.system(.caption, design: .monospaced)).lineLimit(3).textSelection(.enabled)
                                Text(L("\(g.projects.count) projects: ", "\(g.projects.count) Projekte: ") + g.projects.map(shown).joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let at = firstSeen[g.signature] {
                                    Text(L("First seen \(uiDate(at))", "Zuerst gesehen am \(uiDate(at))")).font(.caption).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 12) {
                                    CopyButton(title: L("Copy error line", "Fehlerzeile kopieren")) { shown(g.sample) }.buttonStyle(.link).font(.caption)
                                    CopyButton(title: L("Copy as prompt", "Als Prompt kopieren")) { shown(LogGroups.prompt(g, logs: logs)) }
                                        .buttonStyle(.link).font(.caption)
                                    let same = failed.filter { $0.failed && g.projects.contains($0.name) && store.canFixWithClaude($0) }
                                    if !same.isEmpty && !store.observer {
                                        Button(same.count == 1 ? L("Fix with Claude", "Mit Claude beheben")
                                                               : L("Fix all \(same.count) with Claude", "Alle \(same.count) mit Claude beheben")) {
                                            Task { for i in same { await store.fixWithClaude(i) } }
                                        }
                                        .buttonStyle(.link).font(.caption).disabled(same.contains { store.autofixBusy($0) })
                                    }
                                    if (groups?.count ?? 0) > 1 {
                                        Button(L("Only these projects", "Nur diese Projekte")) { only = Set(g.projects) }
                                            .buttonStyle(.link).font(.caption)
                                    }
                                }
                            }
                            .accessibilityElement(children: .contain)
                        }
                    } else {
                        let hits = (foundFor == searchKey ? found : []).filter { inWindow($0) && (only.isEmpty || only.contains($0.project)) }
                        if foundFor != searchKey { ProgressView(L("Searching …", "Suche läuft …")).controlSize(.small) }
                        else if hits.isEmpty { Text(L("Nothing found.", "Nichts gefunden.")).foregroundStyle(.secondary) }
                        if Dictionary(grouping: hits, by: \.project).values.contains(where: { $0.count >= 20 }) {
                            Text(L("Showing at most 20 lines per project; narrow the search to see more.", "Es werden höchstens 20 Zeilen je Projekt gezeigt; Suche eingrenzen für mehr."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !hits.isEmpty {
                            CopyButton(title: L("Copy all lines", "Alle Zeilen kopieren")) { shown(LogGroups.block(hits)) }.buttonStyle(.link).font(.caption)
                        }
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, h in
                            Button {
                                if sources.indices.contains(h.log) { opened = Opened(item: sources[h.log], line: h.line) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shown(h.text)).font(.system(.caption, design: .monospaced)).lineLimit(3)
                                    Text("\(shown(h.project)) · " + L("line \(h.line)", "Zeile \(h.line)")).font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(L("Open the log at this line", "Log an dieser Zeile öffnen"))
                            .contextMenu {
                                Button(L("Show in log", "Im Log zeigen")) { if sources.indices.contains(h.log) { opened = Opened(item: sources[h.log], line: h.line) } }
                                Button(L("Copy the line", "Zeile kopieren")) { Pasteboard.copy(shown(h.text)) }
                            }
                        }
                    }
                }
                if let readAt {
                    Divider()
                    Text(L("Read at \(uiTime(readAt))", "Gelesen um \(uiTime(readAt))")
                         + " · " + L("last \(Self.linesPerProject) lines per project", "letzte \(Self.linesPerProject) Zeilen je Projekt")
                         + (unreadable > 0 ? " · " + L("\(plural(unreadable, "log", "logs")) could not be read", "\(plural(unreadable, "Log", "Logs")) nicht lesbar") : ""))
                        .font(.caption).foregroundStyle(unreadable > 0 ? Color.warningText : Color.secondary).padding(8)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .task { searchFocused = true; await load() }
        .sheet(item: $opened) { o in BuildLog(store: store, item: o.item, line: o.line) }
    }

    /// How much of each log is read; the footer says it, so "Nothing found." is not taken for the whole log.
    static let linesPerProject = 2000

    private func load() async {
        var got: [(project: String, text: String)] = [], from: [Item] = []
        var bad = 0
        // `failed` is what was read (the name is used to scrub what is shown): failed rows, or the newest builds.
        let rows: [Item] = everyProject
            ? Array(store.allItems.filter { $0.lastAt != nil || $0.latestId != nil }
                .sorted { ($0.lastAt ?? .distantPast) > ($1.lastAt ?? .distantPast) }.prefix(Self.newestLimit))
            : store.allItems.filter { $0.failed }
        failed = rows
        let keys = rows.map { "\($0.platform.cli)|\($0.id)" }
        let stamps = rows.map { LogCache.stamp(latestId: $0.latestId, lastAt: $0.lastAt) }
        var texts = keys.indices.map { LogCache.text(keys[$0], stamp: stamps[$0]) }
        let ask = texts.indices.filter { texts[$0] == nil }
        let read = await LogRead.all(ask.map { [rows[$0].platform.cli, "logs", rows[$0].id, "\(Self.linesPerProject)"] })
        for (n, t) in zip(ask, read) {
            texts[n] = t
            if let t { LogCache.put(keys[n], stamp: stamps[n], text: t) }
        }
        for (i, t) in zip(rows, texts) {
            if let t { got.append((i.name, t)); from.append(i) } else { bad += 1 }
        }
        only = []; groups = nil
        sources = from; logs = got; firstSeen = everyProject ? [:] : LogFirstSeen.record(LogGroups.group(got).map(\.signature)); unreadable = bad; readAt = Date(); loading = false
    }
}
