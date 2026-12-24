// Deploy Center — speech and subtitles of the video editor, the parts without AVFoundation (tests/app/video-speech.swift).
// A subtitle line and its words are kept in the seconds of their source file, so they stay with the picture when a
// clip is trimmed, split, moved or deleted; where they are on the timeline is worked out from the cuts.

import Foundation

struct SpeechWord {
    var raw: [String: Any]
    init(raw: [String: Any]) { self.raw = raw }
    init(_ text: String, _ start: Double, _ end: Double) { raw = ["text": text]; self.start = start; self.end = end }
    var text: String { get { raw["text"] as? String ?? "" } set { raw["text"] = newValue } }
    var start: Double { get { SpeechText.number(raw["in"]) } set { raw["in"] = SpeechText.rounded(newValue) } }
    var end: Double { get { SpeechText.number(raw["out"]) } set { raw["out"] = SpeechText.rounded(newValue) } }
}

/// One subtitle as the JSON keeps it under `metadata.subtitles.lines`; fields this app does not know stay.
struct SpeechLine {
    var raw: [String: Any]
    init(raw: [String: Any]) { self.raw = raw }
    init(source: String, words: [SpeechWord]) {
        raw = ["id": UUID().uuidString, "source": source]
        self.words = words
        text = words.map(\.text).joined(separator: " ")
        inS = words.first?.start ?? 0; outS = words.last?.end ?? 0
    }
    var id: String { raw["id"] as? String ?? "" }
    var source: String { raw["source"] as? String ?? "" }
    var text: String { get { raw["text"] as? String ?? "" } set { raw["text"] = newValue } }
    var inS: Double { get { SpeechText.number(raw["in"]) } set { raw["in"] = SpeechText.rounded(newValue) } }
    var outS: Double { get { SpeechText.number(raw["out"]) } set { raw["out"] = SpeechText.rounded(newValue) } }
    var words: [SpeechWord] {
        get { (raw["words"] as? [[String: Any]] ?? []).map { SpeechWord(raw: $0) } }
        set { raw["words"] = newValue.map(\.raw) }
    }
}

/// Where a stretch of a source plays on the timeline: a clip, or a narration segment (`cut` nil).
struct SpeechPlacement: Equatable {
    var source: String, inS: Double, outS: Double, speed: Double, start: Double, cut: Int?
    var length: Double { max(0, outS - inS) / speed }
    func timeline(_ s: Double) -> Double { start + (min(max(s, inS), outS) - inS) / speed }
    func source(at t: Double) -> Double { max(0, inS + (t - start) * speed) }
}

/// A subtitle as it is seen: times on the timeline, words too.
struct ShownLine {
    var line: Int, start: Double, end: Double, text: String
    var words: [SpeechWord]
    var first: SpeechPlacement, last: SpeechPlacement
    /// Which of the line's words are in it; two pieces of a split clip become one again.
    var has: Set<Int>
    /// The line's own id: its number changes when one before it is deleted.
    var id = ""
    /// Only what a clip says can be cut out; narration starts where the JSON says and has no in and out.
    var cuttable: Bool { first.cut != nil }
    /// Tells the rows of a list apart, and stays while a line is typed in.
    var key: String { "\(id.isEmpty ? String(line) : id)-\(first.cut ?? -1)-\(first.start)" }
}

