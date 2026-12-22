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

/// One subtitle as the JSON keeps it under `subtitles.lines`; fields this app does not know stay.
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
    /// Only what a clip says can be cut out; narration starts where the JSON says and has no in and out.
    var cuttable: Bool { first.cut != nil }
    /// Tells the rows of a list apart.
    var key: String { "\(line)-\(first.cut ?? -1)-\(first.start)" }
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
                    if b - a > 0.05 { pieces.append(ShownLine(line: i, start: p.timeline(a), end: p.timeline(b), text: l.text, words: [], first: p, last: p, has: [])) }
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
                pieces.append(ShownLine(line: i, start: a.start, end: b.end, text: text, words: here, first: p, last: p, has: has))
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

    /// A line from `inS` to `outS` of its source; its words are stretched along.
    static func retime(_ l: SpeechLine, _ inS: Double, _ outS: Double) -> SpeechLine {
        var out = l
        let a = max(0, inS), b = max(a + 0.1, outS), span = l.outS - l.inS
        let k = span > 0 ? (b - a) / span : 0
        out.words = l.words.map { w in var w = w; let from = a + (w.start - l.inS) * k, to = a + (w.end - l.inS) * k; w.start = from; w.end = to; return w }
        out.inS = a; out.outS = b
        return out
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
