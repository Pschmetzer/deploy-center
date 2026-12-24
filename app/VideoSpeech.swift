// Deploy Center — speech and subtitles of the video editor (VideoEditor.swift): what the lines are in the project
// and Apple's speech recognition that makes them. The parts without AVFoundation are in VideoSpeechLogic.swift.

import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import AVFoundation
@preconcurrency import Speech

extension VideoProject {
    var subtitles: [String: Any] {
        get { doc["subtitles"] as? [String: Any] ?? [:] }
        set {
            // Something else under this name (not ours to read) is kept inside.
            var s = newValue
            if let other = doc["subtitles"], !(other is [String: Any]) { s["original"] = other }
            doc["subtitles"] = s.isEmpty ? nil : s
        }
    }
    var subtitleLines: [SpeechLine] {
        get { (subtitles["lines"] as? [[String: Any]] ?? []).map { SpeechLine(raw: $0) } }
        set { subtitles["lines"] = newValue.map(\.raw) }
    }

    /// Where each source plays: the clips one after another, the narration where it starts.
    var speechPlacements: [SpeechPlacement] {
        let st = starts()
        var out = cuts.indices.compactMap { i -> SpeechPlacement? in
            let c = cuts[i]
            guard c.primary, c.outS > c.inS else { return nil }
            return SpeechPlacement(source: c.source, inS: c.inS, outS: c.outS, speed: c.speed, start: st[c.uid] ?? 0, cut: i)
        }
        let said = ((doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? []
        for s in said {
            guard let id = s["asset_id"] as? String else { continue }
            let start = SpeechText.number(s["start_seconds"])
            var len = seconds[id] ?? .infinity
            if s["end_seconds"] != nil { len = min(len, SpeechText.number(s["end_seconds"]) - start) }
            if len.isFinite, len > 0 { out.append(SpeechPlacement(source: id, inS: 0, outS: len, speed: 1, start: start, cut: nil)) }
        }
        return out
    }
    /// Those that can be heard: a muted clip says nothing.
    private var heard: [SpeechPlacement] { speechPlacements.filter { p in p.cut.map { cuts[$0].volume != 0 } ?? true } }
    var shownSubtitles: [ShownLine] { shownBoth.all }
    /// `SpeechText.single(shownSubtitles)`: what the picture and the files use, one line at a time.
    var shownSingle: [ShownLine] { shownBoth.single }
    private var shownBoth: (all: [ShownLine], single: [ShownLine]) {
        if let m = shownMemo { return m }
        let all = SpeechText.shown(subtitleLines, heard), made = (all: all, single: SpeechText.single(all))
        shownMemo = made
        return made
    }

    /// What has to be listened to: each source with sound, from its first used second to its last.
    private var speechRanges: [(source: String, file: URL, from: Double, to: Double)] {
        var out: [String: (Double, Double)] = [:], order: [String] = []
        for p in heard {
            if out[p.source] == nil { order.append(p.source) }
            let old = out[p.source] ?? (p.inS, p.outS)
            out[p.source] = (min(old.0, p.inS), max(old.1, p.outS))
        }
        var ranges: [(source: String, file: URL, from: Double, to: Double)] = []
        for s in order {
            if let file = resolve(s), !Self.isStill(file), let r = out[s] { ranges.append((source: s, file: file, from: r.0, to: r.1)) }
        }
        return ranges
    }

    /// Listens to every clip and narration and replaces the subtitles with what was said, as one step to undo.
    func makeSubtitles(_ recognizer: SFSpeechRecognizer, onDevice: Bool, progress: (Double) -> Void) async {
        let ranges = speechRanges
        var lines: [SpeechLine] = [], failed: [String] = []
        for (n, r) in ranges.enumerated() {
            if Task.isCancelled { return }
            progress(Double(n) / Double(ranges.count))
            do {
                let words = try await SpeechRecognition.words(in: r.file, from: r.from, to: r.to, with: recognizer, onDevice: onDevice)
                lines += SpeechText.lines(source: r.source, words: words)
            } catch { failed.append("\((r.source as NSString).lastPathComponent): \(error.localizedDescription)") }
        }
        if Task.isCancelled { return }
        guard !lines.isEmpty else {
            note = failed.first.map { L("Could not read the speech. ", "Die Sprache ließ sich nicht lesen. ") + $0 } ?? L("No speech was heard.", "Es war keine Sprache zu hören.")
            return
        }
        edit { subtitleLines = lines }
        note = failed.isEmpty ? L("Subtitles made.", "Untertitel erstellt.") : L("Subtitles made. Without: ", "Untertitel erstellt. Ohne: ") + failed.joined(separator: ", ")
    }
}

extension VideoProject {
    nonisolated static let srtKey = "videoExportSRT"

    var subtitleChoices: (look: Binding<SubtitleLook>, burn: Binding<Bool>, place: Binding<SubtitlePlace>, size: Binding<SubtitleSize>) {
        (Binding(get: { self.subtitleLook }, set: { v in self.edit { self.subtitles["look"] = v.rawValue } }),
         Binding(get: { self.subtitlesInPicture }, set: { v in self.edit { self.subtitles["burn"] = v } }),
         Binding(get: { self.subtitlePlace(for: self.built?.1?.renderSize ?? .zero) }, set: { v in self.edit { self.subtitles["place"] = v.rawValue } }),
         Binding(get: { self.subtitleSize }, set: { v in self.edit { self.subtitles["size"] = v.rawValue } }))
    }

    /// Changes a line as it is seen, nil deletes it. Words of it that a cut hides or shows elsewhere stay, as lines of
    /// their own at the end, so the rows keep their places.
    private func change(_ s: ShownLine, _ f: (SpeechLine) -> SpeechLine?) {
        var lines = subtitleLines
        guard lines.indices.contains(s.line) else { return }
        let (seen, rest) = SpeechText.parts(lines[s.line], s.has)
        let new = f(seen)
        lines += rest
        if let new { lines[s.line] = new } else { lines.remove(at: s.line) }
        edit { subtitleLines = lines }
    }
    /// `was` is the line before the typing: with its text back, the times of its words are back too.
    func setSubtitleText(_ s: ShownLine, _ text: String, was: SpeechLine? = nil) {
        guard text != s.text else { return }
        change(s) { l in
            if let was, was.text == text, was.id == l.id { return was }
            return SpeechText.retext(l, text)
        }
    }
    /// The line as the JSON has it, when all of it is seen.
    func wholeLine(_ s: ShownLine) -> SpeechLine? {
        let lines = subtitleLines
        return lines.indices.contains(s.line) && lines[s.line].text == s.text ? lines[s.line] : nil
    }
    /// New start and end on the timeline.
    func setSubtitleTimes(_ s: ShownLine, start: Double, end: Double) {
        guard abs(start - s.start) > 0.004 || abs(end - s.end) > 0.004 else { return }
        change(s) { l in
            let from = abs(start - s.start) > 0.004 ? s.first.source(at: start) : l.inS
            let to = abs(end - s.end) > 0.004 ? s.last.source(at: end) : l.outS
            return SpeechText.retime(l, from, to)
        }
    }
    func removeSubtitle(_ s: ShownLine) { change(s) { _ in nil } }
    /// An empty line of two seconds from `t` on, in what is heard there (a clip before the narration): for words the
    /// recognition missed. Its key in the list, nil when nothing is heard.
    func addSubtitle(at t: Double) -> String? {
        let now = min(t, max(0, total - 0.05))
        guard let p = heard.first(where: { now >= $0.start && now < $0.start + $0.length }) else {
            note = L("Nothing is heard here, so there is no line to add.", "Hier ist nichts zu hören, deshalb gibt es keine Zeile anzulegen."); return nil
        }
        // Near the end of the clip it starts early enough to be read.
        let from = max(p.inS, min(p.source(at: now), p.outS - 0.5 * p.speed))
        var line = SpeechLine(source: p.source, words: [])
        line.inS = from; line.outS = min(p.outS, from + 2 * p.speed)
        edit { subtitleLines += [line] }
        return shownSubtitles.first { $0.id == line.id && $0.first == p }?.key
    }

    /// Before the file is written: where each line is on the timeline now.
    func stampSubtitles() {
        guard !subtitleLines.isEmpty else { return }
        subtitleLines = SpeechText.stamped(subtitleLines, shownSubtitles)
    }

    /// `<export>.srt`, when the box in the save panel is ticked.
    /// The failure as a sentence, nil when it was written or not wanted. An existing file of that name is kept: the
    /// subtitles go to a free name beside it.
    func writeSubtitleFile(beside video: URL, _ src: ExportSource) -> String? {
        guard UserDefaults.standard.bool(forKey: Self.srtKey), !src.said.isEmpty else { return nil }
        var out = video.deletingPathExtension().appendingPathExtension("srt")
        if FileManager.default.fileExists(atPath: out.path) {
            let base = video.deletingPathExtension()
            var n = 2
            while FileManager.default.fileExists(atPath: base.path + " \(n).srt") { n += 1 }
            out = URL(fileURLWithPath: base.path + " \(n).srt")
        }
        return writeSRT(SpeechText.within(src.said, src.span), to: out)
    }
    private func writeSRT(_ shown: [ShownLine], to out: URL) -> String? {
        do { try SpeechText.srt(shown).write(to: out, atomically: true, encoding: .utf8); return nil }
        catch { return L("Could not write the subtitle file: ", "Die Untertiteldatei ließ sich nicht schreiben: ") + error.localizedDescription }
    }
    func saveSRT() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".srt"
        if p.runModal() == .OK, let out = p.url, let why = writeSRT(SpeechText.single(shownSubtitles), to: out) { note = why }
    }
}

extension VideoProject {
    /// The level the clips' sound is brought to (in the file `metadata.voice_level_db`); nil leaves it as recorded.
    var voiceLevel: Double? {
        get { ((doc["audio"] as? [String: Any])?["voice_level_db"] as? NSNumber)?.doubleValue }
        set {
            var audio = doc["audio"] as? [String: Any] ?? [:]
            audio["voice_level_db"] = newValue
            doc["audio"] = audio.isEmpty ? nil : audio
        }
    }
    var levelsVoice: Binding<Bool> {
        Binding(get: { self.voiceLevel != nil }, set: { on in self.edit { self.voiceLevel = on ? -18 : nil } })
    }