enum SpeechText {
    static func number(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
    static func rounded(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    /// Words of one source, in order, as lines short enough to read: a new one after a sentence, a pause, 42 letters or 5 s.
    static func lines(source: String, words: [SpeechWord]) -> [SpeechLine] {
        var out: [SpeechLine] = [], now: [SpeechWord] = [], letters = 0
        func close() { if !now.isEmpty { out.append(SpeechLine(source: source, words: now)) }; now = []; letters = 0 }
        for w in words {
            if let last = now.last, w.start - last.end > 0.7 || letters + 1 + w.text.count > 42 || w.end - now[0].start > 5 { close() }
            now.append(w); letters += w.text.count + (now.count > 1 ? 1 : 0)
            if endsSentence(w.text) { close() }
        }
        close()
        return out
    }
    static func endsSentence(_ s: String) -> Bool { s.last.map { ".?!…".contains($0) } ?? false }

    /// What the recogniser heard so far and what it reports now: the newer words replace the old ones from their start on.
    static func merge(_ old: [SpeechWord], _ new: [SpeechWord]) -> [SpeechWord] {
        guard let from = new.first?.start else { return old }
        return old.filter { $0.start < from - 0.01 } + new
    }

    /// The lines on the timeline as the cuts are now.
    static func shown(_ lines: [SpeechLine], _ places: [SpeechPlacement]) -> [ShownLine] {
        var pieces: [ShownLine] = []
        for (i, l) in lines.enumerated() {
            let words = l.words
            for p in places where p.source == l.source && p.length > 0 {
                if words.isEmpty {
                    let a = max(l.inS, p.inS), b = min(l.outS, p.outS)
                    if b - a > 0.05 { pieces.append(ShownLine(line: i, start: p.timeline(a), end: p.timeline(b), text: l.text, words: [], first: p, last: p, has: [], id: l.id)) }
                    continue
                }
                var has = Set<Int>(), here: [SpeechWord] = []
                for (n, w) in words.enumerated() {
                    let middle = (w.start + w.end) / 2
                    guard middle >= p.inS, middle < p.outS else { continue }
                    var t = w
                    t.start = p.timeline(w.start); t.end = p.timeline(w.end)
                    has.insert(n); here.append(t)
                }
                guard let a = here.first, let b = here.last else { continue }
                let text = here.count == words.count ? l.text : here.map(\.text).joined(separator: " ")
                pieces.append(ShownLine(line: i, start: a.start, end: b.end, text: text, words: here, first: p, last: p, has: has, id: l.id))
            }
        }
        pieces.sort { ($0.start, $0.line) < ($1.start, $1.line) }
        var out: [ShownLine] = []
        for p in pieces {
            if let k = out.lastIndex(where: { $0.line == p.line }), p.start - out[k].end <= 0.35, p.cuttable == out[k].cuttable,
               !p.has.isEmpty, out[k].has.isDisjoint(with: p.has) {
                out[k].end = max(out[k].end, p.end); out[k].last = p.last
                out[k].words += p.words; out[k].has.formUnion(p.has)
                out[k].text = out[k].has.count == lines[p.line].words.count ? lines[p.line].text : out[k].words.map(\.text).joined(separator: " ")
            } else {
                out.append(p)
            }
        }
        return out
    }
}

enum SubtitleLook: String, CaseIterable { case plain, box, word }

/// Where the subtitles sit in the picture.
enum SubtitlePlace: String, CaseIterable {
    case bottom, safe, middle
    /// Until one is chosen: an upright picture has the apps' text and buttons over its lower part.
    static func standard(_ frame: CGSize) -> SubtitlePlace { frame.width < frame.height * 0.6 ? .safe : .bottom }
    /// The lower edge of a subtitle `height` high, in pixels from the bottom of the frame.
    func lower(_ height: CGFloat, in frame: CGSize) -> CGFloat {
        switch self {
        case .bottom: frame.height * 0.08
        case .safe: frame.height * CGFloat(SafeArea.covered)
        case .middle: (frame.height - height) / 2
        }
    }
}

enum SubtitleSize: String, CaseIterable {
    case small, normal, large
    var factor: CGFloat { switch self { case .small: 0.75; case .normal: 1; case .large: 1.35 } }
}

extension SpeechText {
    /// The line said at `t`.
    static func line(at t: Double, _ shown: [ShownLine]) -> ShownLine? { shown.last { $0.start <= t && t < $0.end } }
    /// The word said at `t`: the last one that has begun.
    static func word(at t: Double, _ s: ShownLine) -> Int? { s.words.lastIndex { $0.start <= t } }

    /// The pictures of a line one after another: one for the whole line, or one for each word that is highlighted.
    static func frames(_ s: ShownLine, look: SubtitleLook) -> [(start: Double, end: Double, word: Int?)] {
        guard look == .word, !s.words.isEmpty else { return [(s.start, s.end, nil)] }
        return s.words.indices.compactMap { i in
            let a = i == 0 ? s.start : max(s.start, s.words[i].start)
            let b = i == s.words.count - 1 ? s.end : min(s.end, s.words[i + 1].start)
            return b > a ? (a, b, i) : nil
        }
    }
}

extension SpeechText {
    /// A line with a new text. As many words as before keep their times; otherwise they share the line by their letters.
    static func retext(_ l: SpeechLine, _ text: String) -> SpeechLine {
        var out = l
        out.text = text
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var words = l.words
        if parts.count == words.count {
            for i in words.indices { words[i].text = parts[i] }
        } else {
            let letters = Double(max(1, parts.reduce(0) { $0 + $1.count }))
            var t = l.inS
            words = parts.map { part in
                let end = t + (l.outS - l.inS) * Double(part.count) / letters
                defer { t = end }
                return SpeechWord(part, t, end)
            }
        }
        out.words = words
        return out
    }

    /// The words `has` of a line as a line, and each run of the others as one of its own.
    static func parts(_ l: SpeechLine, _ has: Set<Int>) -> (seen: SpeechLine, rest: [SpeechLine]) {
        let words = l.words
        guard !has.isEmpty, has.count < words.count else { return (l, []) }
        func only(_ some: [SpeechWord], id: String) -> SpeechLine {
            var out = l
            out.raw["id"] = id
            out.words = some; out.text = some.map(\.text).joined(separator: " ")
            out.inS = some.first?.start ?? 0; out.outS = some.last?.end ?? 0
            return out
        }
        var rest: [[SpeechWord]] = [], open = false
        for (n, w) in words.enumerated() {
            if has.contains(n) { open = false; continue }
            if open { rest[rest.count - 1].append(w) } else { rest.append([w]); open = true }
        }
        return (only(has.sorted().map { words[$0] }, id: l.id), rest.map { only($0, id: UUID().uuidString) })
    }

    /// One line at a time: where two speak at once, the later one takes over. `shown` is in the order of the starts.
    /// A line nothing is written in yet is left out: no empty box in the picture, and it cuts no other line short.
    static func single(_ shown: [ShownLine]) -> [ShownLine] {
        var out: [ShownLine] = []
        for s in shown where !s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let last = out.last, last.end > s.start { out[out.count - 1].end = s.start }
            if let last = out.last, last.end <= last.start { out.removeLast() }
            out.append(s)
        }
        return out
    }

    /// A line from `inS` to `outS` of its source; its words are stretched along.
    static func retime(_ l: SpeechLine, _ inS: Double, _ outS: Double) -> SpeechLine {
        var out = l
        let a = max(0, inS), b = max(a + 0.1, outS), span = l.outS - l.inS
        let k = span > 0 ? (b - a) / span : 0
        out.words = l.words.map { w in var w = w; let from = a + (w.start - l.inS) * k, to = a + (w.end - l.inS) * k; w.start = from; w.end = to; return w }
        out.inS = a; out.outS = b
        return out
    }

    /// The lines of a range, counted from its start.
    static func within(_ shown: [ShownLine], _ span: ClosedRange<Double>?) -> [ShownLine] {
        guard let span else { return shown }
        return shown.filter { $0.end > span.lowerBound && $0.start < span.upperBound }.map { s in
            var s = s
            s.start = max(0, s.start - span.lowerBound); s.end = min(s.end, span.upperBound) - span.lowerBound
            return s
        }
    }
    static func srtTime(_ s: Double) -> String {
        let ms = Int((max(0, s) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }
    static func srt(_ shown: [ShownLine]) -> String {
        shown.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.enumerated().map { n, s in
            // An empty line ends an entry, so a text has none.
            let text = s.text.split(whereSeparator: \.isNewline).joined(separator: "\n")
            return "\(n + 1)\n\(srtTime(s.start)) --> \(srtTime(s.end))\n\(text)\n"
        }.joined(separator: "\n")
    }

    /// The lines with `start` and `end` on the timeline, for whoever else reads the JSON; a line that is not on it has none.
    static func stamped(_ lines: [SpeechLine], _ shown: [ShownLine]) -> [SpeechLine] {
        lines.enumerated().map { i, l in
            var l = l
            let mine = shown.filter { $0.line == i }
            l.raw["start"] = mine.map(\.start).min().map(rounded)
            l.raw["end"] = mine.map(\.end).max().map(rounded)
            return l
        }
    }
}

/// A stretch of time, on the timeline or in a source.
struct SpeechSpan: Equatable {
    var start: Double, end: Double
    var length: Double { max(0, end - start) }
}

extension SpeechSpan {
    /// Sorted, with overlapping and touching stretches as one.
    static func union(_ spans: [SpeechSpan]) -> [SpeechSpan] {
        var out: [SpeechSpan] = []
        for s in spans.filter({ $0.length > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = out.last, s.start <= last.end + 0.001 { out[out.count - 1].end = max(last.end, s.end) } else { out.append(s) }
        }
        return out
    }
    /// What is left of `from` without `holes`.
    static func subtract(_ from: SpeechSpan, _ holes: [SpeechSpan]) -> [SpeechSpan] {
        var at = from.start, out: [SpeechSpan] = []
        for h in union(holes) where h.end > at && h.start < from.end {
            if h.start > at { out.append(SpeechSpan(start: at, end: h.start)) }
            at = h.end
        }
        if at < from.end { out.append(SpeechSpan(start: at, end: from.end)) }
        return out
    }

    /// Quiet stretches in the levels of a source, one level (dBFS) for each `window` seconds: at least `least` long,
    /// with `keep` seconds of the pause left on each side.
    static func silences(levels: [Float], window: Double, below: Float = -40, least: Double = 0.7, keep: Double = 0.15) -> [SpeechSpan] {
        var out: [SpeechSpan] = [], from: Int?
        for i in 0...levels.count {
            if i < levels.count, levels[i] < below { if from == nil { from = i }; continue }
            guard let a = from else { continue }
            from = nil
            // At the very start or end of the file there is nothing to keep the pause for.
            let s = SpeechSpan(start: a == 0 ? 0 : Double(a) * window + keep, end: i == levels.count ? Double(i) * window : Double(i) * window - keep)
            if Double(i - a) * window >= least, s.length > 0.05 { out.append(s) }
        }
        return out
    }

    /// The quiet stretches of the clips as timeline time, without the times where the narration talks.
    static func timelineSilences(_ places: [SpeechPlacement], _ quiet: [String: [SpeechSpan]]) -> [SpeechSpan] {
        let narration = places.filter { $0.cut == nil }.map { SpeechSpan(start: $0.start, end: $0.start + $0.length) }
        var out: [SpeechSpan] = []
        for p in places where p.cut != nil {
            for q in quiet[p.source] ?? [] {
                let a = max(q.start, p.inS), b = min(q.end, p.outS)
                if b > a { out += subtract(SpeechSpan(start: p.timeline(a), end: p.timeline(b)), narration) }
            }
        }
        return union(out).filter { $0.length >= 0.2 }
    }

    /// What stays of a clip when `gone` (timeline) is taken out of the cut: its pieces in source seconds.
    static func pieces(of p: SpeechPlacement, without gone: [SpeechSpan]) -> [SpeechSpan] {
        subtract(SpeechSpan(start: p.start, end: p.start + p.length), gone).filter { $0.length >= 0.1 }
            .map { SpeechSpan(start: p.source(at: $0.start), end: p.source(at: $0.end)) }
    }

    /// Where a moment of the timeline is once `gone` is out.
    static func shifted(_ t: Double, without gone: [SpeechSpan]) -> Double {
        t - union(gone).reduce(0) { $0 + max(0, min($1.end, t) - $1.start) }
    }
}

/// A word on the timeline and whether it can be cut (a clip says it, not the narration).
struct TimelineWord {
    var text: String, span: SpeechSpan, cuttable: Bool
}

extension SpeechText {
    static func timelineWords(_ shown: [ShownLine]) -> [TimelineWord] {
        shown.flatMap { s in s.words.map { TimelineWord(text: $0.text, span: SpeechSpan(start: $0.start, end: $0.end), cuttable: s.cuttable) } }
            .sorted { $0.span.start < $1.span.start }
    }
    /// A word as it is compared: no case, no punctuation.
    static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Sounds that are no words. By language: "um" is one in English and a word in German.
    static func isFiller(_ word: String, language: String) -> Bool {
        let de = ["äh", "ähm", "öh", "öhm", "ehm", "hm", "hmm", "mhm"], en = ["um", "uh", "uhm", "umm", "uhh", "er", "erm", "hm", "hmm", "mhm"]
        return (language.hasPrefix("de") ? de : en).contains(plain(word))
    }

    /// From just before the first of these words to just after the last, never into a neighbour.
    static func span(of words: [TimelineWord], _ from: Int, _ to: Int, before: Double = 0.05, after: Double = 0.1) -> SpeechSpan {
        let a = words[from].span.start, b = words[to].span.end
        let floor = from > 0 ? min(words[from - 1].span.end, a) : 0
        let ceiling = to + 1 < words.count ? max(words[to + 1].span.start, b) : b + after
        return SpeechSpan(start: max(floor, a - before), end: min(ceiling, b + after))
    }

    /// Fillers, and words or phrases of up to three said twice in a row: of those the first time goes.
    static func stumbles(_ words: [TimelineWord], language: String) -> [(span: SpeechSpan, text: String, repeated: Bool)] {
        var out: [(SpeechSpan, String, Bool)] = [], i = 0
        while i < words.count {
            guard words[i].cuttable else { i += 1; continue }
            if isFiller(words[i].text, language: language) { out.append((span(of: words, i, i), words[i].text, false)); i += 1; continue }
            let n = [3, 2, 1].first { n in
                guard i + 2 * n <= words.count, words[i..<i + 2 * n].allSatisfy(\.cuttable), words[i + n].span.start - words[i + n - 1].span.end < 1.5 else { return false }
                return (0..<n).allSatisfy { !plain(words[i + $0].text).isEmpty && plain(words[i + $0].text) == plain(words[i + n + $0].text) }
            }
            if let n {
                out.append((span(of: words, i, i + n - 1), words[i..<i + n].map(\.text).joined(separator: " "), true))
                i += n
            } else {
                i += 1
            }
        }
        return out.map { (span: $0.0, text: $0.1, repeated: $0.2) }
    }
}

/// A sentence of the transcript: which words it has, and what it takes with it when it is deleted.
struct SpeechSentence: Identifiable {
    var id: Int, words: ClosedRange<Int>, text: String, start: Double, span: SpeechSpan, cuttable: Bool
}

extension SpeechText {
    /// Sentences end at . ? ! …, at a pause of a second, and where clip and narration change.
    static func sentences(_ words: [TimelineWord]) -> [SpeechSentence] {
        var out: [SpeechSentence] = [], from = 0
        for i in words.indices {
            let last = i == words.count - 1
            guard last || endsSentence(words[i].text) || words[i + 1].span.start - words[i].span.end > 1 || words[i + 1].cuttable != words[i].cuttable else { continue }
            out.append(SpeechSentence(id: out.count, words: from...i, text: words[from...i].map(\.text).joined(separator: " "), start: words[from].span.start,
                                      span: span(of: words, from, i, before: 0.1, after: 0.15), cuttable: words[i].cuttable))
            from = i + 1
        }
        return out
    }
}

extension SpeechText {
    /// How much louder (or softer) a clip gets so its speech is at `target` dBFS: from the mean square of each 50 ms,
    /// pauses left out. At most 20 dB either way, and never so much that the loudest sample passes -1 dBFS.
    static func gain(squares: [Float], peak: Float, target: Double) -> Float {
        let loud = squares.filter { $0 > 0.00001 }   // -50 dBFS
        guard !loud.isEmpty, peak > 0 else { return 1 }
        let level = 10 * log10(Double(loud.reduce(0, +)) / Double(loud.count))
        let db = min(max(target - level, -20), 20, -1 - 20 * log10(Double(peak)))
        return Float(pow(10, db / 20))
    }
}
