// Deploy Center — narration made in the video editor (VideoEditor.swift): recorded at the playhead with the
// microphone, or spoken by a system voice from typed text. Each becomes a narration segment with its file beside the JSON.

import SwiftUI
import AVFoundation
import NaturalLanguage

extension VideoProject {
    /// A free file beside the cut.
    func narrationFile(_ ext: String) -> URL {
        let dir = url.deletingLastPathComponent()
        var n = 1
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent("narration-\(n).\(ext)").path) { n += 1 }
        return dir.appendingPathComponent("narration-\(n).\(ext)")
    }

    /// `file` lies beside the JSON and is heard from `start` on.
    func addNarration(_ file: URL, at start: Double) {
        var audio = doc["audio"] as? [String: Any] ?? [:]
        var said = audio["narration"] as? [String: Any] ?? [:]
        said["segments"] = (said["segments"] as? [[String: Any]] ?? []) + [["asset_id": file.lastPathComponent, "start_seconds": (start * 100).rounded() / 100]]
        audio["narration"] = said
        edit { doc["audio"] = audio }
    }
    /// Takes a narration segment off the timeline; its file stays.
    func removeNarration(file: URL?, at start: Double) {
        guard var audio = doc["audio"] as? [String: Any], var said = audio["narration"] as? [String: Any], var parts = said["segments"] as? [[String: Any]],
              let i = parts.firstIndex(where: { ($0["start_seconds"] as? NSNumber)?.doubleValue == start && resolve($0["asset_id"] as? String ?? "") == file }) else { return }
        parts.remove(at: i)
        said["segments"] = parts; audio["narration"] = said
        edit { doc["audio"] = audio }
    }
    /// Where new narration begins: the playhead, or the start when it stands at the end.
    var narrationStart: Double { clock.now < total - 0.05 ? clock.now : 0 }
}

/// Records the microphone while the preview plays muted.
@MainActor final class NarrationRecorder: ObservableObject {
    @Published private(set) var recording = false
    private var recorder: AVAudioRecorder?
    private var start = 0.0
    private var asking = false

    func toggle(_ p: VideoProject) {
        if recorder != nil { stop(p); return }
        guard !asking else { return }
        asking = true
        Task {
            defer { asking = false }
            // Asked only now, on the click.
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                p.note = L("The microphone is off for Deploy Center: System Settings → Privacy & Security → Microphone.", "Das Mikrofon ist für Deploy Center aus: Systemeinstellungen → Datenschutz & Sicherheit → Mikrofon.")
                return
            }
            let file = p.narrationFile("m4a")
            guard let r = try? AVAudioRecorder(url: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]), r.record() else {
                p.note = L("Recording did not start. Is a microphone connected?", "Die Aufnahme startete nicht. Ist ein Mikrofon angeschlossen?"); return
            }
            recorder = r; recording = true; start = p.narrationStart
            p.player.isMuted = true
            p.clock.scrub(to: start); p.player.play()
        }
    }
    func stop(_ p: VideoProject) {
        guard let r = recorder else { return }
        let long = r.currentTime
        r.stop(); recorder = nil; recording = false
        p.player.pause(); p.player.isMuted = false
        if long < 0.2 { r.deleteRecording() } else { p.addNarration(r.url, at: start) }
    }
}

/// Typed text as a sound file, spoken by the system voice of the text's language.
enum SystemVoice {
    /// Collects the buffers; the synthesizer calls on its own queue, one buffer after the other.
    private final class Sink: @unchecked Sendable {
        let synthesizer = AVSpeechSynthesizer()
        var file: AVAudioFile?
        var done: CheckedContinuation<Bool, Never>?
        func take(_ buffer: AVAudioBuffer, into url: URL) {
            guard let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else { return finish(file != nil) }
            do {
                if file == nil { file = try AVAudioFile(forWriting: url, settings: b.format.settings, commonFormat: b.format.commonFormat, interleaved: b.format.isInterleaved) }
                try file?.write(from: b)
            } catch { finish(false) }
        }
        func finish(_ ok: Bool) { file = nil; done?.resume(returning: ok); done = nil }
    }

    static func write(_ text: String, to url: URL) async -> Bool {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue)
        let sink = Sink()
        return await withCheckedContinuation { done in
            sink.done = done
            sink.synthesizer.write(u) { sink.take($0, into: url) }
        }
    }
}

extension VideoProject {
    /// Speaks `text` into a new file and lays it at `start`.
    func speak(_ text: String, at start: Double) async {
        let file = narrationFile("caf")
        guard await SystemVoice.write(text, to: file) else { note = L("The system voice could not speak this.", "Die Systemstimme konnte das nicht sprechen."); return }
        addNarration(file, at: start)
    }
}

/// The text to be spoken, from a button beside the microphone.
struct SpeakButton: View {
    @ObservedObject var p: VideoProject
    @State private var open = false
    @State private var text = ""
    @State private var speaking = false
    var body: some View {
        Button { open = true } label: { Image(systemName: "text.bubble") }
            .accessibilityLabel(L("Narration from text", "Sprecher aus Text")).help(L("A system voice reads your text, from the playhead on", "Eine Systemstimme liest deinen Text ab dem Abspielkopf"))
            .popover(isPresented: $open) {
                VStack(alignment: .trailing) {
                    TextEditor(text: $text).frame(width: 320, height: 90).overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator).allowsHitTesting(false)).accessibilityLabel(L("Text to speak", "Text zum Sprechen"))
                    Button(L("Add narration", "Sprecher hinzufügen")) {
                        speaking = true
                        let start = p.narrationStart
                        Task { await p.speak(text, at: start); speaking = false; open = false; text = "" }
                    }
                    .disabled(speaking || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(10)
            }
    }
}
