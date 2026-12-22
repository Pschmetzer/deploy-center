// Deploy Center — The marks on the performance charts beyond deploys and sessions: when the gate was closed, what the
// guard ended, what was paused or quit, stopped Docker stacks, a pause of the load brake; and "what ran then" for a
// click on a spike. From perf/clean.log, perf/relief-history.json and the history itself. Read-only.

import SwiftUI

enum PerfLogMarks {
    private static let stamp: DateFormatter = {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX"); return df
    }()

    /// The lines of perf/clean.log that say something ended, was paused or quit. Folders and command lines in the log
    /// are never taken over; names go through `mask`.
    static func parse(_ log: String, from: Date, mask: (String) -> String = { Demo.mask($0) }) -> [PerfMark] {
        log.split(separator: "\n").compactMap { line in
            guard line.count > 20, let at = stamp.date(from: String(line.prefix(19))), at >= from else { return nil }
            let text = String(line.dropFirst(20))
            func after(_ p: String) -> String? { text.hasPrefix(p) ? String(text.dropFirst(p.count)) : nil }
            if let t = after("reap: stopped ") {
                let w = t.split(separator: " ")
                return PerfMark(kind: .ended, date: at, detail: w.count > 1 ? String(w[1]) : "")
            }
            if after("shed: stopped ") != nil || after("finished: stopped ") != nil { return PerfMark(kind: .ended, date: at, detail: L("dev server", "Dev-Server")) }
            if after("clean: TERM ") != nil { return PerfMark(kind: .ended, date: at, detail: L("leftover process", "übrig gebliebener Prozess")) }
            if let t = after("pause: STOP run "), let a = t.range(of: "processes, "), let b = t.range(of: "), load"), a.upperBound <= b.lowerBound {
                return PerfMark(kind: .quit, date: at, detail: String(t[a.upperBound..<b.lowerBound]) + " " + ReliefAction.pause.verb)
            }
            if let t = after("quit: "), let r = t.range(of: " quit, about ", options: .backwards) {
                return PerfMark(kind: .quit, date: at, detail: mask(String(t[..<r.lowerBound])) + " " + ReliefAction.stopRun.verb)
            }
            if let t = after("docker: idle stop ") { return PerfMark(kind: .docker, date: at, detail: mask(t.range(of: " (idle ").map { String(t[..<$0.lowerBound]) } ?? t)) }
            if let t = after("docker: stopped "), t.hasSuffix(" by hand") { return PerfMark(kind: .docker, date: at, detail: mask(String(t.dropLast(8)))) }
            return nil
        }
    }

    /// What was done in "Relieve the Mac". The script logs most of it as well: such a record is left out.
    static func relief(_ records: [ReliefRecord], from: Date, log: [PerfMark], mask: (String) -> String = { Demo.mask($0) }) -> [PerfMark] {
        records.compactMap { r in
            let kind: PerfMarkKind
            switch r.action {
            case .pause, .quitApp: kind = .quit
            case .stopRun, .endSession: kind = .ended
            case .stopDocker: kind = .docker
            case .hint: return nil
            }
            let at = Date(timeIntervalSince1970: r.at), name = mask(r.name)
            let logged = log.contains { $0.kind == kind && abs($0.date.timeIntervalSince(at)) <= 60 && (kind != .quit || $0.detail.hasPrefix(name)) }
            return at < from || logged ? nil : PerfMark(kind: kind, date: at, detail: name + " " + r.action.verb)
        }
    }

    /// The gate was closed for three minutes or more: marked at its start with how long.
    static func gate(_ points: [PerfHistoryPoint]) -> [PerfMark] {
        PerfStats.closed(points).filter { $0.minutes >= 3 }.map { PerfMark(kind: .gate, date: $0.from, detail: "\(Int($0.minutes.rounded())) min") }
    }

    /// The last pause of the load brake: from the file's change to the time in it. Older pauses leave no trace.
    static func brake(_ text: String?, written: Date?, from: Date, to: Date) -> ClosedRange<Date>? {
        guard let written, let s = text.flatMap({ Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { return nil }
        let a = max(written, from), b = min(Date(timeIntervalSince1970: s), to)
        return a < b ? a...b : nil
    }

    /// The end of the log, 256 KB at most.
    static func tail(_ file: URL) -> String {
        guard let h = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size - min(size, 256 * 1024))
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }
}

/// "What ran then": one reading with everything known about it, and what happened around it.
enum PerfMoment {
    struct Row: Equatable, Identifiable { let label: String; let value: String; var id: String { label } }

