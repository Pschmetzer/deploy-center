// Deploy Center — the speed mode's live window: its status on top, then what it does as it happens (the speed journal,
// speed-journal/<day>.jsonl in the config folder, written by lib/x-speed.sh). Opened by the bolt in the main window's
// header. Read straight from the file every 2 seconds while the window is open, no script calls; days stay readable.

import SwiftUI
import AppKit

/// One line of the speed journal. Every field but `at` is optional, so older or newer lines still decode.
struct SpeedJournalEntry: Decodable, Identifiable, Equatable {
    let at: Double
    let kind: String?
    let text: String?
    let repo: String?
    let pr: Int?
    let url: String?
    let result: String?
    var id: String { "\(at)|\(kind ?? "")|\(repo ?? "")|\(pr ?? 0)|\(text ?? "")" }
}

/// Pure: reading the journal and how a line looks.
enum SpeedJournal {
    static var dir: URL { QuitApps.configDir.appendingPathComponent("speed-journal") }

    static func file(for day: Date) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return dir.appendingPathComponent(f.string(from: day) + ".jsonl")
    }

    /// The days that have a journal, newest first.
    static func days() -> [Date] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".jsonl") }.compactMap { f.date(from: String($0.dropLast(6))) }.sorted(by: >)
    }

    /// The lines of a file, newest first, at most `limit`. Broken lines are skipped.
    static func parse(_ data: Data, limit: Int = 1500) -> [SpeedJournalEntry] {
        let dec = JSONDecoder()
        let lines = data.split(separator: UInt8(ascii: "\n")).suffix(limit)
        return lines.compactMap { try? dec.decode(SpeedJournalEntry.self, from: Data($0)) }.reversed()
    }

    static func icon(_ e: SpeedJournalEntry) -> (String, Color) {
        switch (e.kind ?? "", e.result ?? "") {
        case ("merge", "merged"): return ("checkmark.circle.fill", Color.good)
        case (_, "failed"): return ("xmark.octagon.fill", .red)
        case ("resolve", _), ("update", _): return ("arrow.triangle.merge", .blue)
        case ("deploy", _): return ("paperplane.fill", .purple)
        case ("autofix", _): return ("wrench.and.screwdriver.fill", .orange)
        case ("focus", _): return ("moon.zzz.fill", .indigo)
        default: return ("bolt.fill", .secondary)
        }
    }

    /// What a line says in demo mode: a pull request's title is hidden behind a plain word for what happened,
    /// everything else loses links, paths and names. Pure.
    static func demoText(_ e: SpeedJournalEntry, words: Set<String>, demo: Bool = Demo.on) -> String {
        let t = e.text ?? ""
        guard demo, !t.isEmpty else { return t }
        guard e.pr != nil || e.kind == "merge" else { return Demo.text(t, words: words, demo: true) }
        switch (e.kind ?? "", e.result ?? "") {
        case (_, "failed"): return L("Pull request failed", "Pull Request fehlgeschlagen")
        case ("merge", _): return L("Pull request merged", "Pull Request gemergt")
        case ("resolve", _): return L("Pull request conflicts resolved", "Konflikte im Pull Request gelöst")
        case ("update", _): return L("Pull request brought up to date", "Pull Request aktualisiert")
        default: return L("Pull request handled", "Pull Request bearbeitet")
        }
    }

    /// The repos a journal names, for masking them in demo mode.
    static func repos(_ entries: [SpeedJournalEntry]) -> Set<String> {
        Demo.words(repos: Array(Set(entries.compactMap(\.repo))))
    }

    /// One formatter for every row (a DateFormatter is costly to make). Used on the main thread only.
    private static let timeFormat: DateFormatter = { let f = DateFormatter(); f.locale = uiLocale; f.setLocalizedDateFormatFromTemplate("jmmss"); return f }()
    static func time(_ at: Double) -> String { timeFormat.string(from: Date(timeIntervalSince1970: at)) }
}

