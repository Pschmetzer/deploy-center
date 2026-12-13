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

    static func load(day: Date) -> [SpeedJournalEntry] {
        guard let d = try? Data(contentsOf: file(for: day)) else { return [] }
        return parse(d)
    }

    static func icon(_ e: SpeedJournalEntry) -> (String, Color) {
        switch (e.kind ?? "", e.result ?? "") {
        case ("merge", "merged"): return ("checkmark.circle.fill", .green)
        case (_, "failed"): return ("xmark.octagon.fill", .red)
        case ("resolve", _), ("update", _): return ("arrow.triangle.merge", .blue)
        case ("deploy", _): return ("paperplane.fill", .purple)
        case ("autofix", _): return ("wrench.and.screwdriver.fill", .orange)
        case ("focus", _): return ("moon.zzz.fill", .indigo)
        default: return ("bolt.fill", .secondary)
        }
    }

    static func time(_ at: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        return f.string(from: Date(timeIntervalSince1970: at))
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
        case "merging": return L("merging", "merged")
        default:
            if s.hasPrefix("Claude resolves "), let n = s.split(separator: " ").dropFirst(2).first {
                return L(s, "Claude löst \(n) Dateien")
            }
            return s
        }
    }
}

@MainActor final class SpeedLiveModel: ObservableObject {
    @Published var day = Calendar.current.startOfDay(for: Date())
    @Published private(set) var entries: [SpeedJournalEntry] = []
    @Published private(set) var days: [Date] = []
    private var timer: Timer?

    func start() {
        reload()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in SpeedLiveModel.current?.reload() }
        }
        SpeedLiveModel.current = self
        Task { await SpeedWatch.shared.refresh() }
    }
    func stop() { timer?.invalidate(); timer = nil }
    static weak var current: SpeedLiveModel?
    private var ticks = 0

    func reload() {
        let e = SpeedJournal.load(day: day)
        if e != entries { entries = e }
        days = SpeedJournal.days()
        ticks += 1
        if ticks % 5 == 0 || SpeedWatch.shared.starting { Task { await SpeedWatch.shared.refresh() } }   // the status every 10 s
    }

    var isToday: Bool { Calendar.current.isDateInToday(day) }
}

struct SpeedLiveView: View {
    @ObservedObject var watch = SpeedWatch.shared
    @StateObject private var model = SpeedLiveModel()
    @State private var onlyPRs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(12)
            if let n = watch.status?.now, n.at != nil || !(n.clones ?? []).isEmpty {
                Divider()
                nowSection(n).padding(.horizontal, 12).padding(.vertical, 8)
            }
            Divider()
            HStack {
                Picker(L("Day", "Tag"), selection: Binding(get: { model.day }, set: { model.day = $0; model.reload() })) {
                    if !model.days.contains(where: { Calendar.current.isDateInToday($0) }) { Text(L("Today", "Heute")).tag(Calendar.current.startOfDay(for: Date())) }
                    ForEach(model.days, id: \.self) { d in
                        Text(Calendar.current.isDateInToday(d) ? L("Today", "Heute") : d.formatted(date: .abbreviated, time: .omitted)).tag(d)
                    }
                }
                .frame(maxWidth: 200)
                Toggle(L("Pull requests only", "Nur Pull Requests"), isOn: $onlyPRs).toggleStyle(.checkbox)
                Spacer()
                let merged = model.entries.filter { $0.kind == "merge" && $0.result == "merged" }.count
                let failed = model.entries.filter { $0.result == "failed" }.count
                Text(L("\(merged) merged · \(failed) failed", "\(merged) gemergt · \(failed) fehlgeschlagen")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button { NSWorkspace.shared.open(SpeedJournal.dir) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help(L("Show the journal files", "Journal-Dateien zeigen"))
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
                List(shown) { e in row(e) }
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
                if s == nil {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("Loading …", "Lädt …")).font(.headline) }
                } else if watch.starting && !active {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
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
                        if watch.busy { HStack(spacing: 4) { ProgressView().controlSize(.mini); Text(L("Starting …", "Startet …")) } }
                        else { Label(L("Start now", "Jetzt starten"), systemImage: "play.fill") }
                    }
                    .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                    .disabled(watch.busy)
                    .help(L("Ends a normal pull request pass that holds the lock and starts the speed mode at once.",
                            "Beendet einen normalen PR-Durchlauf, der die Sperre hält, und startet den Speed-Modus sofort."))
                }
                if let s {
                    Text(L("\(s.mergedLastHour ?? 0) merged in the last hour · \(s.backlog ?? 0) waiting · \(SpeedText.line(s))",
                           "\(s.mergedLastHour ?? 0) gemergt in der letzten Stunde · \(s.backlog ?? 0) warten · \(SpeedText.line(s))"))
                        .font(.callout.monospacedDigit())
                    if let b = s.brake { Text(L("Waiting: \(b)", "Wartet: \(b)")).font(.caption).foregroundStyle(.orange) }
                    if s.loadGuard?.throttled == true {
                        Text(L("Stepped back (\((s.loadGuard?.reasons ?? []).joined(separator: "; "))), fewer workers",
                               "Zurückgeschaltet (\((s.loadGuard?.reasons ?? []).joined(separator: "; "))), weniger Worker"))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if !SpeedText.focus(s).isEmpty { Text(SpeedText.focus(s)).font(.caption).foregroundStyle(.secondary) }
                    if let r = s.lastRound, let at = r.at {
                        Text(L("Last round \(SpeedJournal.time(at)): \(r.merged ?? 0) merged, \(r.failed ?? 0) failed, \(r.seconds ?? 0) s",
                               "Letzte Runde \(SpeedJournal.time(at)): \(r.merged ?? 0) gemergt, \(r.failed ?? 0) fehlgeschlagen, \(r.seconds ?? 0) s"))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if let m = watch.message { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle(L("Speed mode", "Speed-Modus"), isOn: Binding(
                get: { s?.on ?? false }, set: { on in Task { await watch.run([on ? "on" : "off"]) } }))
                .toggleStyle(.switch).disabled(watch.busy)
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
                        Text(j.repo + (j.shard.map { " " + $0 } ?? "")).font(.callout.monospaced())
                        if let pr = j.pr {
                            if let url = URL(string: "https://github.com/\(j.repo)/pull/\(pr)") { Link("#\(pr)", destination: url) }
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
                        Text(L("Preparing local copy of \(c.repo) in the background", "Lokale Kopie von \(c.repo) wird im Hintergrund vorbereitet"))
                        if let s = c.since { Text(SpeedNow.ago(s, t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    }.font(.callout)
                }
            }
        }
    }

    private func row(_ e: SpeedJournalEntry) -> some View {
        let (icon, color) = SpeedJournal.icon(e)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(SpeedJournal.time(e.at)).foregroundStyle(.secondary)
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            if let repo = e.repo {
                let label = repo + (e.pr.map { "#\($0)" } ?? "")
                if let u = e.url, let url = URL(string: u) {
                    Link(label, destination: url)
                } else { Text(label) }
            }
            Text(e.text ?? "").lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
