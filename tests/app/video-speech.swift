// Speech and subtitles of the video editor, the parts without AVFoundation (app/VideoSpeechLogic.swift).
import Foundation

func suite_video_speech() {
    func words(_ list: [(String, Double, Double)]) -> [SpeechWord] { list.map { SpeechWord($0.0, $0.1, $0.2) } }

    let said = words([("Hello", 0.2, 0.6), ("there.", 0.7, 1.0), ("Again", 1.2, 1.6), ("now", 3.0, 3.4)])
    let lines = SpeechText.lines(source: "a.mov", words: said)
    expectSame("speech: a line ends with the sentence and at a pause", lines.map(\.text), ["Hello there.", "Again", "now"])
    expectSame("speech: a line keeps its source seconds", [lines[0].inS, lines[0].outS], [0.2, 1.0])
    expectSame("speech: newer words replace old ones", SpeechText.merge(words([("a", 0, 1), ("bee", 1, 2)]), words([("b", 1, 2), ("c", 2, 3)])).map(\.text), ["a", "b", "c"])
    expectSame("speech: words of a second utterance are added", SpeechText.merge(words([("a", 0, 1)]), words([("b", 4, 5)])).map(\.text), ["a", "b"])

    let clip = SpeechPlacement(source: "a.mov", inS: 0.5, outS: 2, speed: 2, start: 10, cut: 0)
    let shown = SpeechText.shown(lines, [clip])
    expectSame("speech: only what is in the clip is shown", shown.map(\.text), ["Hello there.", "Again"].map { $0 == "Hello there." ? "there." : $0 })
    expectSame("speech: timeline times follow in point and speed", SpeechText.rounded(shown[0].start), 10.1)
    let halves = [SpeechPlacement(source: "a.mov", inS: 0, outS: 0.65, speed: 1, start: 0, cut: 0), SpeechPlacement(source: "a.mov", inS: 0.65, outS: 4, speed: 1, start: 0.65, cut: 1)]
    expectSame("speech: a split clip keeps its line whole", SpeechText.shown(lines, halves).map(\.text), ["Hello there.", "Again", "now"])
    expectSame("speech: a clip used twice says it twice", SpeechText.shown([lines[1]], [halves[1], SpeechPlacement(source: "a.mov", inS: 0, outS: 4, speed: 1, start: 9, cut: 2)]).count, 2)
    var kept = SpeechLine(raw: ["source": "a.mov", "in": 1, "out": 2, "text": "typed", "mine": true])
    kept.text = "typed again"
    expectSame("speech: unknown fields of a line stay", kept.raw["mine"] as? Bool ?? false, true)

    let hello = SpeechText.shown([lines[0]], [SpeechPlacement(source: "a.mov", inS: 0, outS: 4, speed: 1, start: 0, cut: 0)])
    expectSame("speech: the line said now", SpeechText.line(at: 0.5, hello)?.text ?? "", "Hello there.")
    expectSame("speech: no line in a pause", SpeechText.line(at: 2, hello) == nil, true)
    expectSame("speech: the word said now", SpeechText.word(at: 0.8, hello[0]) ?? -1, 1)
    expectSame("speech: one picture for a plain line", SpeechText.frames(hello[0], look: .plain).count, 1)
    expectSame("speech: one picture a word, without gaps", SpeechText.frames(hello[0], look: .word).map { [$0.start, $0.end] }, [[0.2, 0.7], [0.7, 1.0]])

    let same = SpeechText.retext(lines[0], "Howdy there.")
    expectSame("speech: as many words keep their times", same.words.map { [$0.start, $0.end] }, lines[0].words.map { [$0.start, $0.end] })
    expectSame("speech: and take the new text", same.words.map(\.text), ["Howdy", "there."])
    let more = SpeechText.retext(lines[0], "one two six")
    expectSame("speech: other words share the time", [more.words.count == 3, more.words.first?.start == 0.2, more.words.last?.end == 1.0], [true, true, true])
    let five = SpeechLine(source: "a", words: (0..<5).map { SpeechWord("w\($0)", Double($0), Double($0) + 0.8) })
    let some = SpeechText.parts(five, [1, 2])
    expectSame("speech: a line as it is seen, the hidden words in lines of their own", [some.seen.text] + some.rest.map(\.text), ["w1 w2", "w0", "w3 w4"])
    expectSame("speech: with the times of its words", [some.seen.inS, some.seen.outS, some.rest[1].inS], [1, 2.8, 3])
    expectSame("speech: a line seen whole stays one", SpeechText.parts(five, [0, 1, 2, 3, 4]).rest.count, 0)
    let two = SpeechText.shown([five, SpeechLine(source: "n", words: [SpeechWord("over", 0, 1)])],
                               [SpeechPlacement(source: "a", inS: 0, outS: 5, speed: 1, start: 0, cut: 0), SpeechPlacement(source: "n", inS: 0, outS: 1, speed: 1, start: 2, cut: nil)])
    expectSame("speech: one line at a time", SpeechText.single(two).map { [$0.start, $0.end] }, [[0, 2], [2, 3]])
    let moved = SpeechText.retime(lines[0], 1, 2.6)
    expectSame("speech: a new time takes the words along", [moved.words[0].start, moved.words[0].end, moved.words[1].end], [1.0, 1.8, 2.6])
    expectSame("speech: srt time", SpeechText.srtTime(3723.4567), "01:02:03,457")
    expectSame("speech: srt", SpeechText.srt(hello), "1\n00:00:00,200 --> 00:00:01,000\nHello there.\n")
    expectSame("speech: saved lines say where they are", SpeechText.stamped(lines, hello).map { $0.raw["start"] as? Double ?? -1 }, [0.2, -1, -1])

    func spans(_ list: [SpeechSpan]) -> [[Double]] { list.map { [SpeechText.rounded($0.start), SpeechText.rounded($0.end)] } }
    // 0.5 s loud, 1 s quiet, 0.5 s loud, 0.3 s quiet, loud again.
    let levels: [Float] = [-10, -10, -10, -10, -10] + Array(repeating: -60, count: 10) + [-10, -10, -10, -10, -10, -60, -60, -60, -10]
    expectSame("speech: a long pause is a silence, with its edges kept", spans(SpeechSpan.silences(levels: levels, window: 0.1)), [[0.65, 1.35]])
    expectSame("speech: quiet from the start", spans(SpeechSpan.silences(levels: Array(repeating: -60, count: 10), window: 0.1)), [[0.0, 1.0]])
    expectSame("speech: spans are joined", spans(SpeechSpan.union([SpeechSpan(start: 2, end: 3), SpeechSpan(start: 0, end: 1), SpeechSpan(start: 0.5, end: 2)])), [[0.0, 3.0]])
    let fast = SpeechPlacement(source: "a.mov", inS: 2, outS: 10, speed: 2, start: 5, cut: 0)
    let voice = SpeechPlacement(source: "n.wav", inS: 0, outS: 1, speed: 1, start: 6, cut: nil)
    let quiet = SpeechSpan.timelineSilences([fast, voice], ["a.mov": [SpeechSpan(start: 0, end: 8)], "n.wav": [SpeechSpan(start: 0, end: 1)]])
    expectSame("speech: silences on the timeline, not where the narration talks", spans(quiet), [[5.0, 6.0], [7.0, 8.0]])
    expectSame("speech: a clip without its silences, in source seconds", spans(SpeechSpan.pieces(of: fast, without: quiet)), [[4.0, 6.0], [8.0, 10.0]])
    expectSame("speech: what comes after moves up", [SpeechSpan.shifted(6.5, without: quiet), SpeechSpan.shifted(8.5, without: quiet)], [5.5, 6.5])

    func timeline(_ text: String) -> [TimelineWord] {
        text.split(separator: " ").enumerated().map { TimelineWord(text: String($0.element), span: SpeechSpan(start: Double($0.offset), end: Double($0.offset) + 0.5), cuttable: true) }
    }
    let stumbles = SpeechText.stumbles(timeline("So um we can, we can go go now"), language: "en-US")
    expectSame("speech: fillers and repeats are found", stumbles.map(\.text), ["um", "we can,", "go"])
    expectSame("speech: the first of a repeat goes", spans([stumbles[1].span]), [[1.95, 3.6]])
    expectSame("speech: um is a German word", SpeechText.stumbles(timeline("um das äh geht"), language: "de-DE").map(\.text), ["äh"])
    var told = timeline("go go"); told[0].cuttable = false
    expectSame("speech: the narration is not offered", SpeechText.stumbles(told, language: "en-US").count, 0)

    let spoken = SpeechText.sentences(timeline("One two. Three four"))
    expectSame("speech: the transcript in sentences", spoken.map(\.text), ["One two.", "Three four"])
    expectSame("speech: a sentence takes its time with it, not its neighbour's", spans(spoken.map(\.span)), [[0.0, 1.65], [1.9, 3.65]])

    func decibels(_ g: Float) -> Double { (200 * log10(Double(g))).rounded() / 10 }
    // 0.01 as a mean square is -20 dBFS; the near silent window does not count.
    expectSame("speech: a quiet clip is raised to the level", decibels(SpeechText.gain(squares: [0.01, 0.01, 0.000001], peak: 0.3, target: -16)), 4.0)
    expectSame("speech: a loud one is lowered", decibels(SpeechText.gain(squares: [0.1], peak: 0.9, target: -18)), -8.0)
    expectSame("speech: the peak sets a limit", decibels(SpeechText.gain(squares: [0.001], peak: 0.5, target: -16)), 5.0)
    expectSame("speech: silence stays as it is", SpeechText.gain(squares: [0], peak: 0, target: -16), Float(1))

    let upright = CGSize(width: 1080, height: 1920), wide = CGSize(width: 1920, height: 1080)
    expectSame("subtitles: upright stands above the apps' overlays, wide at the bottom", [SubtitlePlace.standard(upright), .standard(wide), .standard(.zero)], [.safe, .bottom, .bottom])
    expectSame("subtitles: the lower edge of each place", [SubtitlePlace.bottom, .safe, .middle].map { $0.lower(100, in: upright).rounded() }, [154, 672, 910])
}