    /// The reading a click means: the highest value close to it, so a spike needs no exact aim.
    static func spike(near d: Date, _ points: [PerfHistoryPoint], within: TimeInterval, _ value: (PerfHistoryPoint) -> Double?) -> PerfHistoryPoint? {
        points.filter { abs($0.date.timeIntervalSince(d)) <= within && value($0) != nil }.max { (value($0) ?? 0) < (value($1) ?? 0) }
    }

    static func pressure(_ level: Int?) -> String? {
        switch level {
        case 1: return L("normal", "normal")
        case 2: return L("warning", "Warnung")
        case 4: return L("critical", "kritisch")
        default: return nil
        }
    }

    /// Only what was measured.
    static func rows(_ p: PerfHistoryPoint) -> [Row] {
        var out: [Row] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { out.append(Row(label: label, value: value)) } }
        add(L("Level", "Stufe"), PerfStats.levelName(p.lvl))
        add(L("Load per core", "Last pro Kern"), p.peakLoad.map { decimal($0) })
        add(L("Swap", "Swap"), p.peakSwapGB.map { decimal($0) + " GB" + (p.so.map { $0 > 0 ? L(", \(decimal($0, 0)) MB/min out", ", \(decimal($0, 0)) MB/min ausgelagert") : "" } ?? "") })
        add(L("Memory pressure", "Speicherdruck"), pressure(p.pr))
        add(L("Heavy checks", "Schwere Checks"), p.checks.map { "\($0)" + (p.w.map { L(" (weight \(decimal($0)))", " (Gewicht \(decimal($0)))") } ?? "") })
        add(L("Gate", "Bremse"), p.adm.map { $0 == 0 ? L("closed: heavy commands waited", "zu: schwere Befehle warteten") : L("open", "offen") })
        add(L("Claude Code sessions", "Claude-Code-Sitzungen"), p.ses.map(String.init))
        add(L("Biggest processes", "Größte Prozesse"), (p.top ?? []).map { "\($0.name) \(PerfText.gb($0.mb))" }.joined(separator: " · "))
        add(L("Biggest groups", "Größte Gruppen"), (p.g ?? []).map { "\(PerfStats.groupLabel($0.key)) \(PerfText.gb($0.mb))" }.joined(separator: " · "))
        return out
    }

    /// What happened within `seconds` of it, in order.
    static func around(_ p: PerfHistoryPoint, _ marks: [PerfMark], seconds: TimeInterval) -> [PerfMark] {
        marks.filter { abs($0.date.timeIntervalSince(p.date)) <= seconds }.sorted { $0.date < $1.date }
    }
}

struct PerfMomentView: View {
    let point: PerfHistoryPoint
    let marks: [PerfMark]
    let hourly: Bool
    let close: () -> Void

    var body: some View {
        // Five minutes around a minute; for an hour the whole hour.
        let near = PerfMoment.around(point, marks, seconds: hourly ? 1800 : 300)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("What ran at \(uiTimeOrDay(point.date))", "Was um \(uiTimeOrDay(point.date)) lief")).font(.callout.weight(.semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).accessibilityLabel(L("Close", "Schließen"))
            }
            ForEach(PerfMoment.rows(point)) { r in
                HStack(alignment: .top) {
                    Text(r.label).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
                    Text(r.value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if point.top == nil {
                Text(hourly ? L("Hours keep no processes; the last 24 hours have them.", "Stunden merken sich keine Prozesse; die letzten 24 Stunden haben sie.")
                            : L("This line does not name the processes.", "Diese Zeile nennt keine Prozesse."))
                    .foregroundStyle(.secondary)
            }
            ForEach(near) { m in
                Label("\(uiTime(m.date)) " + (m.detail.isEmpty ? m.kind.name : "\(m.kind.name): \(m.detail)"), systemImage: m.kind.symbol)
            }
        }
        .font(.caption).padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
    }
}

/// The hatch over the time the load brake was paused: seen without colour, and the lines stay readable through it.
@MainActor
enum PerfHatch {
    static let image: NSImage = {
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { r in
            let p = NSBezierPath()
            for x in [-8.0, 0, 8] { p.move(to: NSPoint(x: x, y: 0)); p.line(to: NSPoint(x: x + 8, y: r.height)) }
            p.lineWidth = 1
            NSColor.systemGray.withAlphaComponent(0.6).setStroke(); p.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }()
    static var style: ImagePaint { ImagePaint(image: Image(nsImage: image)) }
}