/// One day's journal, read bit by bit: only what was added since the last look. The counts cover the whole file,
/// the list keeps the newest `limit` lines.
struct SpeedJournalTail {
    private(set) var url: URL?
    private(set) var offset: UInt64 = 0
    /// Newest first.
    private(set) var entries: [SpeedJournalEntry] = []
    private(set) var merged = 0
    private(set) var failed = 0
    var limit = 1500

    /// True when something changed.
    mutating func read(_ file: URL) -> Bool {
        var changed = false
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? nil
        if url != file || (size ?? 0) < offset {
            changed = url != file || offset > 0
            url = file; offset = 0; entries = []; merged = 0; failed = 0
        }
        guard let size, size > offset, let h = try? FileHandle(forReadingFrom: file) else { return changed }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: offset)) != nil, let data = try? h.readToEnd(),
              let end = data.lastIndex(of: UInt8(ascii: "\n")) else { return changed }   // a half line waits for its end
        let whole = data[data.startIndex...end]
        offset += UInt64(whole.count)
        let new = SpeedJournal.parse(Data(whole), limit: .max)
        guard !new.isEmpty else { return changed }
        merged += new.filter { $0.kind == "merge" && $0.result == "merged" }.count
        failed += new.filter { $0.result == "failed" }.count
        entries = Array((new + entries).prefix(limit))
        return true
    }
}

/// Reads off the main thread.
actor SpeedJournalReader {
    private var tail = SpeedJournalTail()
    func read(_ file: URL) -> (tail: SpeedJournalTail, changed: Bool, days: [Date]) {
        let changed = tail.read(file)
        return (tail, changed, SpeedJournal.days())
    }
}

/// Pure: how the "right now" lines read.
enum SpeedNow {
    static func ago(_ at: Double, _ now: Double) -> String {
        let s = max(0, Int(now - at))
        return s < 60 ? "\(s) s" : s < 3600 ? "\(s / 60) min" : "\(s / 3600) h \(s % 3600 / 60) min"
    }
    /// A step running longer than 20 minutes: only shown, nothing is stopped.
    static func stuck(_ j: SpeedStatus.Now.Job, _ now: Double) -> Bool {
        guard j.pr != nil, let at = j.stepAt else { return false }
        return now - at > 1200
    }
    static func step(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return L("starting", "startet") }
        switch s {
        case "fetching": return L("fetching", "holt Stand")
        case "merging": return L("merging", "mergt")
        default:
            if s.hasPrefix("Claude resolves "), let n = s.split(separator: " ").dropFirst(2).first {
                return L(s, "Claude löst \(n) Dateien")
            }
            return s
        }
    }
}

@MainActor final class SpeedLiveModel: ObservableObject {
    @Published var day = Calendar.current.startOfDay(for: Date()) {
        // "Today" keeps meaning today after midnight; an older day stays what was picked.
        didSet { followsToday = Calendar.current.isDateInToday(day); if day != oldValue { entries = []; merged = 0; failed = 0; shown = nil } }
    }
    private var followsToday = true
    @Published private(set) var entries: [SpeedJournalEntry] = []
    @Published private(set) var merged = 0
    @Published private(set) var failed = 0
    @Published private(set) var days: [Date] = []
    /// The repos of the lines on screen, for demo mode.
    @Published private(set) var repoWords: Set<String> = []
    private var timer: Timer?
    private let reader = SpeedJournalReader()
    /// The file whose lines are on screen.
    private var shown: URL?
    private var reading = false

