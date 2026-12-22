// Deploy Center — narration made in the video editor (VideoEditor.swift): recorded at the playhead with the
// microphone. Each becomes a narration segment with its file beside the JSON.

import SwiftUI
import AVFoundation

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
