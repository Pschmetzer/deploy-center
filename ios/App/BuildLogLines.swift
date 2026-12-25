// Deploy Center for iPhone — What the build log screen shows (IDEEN-74 B): the lines split once, their kind
// (error, warning), the search with its hits, where the first error sits in the whole log, and the label of a
// saved copy. Pure logic (no UIKit): it reads what was already masked and starts nothing.

import Foundation

enum LogLineKind: Equatable { case plain, warning, error }

/// The lines on screen, split and classified once when the log is read (not on every keystroke in the search).
struct LogLines: Equatable {
    let lines: [String]
    let kinds: [LogLineKind]
    /// The first error line, as the excerpt marks it, in `lines`.
    let errorAt: Int?

    init(lines: [String], errorAt: Int?) {
        self.lines = lines
        self.errorAt = errorAt.flatMap { lines.indices.contains($0) ? $0 : nil }
        kinds = lines.map(LogLines.kind)
    }

    /// The excerpt around the error, or the whole masked log with the first error found again in it.
    static func make(_ log: BuildLog, whole: Bool) -> LogLines {
        guard whole, !log.full.isEmpty else { return LogLines(lines: log.lines, errorAt: log.errorAt) }
        let all = log.full.components(separatedBy: "\n")
        return LogLines(lines: all, errorAt: fullIndex(excerpt: log.lines, errorAt: log.errorAt, in: all))
    }

    /// An error or warning line, by the same words as the counts above the log.
    static func kind(_ line: String) -> LogLineKind {
        let c = HistoryInsight.logCounts([line])
        return c.errors > 0 ? .error : c.warnings > 0 ? .warning : .plain
    }

    var errorLines: [Int] { kinds.indices.filter { kinds[$0] == .error } }
    var counts: (errors: Int, warnings: Int) {
        (kinds.filter { $0 == .error }.count, kinds.filter { $0 == .warning }.count)
    }

    /// The next error line after `after` (from the top again past the last one); nil without error lines.
    func nextError(after: Int?) -> Int? {
        let e = errorLines
        guard let a = after else { return e.first }
        return e.first { $0 > a } ?? e.first
    }

    /// Where the excerpt's error line is in the whole log: the place where the lines around it match too, so a
    /// line that repeats earlier ("error", "Build failed") does not send the jump to the wrong one.
    static func fullIndex(excerpt: [String], errorAt: Int?, in full: [String]) -> Int? {
        guard let e = errorAt, excerpt.indices.contains(e) else { return nil }
        let line = excerpt[e]
        var fallback: Int?
        for i in full.indices where full[i] == line {
            if fallback == nil { fallback = i }
            let start = i - e
            let fits = excerpt.indices.allSatisfy { k in
                let j = start + k
                return !full.indices.contains(j) || full[j] == excerpt[k] || (j == 0 && excerpt[k].hasSuffix(full[j]))
            }
            if fits { return i }
        }
        return fallback
    }

    /// What VoiceOver reads in one swipe (55 lines were 55 swipes): lines in a row, at most `size`. An error, a warning,
    /// a search hit and the last line keep a stop of their own, so the rotor and every jump still land on them.
    static func spokenBlocks(_ shown: [Int], kinds: [LogLineKind], hits: [Int] = [], size: Int = 10) -> [[Int]] {
        let marked = Set(hits)
        var out: [[Int]] = [], open = false
        for i in shown {
            let alone = (kinds.indices.contains(i) && kinds[i] != .plain) || marked.contains(i) || i == shown.last
            if open, !alone, let previous = out.last?.last, previous + 1 == i, out[out.count - 1].count < size {
                out[out.count - 1].append(i)
            } else {
                out.append([i])
                open = !alone
            }
        }
        return out
    }

    /// The text of one block: which lines, then the lines themselves without the rules of dashes.
    func spoken(_ block: [Int]) -> String {
        guard let a = block.first, let b = block.last else { return "" }
        let text = block.map { lines[$0] }.filter { !LogLines.decorative($0) }.joined(separator: "\n")
        return L("Lines \(a + 1) to \(b + 1). ", "Zeilen \(a + 1) bis \(b + 1). ") + text
    }

    /// A commit for VoiceOver, sign by sign: "a 1 b 2 c 3 d" instead of a word it cannot say.
    static func spelled(_ s: String) -> String { s.map(String.init).joined(separator: " ") }

    /// A line of dashes, box lines or dots only: nothing VoiceOver should read.
    static func decorative(_ line: String) -> Bool {
        !line.isEmpty && !line.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    private static let timestamp = try? NSRegularExpression(pattern: #"^\[?\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z)?\]?\s"#)
    /// The end of a time at the start of a line (Vercel's "12:01:02.345 "), so it can be set apart in grey.
    static func timestampEnd(_ line: String) -> String.Index? {
        guard let r = timestamp, let m = r.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(m.range, in: line) else { return nil }
        return range.upperBound
    }

    /// A file name for a shared log or table: "shop-web-build.log". Only letters, digits, "-" and "_".
    static func fileName(_ project: String, _ suffix: String) -> String {
        let cleaned = String(project.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "-" })
        let base = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return (base.isEmpty ? "deploy" : base) + "-" + suffix
    }

    /// "Saved copy from 14:05 (16 Dec)": the time first, the day only when it is not today, the year only when
    /// it is not this year.
    static func savedLabel(_ d: Date, now: Date = Date(), locale: Locale, calendar: Calendar = .current) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
        time.timeZone = calendar.timeZone
        var t = d.formatted(time)
        if !calendar.isDate(d, inSameDayAs: now) {
            var day = Date.FormatStyle().day().month(.abbreviated).locale(locale)
            if calendar.component(.year, from: d) != calendar.component(.year, from: now) { day = day.year() }
            day.timeZone = calendar.timeZone
            t += " (" + d.formatted(day) + ")"
        }
        return L("Saved copy from ", "Gespeicherte Kopie von ") + t
    }
}