    func start() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in SpeedLiveModel.current?.tick() }
        }
        timer?.tolerance = 0.2
        SpeedLiveModel.current = self
        Task { await SpeedWatch.shared.refresh() }
    }
    func stop() { timer?.invalidate(); timer = nil }
    static weak var current: SpeedLiveModel?
    private var ticks = 0

    private func tick() {
        reload()
        ticks += 1
        if ticks % 5 == 0 || SpeedWatch.shared.starting { Task { await SpeedWatch.shared.refresh() } }   // the status every 10 s
    }

    func reload() {
        if followsToday && !Calendar.current.isDateInToday(day) { day = Calendar.current.startOfDay(for: Date()) }
        guard !reading else { return }
        reading = true
        let file = SpeedJournal.file(for: day)
        Task {
            let r = await reader.read(file)
            reading = false
            if days != r.days { days = r.days }
            // Another day was picked meanwhile: read that one.
            guard file == SpeedJournal.file(for: day) else { reload(); return }
            if r.changed || shown != file { entries = r.tail.entries; merged = r.tail.merged; failed = r.tail.failed; shown = file; repoWords = SpeedJournal.repos(entries) }
        }
    }

    var isToday: Bool { Calendar.current.isDateInToday(day) }
}

struct SpeedLiveView: View {
    var store: Store? = nil
    @ObservedObject var watch = SpeedWatch.shared
    @StateObject private var model = SpeedLiveModel()
    @State private var onlyPRs = false