    private static var levelled: [String: URL] = [:]
    /// The sound of a clip at that level, as a file of its own that starts with the clip; nil to take the clip's own.
    func levelledSound(_ file: URL, _ range: CMTimeRange) async -> URL? {
        guard let target = voiceLevel else { return nil }
        Self.removeOldFiles()
        let day = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(file.path)|\(day)|\(range.start.seconds)|\(range.duration.seconds)|\(target)"
        if let u = Self.levelled[key], FileManager.default.fileExists(atPath: u.path) { return u }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("dc-level-\(UUID().uuidString).caf")
        guard (try? await SpeechAudio.level(file, range: range, target: target, to: out)) == true else {
            try? FileManager.default.removeItem(at: out); return nil
        }
        Self.levelled[key] = out
        return out
    }
}

/// Apple's recogniser over a part of a file.
enum SpeechRecognition {
    static func allowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    /// Words with their seconds in the source file.
    static func words(in file: URL, from: Double, to: Double, with recognizer: SFSpeechRecognizer, onDevice: Bool) async throws -> [SpeechWord] {
        let asset = AVURLAsset(url: file)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { return [] }
        let whole = try await asset.load(.duration).seconds
        let end = min(to, whole)
        // Apple's servers take about a minute at a time; on the Mac there is no limit.
        let step = onDevice ? max(1, end - from) : 55
        var out: [SpeechWord] = [], at = from
        while at < end - 0.1 {
            try Task.checkCancellation()
            let len = min(step, end - at)
            let part = FileManager.default.temporaryDirectory.appendingPathComponent("dc-speech-\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: part) }
            guard let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileWriteUnknown) }
            s.timeRange = CMTimeRange(start: CMTime(seconds: at, preferredTimescale: 600), duration: CMTime(seconds: len, preferredTimescale: 600))
            try await s.export(to: part, as: .m4a)
            out += try await heard(part, recognizer, onDevice: onDevice).map { w in var w = w; w.start += at; w.end += at; return w }
            at += len
        }
        return out
    }

    private static func heard(_ url: URL, _ recognizer: SFSpeechRecognizer, onDevice: Bool) async throws -> [SpeechWord] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = onDevice
        request.addsPunctuation = true
        // On the Mac a pause ends an utterance and the final result may hold only the last one: collect each as it ends.
        request.shouldReportPartialResults = true
        let box = Heard()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                box.task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal || result.speechRecognitionMetadata != nil {
                        box.words = SpeechText.merge(box.words, result.bestTranscription.segments.map { SpeechWord($0.substring, $0.timestamp, $0.timestamp + $0.duration) })
                    }
                    guard !box.done, error != nil || result?.isFinal == true else { return }
                    box.done = true
                    // 1110: nothing that sounds like speech, which is no failure.
                    if let error, box.words.isEmpty, (error as NSError).code != 1110 { c.resume(throwing: error) } else { c.resume(returning: box.words) }
                }
            }
        } onCancel: { box.task?.cancel() }
    }

    /// Filled by the recogniser's callbacks, which come one after another on its queue.
    private final class Heard: @unchecked Sendable {
        var words: [SpeechWord] = []
        var done = false
        var task: SFSpeechRecognitionTask?
    }
}