/// The search in the log: plain text or a regular expression, with or without case, with lines around each hit.
struct LogSearch: Equatable {
    var text = ""
    var caseSensitive = false
    var regex = false
    /// Lines shown before and after each hit (0 or 2).
    var context = 0

    var isEmpty: Bool { text.isEmpty }
    /// A regular expression that does not compile finds nothing, and the screen says why.
    var invalid: Bool { regex && !text.isEmpty && compiled == nil }

    private var compiled: NSRegularExpression? {
        try? NSRegularExpression(pattern: text, options: caseSensitive ? [] : [.caseInsensitive])
    }

    /// Where the search hits in one line.
    func ranges(in line: String) -> [Range<String.Index>] {
        guard !text.isEmpty else { return [] }
        if regex {
            guard let r = compiled else { return [] }
            return r.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { m in
                m.range.length > 0 ? Range(m.range, in: line) : nil
            }
        }
        var out: [Range<String.Index>] = []
        var from = line.startIndex
        while from < line.endIndex, let r = line.range(of: text, options: caseSensitive ? [] : [.caseInsensitive], range: from..<line.endIndex) {
            out.append(r)
            from = r.upperBound
        }
        return out
    }

    func matches(_ line: String) -> Bool {
        guard !text.isEmpty else { return true }
        if regex {
            guard let r = compiled else { return false }
            return r.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        return line.range(of: text, options: caseSensitive ? [] : [.caseInsensitive]) != nil
    }

    /// The lines that hit, in order (one pass over the log).
    func hits(_ lines: [String]) -> [Int] {
        guard !text.isEmpty else { return [] }
        if regex {
            guard let r = compiled else { return [] }
            return lines.indices.filter { r.firstMatch(in: lines[$0], range: NSRange(lines[$0].startIndex..., in: lines[$0])) != nil }
        }
        let opts: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        return lines.indices.filter { lines[$0].range(of: text, options: opts) != nil }
    }

    /// The lines to show: all without a search, else the hits with `context` lines around them, each once, in order.
    func shown(_ lines: [String], hits: [Int]) -> [Int] {
        guard !text.isEmpty else { return Array(lines.indices) }
        guard context > 0 else { return hits }
        var keep = Set<Int>()
        for h in hits { for i in max(0, h - context)...min(lines.count - 1, h + context) { keep.insert(i) } }
        return keep.sorted()
    }

    /// The hit to go to from `current` (a position in `hits`), forward or back, around the ends.
    static func step(_ current: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let c = current else { return forward ? 0 : count - 1 }
        return forward ? (c + 1) % count : (c - 1 + count) % count
    }
}

/// A line cut into parts for display: a time at the start in grey, search hits set off.
struct LogPiece: Equatable {
    enum Kind: Equatable { case plain, time, hit }
    let text: String
    let kind: Kind

    static func pieces(_ line: String, timeEnd: String.Index?, hits: [Range<String.Index>]) -> [LogPiece] {
        guard timeEnd != nil || !hits.isEmpty else { return [LogPiece(text: line, kind: .plain)] }
        func kind(_ at: String.Index) -> Kind {
            if hits.contains(where: { $0.contains(at) }) { return .hit }
            if let e = timeEnd, at < e { return .time }
            return .plain
        }
        var out: [LogPiece] = []
        var i = line.startIndex
        while i < line.endIndex {
            let k = kind(i)
            var j = line.index(after: i)
            while j < line.endIndex && kind(j) == k { j = line.index(after: j) }
            out.append(LogPiece(text: String(line[i..<j]), kind: k))
            i = j
        }
        return out
    }
}

/// "Was this helpful?" under a guessed cause, counted on this phone only (nothing is sent): one line per hint,
/// "key<TAB>yes<TAB>no", kept in a string so it fits UserDefaults.
enum HintFeedback {
    static func parse(_ s: String) -> [String: (yes: Int, no: Int)] {
        var out: [String: (yes: Int, no: Int)] = [:]
        for line in s.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 3, let y = Int(f[1]), let n = Int(f[2]) else { continue }
            out[String(f[0])] = (y, n)
        }
        return out
    }

    static func add(_ s: String, key: String, good: Bool) -> String {
        let k = key.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        var all = parse(s)
        var c = all[k] ?? (0, 0)
        if good { c.yes += 1 } else { c.no += 1 }
        all[k] = c
        return all.keys.sorted().map { "\($0)\t\(all[$0]!.yes)\t\(all[$0]!.no)" }.joined(separator: "\n")
    }
}