    /// Demo mode: the names to hide, from the journal, the running jobs and the store.
    private var words: Set<String> {
        guard Demo.on else { return [] }
        let n = watch.status?.now
        return model.repoWords.union(Demo.words(repos: (n?.jobs ?? []).map(\.repo) + (n?.clones ?? []).map(\.repo)))
            .union(Demo.words(of: Store.current?.items.values.flatMap { $0 } ?? []))
    }
    private func d(_ s: String) -> String { Demo.text(s, words: words) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(12)
            VStack(alignment: .leading, spacing: 4) {
                if let store { SpeedDeployWaiting(store: store) }
                SpeedHistory(status: watch.status)
                SpeedPriorityRow(journal: model.entries.compactMap(\.repo), words: words)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
            if let n = watch.status?.now, n.at != nil || !(n.clones ?? []).isEmpty {
                Divider()
                nowSection(n).padding(.horizontal, 12).padding(.vertical, 8)
            }
            Divider()
            HStack {
                Picker(L("Day", "Tag"), selection: Binding(get: { model.day }, set: { model.day = $0; model.reload() })) {
                    if !model.days.contains(where: { Calendar.current.isDateInToday($0) }) { Text(L("Today", "Heute")).tag(Calendar.current.startOfDay(for: Date())) }
                    ForEach(model.days, id: \.self) { d in
                        Text(Calendar.current.isDateInToday(d) ? L("Today", "Heute") : uiDate(d)).tag(d)
                    }
                }
                .frame(maxWidth: 200)
                Toggle(L("Pull requests only", "Nur Pull Requests"), isOn: $onlyPRs).toggleStyle(.checkbox)
                Spacer()
                Text(L("\(model.merged) merged · \(model.failed) failed", "\(model.merged) gemergt · \(model.failed) fehlgeschlagen")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { NSWorkspace.shared.open(SpeedJournal.dir) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help(L("Show the journal files", "Journal-Dateien zeigen"))
                    .accessibilityLabel(L("Show the journal files", "Journal-Dateien zeigen"))
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            let shown = onlyPRs ? model.entries.filter { $0.repo != nil } : model.entries
            if shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "bolt.slash").font(.title2).foregroundStyle(.secondary)
                    Text(L("Nothing logged yet for this day. Every round, merge, deploy and focus step shows up here as it happens.",
                           "Für diesen Tag noch nichts. Jede Runde, jeder Merge, Deploy und Fokus-Schritt erscheint hier, sobald er passiert."))
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            } else {
                let w = words
                List(shown) { e in row(e, words: w) }
                    .listStyle(.plain)
                    .font(.system(.callout, design: .monospaced))
            }
        }
        .frame(minWidth: 620, minHeight: 420)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    @ViewBuilder private var header: some View {
        let s = watch.status
        let active = s?.active == true
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: active ? "bolt.fill" : "bolt")
                .font(.title).foregroundStyle(active ? Color.orange : Color.secondary)
                .symbolEffect(.pulse, isActive: active)
            VStack(alignment: .leading, spacing: 3) {
                if s == nil, let e = watch.readError {
                    Text(L("Speed status unknown", "Speed-Status unbekannt")).font(.headline).foregroundStyle(Color.dangerText)
                    Text(d(e)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Button(L("Try again", "Erneut versuchen")) { Task { await watch.refresh() } }.controlSize(.small)
                } else if s == nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); Text(L("Loading …", "Lädt …")).font(.headline) }
                } else if watch.starting && !active {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                        Text(L("Speed mode is starting …", "Speed-Modus startet …")).font(.headline).foregroundStyle(.orange)
                    }
                    Text(L("The first round takes up to a minute to appear here.", "Bis die erste Runde hier erscheint, kann es bis zu einer Minute dauern."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                Text(active ? L("Speed mode is running", "Speed-Modus läuft")
                     : (s?.on == true ? L("Speed mode is on, but not running yet", "Speed-Modus ist an, läuft aber noch nicht")
                                      : L("Speed mode is off", "Speed-Modus ist aus")))
                    .font(.headline)
                    .foregroundStyle(s?.on == true && !active ? Color.orange : Color.primary)
                }
                if let b = s?.blocked {
                    Text(L("Waiting for a normal pull request pass\(b.since.map { " (since " + SpeedJournal.time($0) + ")" } ?? ""). Start now ends it; what it merged stays merged.",
                           "Wartet auf einen normalen PR-Durchlauf\(b.since.map { " (seit " + SpeedJournal.time($0) + ")" } ?? ""). Jetzt starten beendet ihn; was er gemergt hat, bleibt gemergt."))
                        .font(.caption).foregroundStyle(.orange)
                }
                if !watch.starting && (s?.on == true && !active || s?.blocked != nil) {
                    Button {
                        Task { await watch.run(["kick"]) }
                    } label: {
                        if watch.busy { HStack(spacing: 4) { ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt")); Text(L("Starting …", "Startet …")) } }
                        else { Label(L("Start now", "Jetzt starten"), systemImage: "play.fill") }
                    }
                    .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                    .disabled(watch.busy)
                    .help(L("Ends a normal pull request pass that holds the lock and starts the speed mode at once.",
                            "Beendet einen normalen PR-Durchlauf, der die Sperre hält, und startet den Speed-Modus sofort."))
                }
                if let s, active {
                    let v = SpeedText.verdict(s)
                    Label(v.1, systemImage: v.0).font(.callout.bold()).foregroundStyle(v.2 ? Color.orange : Color.successText)
                }
                if let s {
                    Text(L("\(s.mergedLastHour ?? 0) merged in the last hour · \(s.backlog ?? 0) waiting · \(SpeedText.line(s))",
                           "\(s.mergedLastHour ?? 0) gemergt in der letzten Stunde · \(s.backlog ?? 0) warten · \(SpeedText.line(s))"))
                        .font(.callout.monospacedDigit())
                    if let c = SpeedText.stall(s) ?? SpeedText.slow(s) { Text(d(c)).font(.caption).foregroundStyle(.orange) }
                    else if let b = s.brake { Text(L("Waiting: \(d(b))", "Wartet: \(d(b))")).font(.caption).foregroundStyle(.orange) }
                    if s.loadGuard?.throttled == true {
                        Text(L("Stepped back (\(d((s.loadGuard?.reasons ?? []).joined(separator: "; ")))), fewer workers",
                               "Zurückgeschaltet (\(d((s.loadGuard?.reasons ?? []).joined(separator: "; ")))), weniger Worker"))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if !SpeedText.focus(s).isEmpty { Text(d(SpeedText.focus(s))).font(.caption).foregroundStyle(.secondary) }
                    if let r = s.lastRound, let at = r.at {
                        Text(L("Last round \(SpeedJournal.time(at)): \(r.merged ?? 0) merged, \(r.failed ?? 0) failed, \(r.seconds ?? 0) s",
                               "Letzte Runde \(SpeedJournal.time(at)): \(r.merged ?? 0) gemergt, \(r.failed ?? 0) fehlgeschlagen, \(r.seconds ?? 0) s"))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if let m = watch.message { Text(d(m)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle(L("Speed mode", "Speed-Modus"), isOn: Binding(
                get: { s?.on ?? false }, set: { on in Task { await watch.run([on ? "on" : "off"]) } }))
                .toggleStyle(.switch).disabled(watch.busy || s == nil)
        }
    }

    /// "Right now": the running round and each job's pull request and step; a step running over 20 minutes is marked.
    @ViewBuilder private func nowSection(_ n: SpeedStatus.Now) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let t = ctx.date.timeIntervalSince1970
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.orange)
                    Text(L("Right now", "Jetzt gerade")).font(.headline)
                    if let at = n.at {
                        Text(L("round running for \(SpeedNow.ago(at, t))", "Runde läuft seit \(SpeedNow.ago(at, t))"))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ForEach(n.jobs ?? []) { j in
                    let stuck = SpeedNow.stuck(j, t)
                    HStack(spacing: 6) {
                        Image(systemName: j.pr != nil ? (stuck ? "exclamationmark.triangle.fill" : "gearshape.2.fill")
                                                     : (j.started == true ? "checkmark.circle" : "hourglass"))
                            .foregroundStyle(j.pr != nil ? (stuck ? Color.orange : Color.blue) : Color.secondary).frame(width: 16)
                        let prio = SpeedPriority.has(watch.status, j.repo)
                        Button { Task { await watch.run(SpeedPriority.args(SpeedPriority.toggled(watch.status, j.repo))) } } label: {
                            Image(systemName: prio ? "star.fill" : "star").foregroundStyle(prio ? Color.yellow : Color.secondary)
                        }
                        .buttonStyle(.borderless).disabled(watch.busy)
                        .help(prio ? L("Remove from the priority", "Aus der Priorität nehmen") : L("Merge this repo first", "Dieses Repo zuerst mergen"))
                        .accessibilityLabel(prio ? L("Remove \(j.repo) from the priority", "\(j.repo) aus der Priorität nehmen") : L("Prioritize \(j.repo)", "\(j.repo) priorisieren"))
                        Text(Demo.text(j.repo, words: words) + (j.shard.map { " " + $0 } ?? "")).font(.callout.monospaced())
                        if let pr = j.pr {
                            if Demo.on { Text("#\(pr)") }
                            else if let url = URL(string: "https://github.com/\(j.repo)/pull/\(pr)") { Link("#\(pr)", destination: url) }
                            Text(SpeedNow.step(j.step)).foregroundStyle(.secondary)
                            if let at = j.stepAt { Text(SpeedNow.ago(at, t)).font(.caption.monospacedDigit()).foregroundStyle(stuck ? .orange : .secondary) }
                            if stuck { Text(L("stuck?", "hängt?")).font(.caption.bold()).foregroundStyle(.orange) }
                        } else {
                            Text(j.started == true ? L("between pull requests or done", "zwischen zwei PRs oder fertig")
                                                   : L("waiting for a free worker", "wartet auf freien Worker"))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.font(.callout)
                }
                ForEach(n.clones ?? []) { c in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle").foregroundStyle(.purple).frame(width: 16)
                        Text(L("Preparing local copy of \(d(c.repo)) in the background", "Lokale Kopie von \(d(c.repo)) wird im Hintergrund vorbereitet"))
                        if let s = c.since { Text(SpeedNow.ago(s, t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    }.font(.callout)
                }
            }
        }
    }

    private func row(_ e: SpeedJournalEntry, words: Set<String>) -> some View {
        let (icon, color) = SpeedJournal.icon(e)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(SpeedJournal.time(e.at)).foregroundStyle(.secondary)
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            if let repo = e.repo {
                let label = Demo.text(repo, words: words) + (e.pr.map { "#\($0)" } ?? "")
                if !Demo.on, let u = e.url, let url = URL(string: u) {
                    Link(label, destination: url)
                } else { Text(label) }
            }
            Text(SpeedJournal.demoText(e, words: words)).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
