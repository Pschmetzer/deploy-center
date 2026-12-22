// Speech and subtitles of the video editor, the parts without AVFoundation (app/VideoSpeechLogic.swift).
import Foundation

func suite_video_speech() {
    func words(_ list: [(String, Double, Double)]) -> [SpeechWord] { list.map { SpeechWord($0.0, $0.1, $0.2) } }

    let said = words([("Hello", 0.2, 0.6), ("there.", 0.7, 1.0), ("Again", 1.2, 1.6), ("now", 3.0, 3.4)])
    let lines = SpeechText.lines(source: "a.mov", words: said)
    expect("speech: a line ends with the sentence and at a pause", lines.map(\.text), ["Hello there.", "Again", "now"])
    expect("speech: a line keeps its source seconds", [lines[0].inS, lines[0].outS], [0.2, 1.0])
    expect("speech: newer words replace old ones", SpeechText.merge(words([("a", 0, 1), ("bee", 1, 2)]), words([("b", 1, 2), ("c", 2, 3)])).map(\.text), ["a", "b", "c"])
    expect("speech: words of a second utterance are added", SpeechText.merge(words([("a", 0, 1)]), words([("b", 4, 5)])).map(\.text), ["a", "b"])

    let clip = SpeechPlacement(source: "a.mov", inS: 0.5, outS: 2, speed: 2, start: 10, cut: 0)
    let shown = SpeechText.shown(lines, [clip])
    expect("speech: only what is in the clip is shown", shown.map(\.text), ["Hello there.", "Again"].map { $0 == "Hello there." ? "there." : $0 })
    expect("speech: timeline times follow in point and speed", SpeechText.rounded(shown[0].start), 10.1)
    let halves = [SpeechPlacement(source: "a.mov", inS: 0, outS: 0.65, speed: 1, start: 0, cut: 0), SpeechPlacement(source: "a.mov", inS: 0.65, outS: 4, speed: 1, start: 0.65, cut: 1)]
    expect("speech: a split clip keeps its line whole", SpeechText.shown(lines, halves).map(\.text), ["Hello there.", "Again", "now"])
    expect("speech: a clip used twice says it twice", SpeechText.shown([lines[1]], [halves[1], SpeechPlacement(source: "a.mov", inS: 0, outS: 4, speed: 1, start: 9, cut: 2)]).count, 2)
    var kept = SpeechLine(raw: ["source": "a.mov", "in": 1, "out": 2, "text": "typed", "mine": true])
    kept.text = "typed again"
    expect("speech: unknown fields of a line stay", kept.raw["mine"] as? Bool ?? false, true)

    let hello = SpeechText.shown([lines[0]], [SpeechPlacement(source: "a.mov", inS: 0, outS: 4, speed: 1, start: 0, cut: 0)])
    expect("speech: the line said now", SpeechText.line(at: 0.5, hello)?.text ?? "", "Hello there.")
    expect("speech: no line in a pause", SpeechText.line(at: 2, hello) == nil, true)
    expect("speech: the word said now", SpeechText.word(at: 0.8, hello[0]) ?? -1, 1)
    expect("speech: one picture for a plain line", SpeechText.frames(hello[0], look: .plain).count, 1)
    expect("speech: one picture a word, without gaps", SpeechText.frames(hello[0], look: .word).map { [$0.start, $0.end] }, [[0.2, 0.7], [0.7, 1.0]])

    let same = SpeechText.retext(lines[0], "Howdy there.")
    expect("speech: as many words keep their times", same.words.map { [$0.start, $0.end] }, lines[0].words.map { [$0.start, $0.end] })
    expect("speech: and take the new text", same.words.map(\.text), ["Howdy", "there."])
    let more = SpeechText.retext(lines[0], "one two six")
    expect("speech: other words share the time", [more.words.count == 3, more.words.first?.start == 0.2, more.words.last?.end == 1.0], [true, true, true])
    let moved = SpeechText.retime(lines[0], 1, 2.6)
    expect("speech: a new time takes the words along", [moved.words[0].start, moved.words[0].end, moved.words[1].end], [1.0, 1.8, 2.6])
    expect("speech: srt time", SpeechText.srtTime(3723.4567), "01:02:03,457")
    expect("speech: srt", SpeechText.srt(hello), "1\n00:00:00,200 --> 00:00:01,000\nHello there.\n")
    expect("speech: saved lines say where they are", SpeechText.stamped(lines, hello).map { $0.raw["start"] as? Double ?? -1 }, [0.2, -1, -1])
}
