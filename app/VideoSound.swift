// Deploy Center — the sound of the video editor (VideoEditor.swift): volume and fades of the clips, narration volume,
// ducking, and the audio mix that the preview and the export both play.

import SwiftUI
import AVFoundation

private func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
private func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

enum SoundMath {
    struct Ramp: Equatable { let start, end: Double, from, to: Float }

    /// A level over 0…`total` as straight pieces, broken at `points`. `level` may jump there, so each piece is
    /// measured inside it.
    static func ramps(_ points: [Double], total: Double, level: (Double) -> Double) -> [Ramp] {
        let at = Set(([0, total] + points).map { (min(max(0, $0), total) * 600).rounded() / 600 }).sorted()
        return zip(at, at.dropFirst()).map { a, b in
            let x = level(a + (b - a) / 4), y = level(a + (b - a) * 3 / 4)
            func fit(_ v: Double) -> Float { Float(min(1, max(0, v))) }
            return Ramp(start: a, end: b, from: fit(1.5 * x - 0.5 * y), to: fit(1.5 * y - 0.5 * x))
        }
    }

    /// The level `t` seconds into something `length` long that fades in and out.
    static func fade(_ t: Double, length: Double, in fadeIn: Double, out fadeOut: Double) -> Double {
        (fadeIn > 0 ? min(1, max(0, t / fadeIn)) : 1) * (fadeOut > 0 ? min(1, max(0, (length - t) / fadeOut)) : 1)
    }

    /// The stretches during which something is heard; ones closer than `gap` count as one, the music stays down between.
    static func merged(_ spans: [ClosedRange<Double>], gap: Double) -> [ClosedRange<Double>] {
        spans.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { out, s in
            if let last = out.last, s.lowerBound - last.upperBound <= gap { out[out.count - 1] = last.lowerBound...max(last.upperBound, s.upperBound) } else { out.append(s) }
        }
    }

    /// The music's level at `t`: `gain` while something is heard, going there over `attack` and back over `release`.
    static func duck(_ t: Double, under spans: [ClosedRange<Double>], gain: Double, attack: Double, release: Double) -> Double {
        spans.map { s in
            let away = t < s.lowerBound ? (s.lowerBound - t) / max(attack, 0.001) : t > s.upperBound ? (t - s.upperBound) / max(release, 0.001) : 0
            return gain + (1 - gain) * min(1, away)
        }.min() ?? 1
    }
}

/// `music.ducking` of the JSON: true, or how much in dB and how fast.
struct Ducking: Equatable { var on = false, db = 12.0, attack = 0.25, release = 0.5 }

extension VideoCut {
    var volume: Double { min(1, max(0, num(raw["volume"]) ?? 1)) }
    var fadeIn: Double { max(0, num(raw["fade_in_seconds"]) ?? 0) }
    var fadeOut: Double { max(0, num(raw["fade_out_seconds"]) ?? 0) }
}

/// The sound tracks of the preview as it was built; the mix is made again from them when only a level changes.
struct SoundPlan {
    var clips: AVMutableCompositionTrack?
    var narration: [AVMutableCompositionTrack] = []
    var music: AVMutableCompositionTrack?
    var total = 0.0
}

extension VideoProject {
    /// Narration and music under the cut; `held` keeps their files open while they are inserted.
    /// `missing`: the files that are not there or cannot be read, so they are not left out without a word.
    func laySound(_ comp: AVMutableComposition, clips: AVMutableCompositionTrack, total: CMTime, held: inout [AVURLAsset]) async -> (plan: SoundPlan, seconds: [String: Double], missing: [String]) {
        var plan = SoundPlan(clips: clips, total: total.seconds), seconds: [String: Double] = [:], missing: [String] = []
        let audio = doc["audio"] as? [String: Any]
        for s in (audio?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? [] {
            guard let id = s["asset_id"] as? String else { continue }
            guard let u = resolve(id) else { missing.append(id); continue }
            let file = AVURLAsset(url: u); held.append(file)
            guard let a = try? await file.loadTracks(withMediaType: .audio).first, let d = try? await file.load(.duration),
                  let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { missing.append(id); continue }
            seconds[id] = d.seconds
            let start = num(s["start_seconds"]) ?? 0
            let len = num(s["end_seconds"]).map { min(d, time($0 - start)) } ?? d
            try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: a, at: time(start))
            plan.narration.append(tr)
        }
        if let id = music?["asset_id"] as? String {
            if let u = resolve(id) {
                let file = AVURLAsset(url: u); held.append(file)
                if let a = try? await file.loadTracks(withMediaType: .audio).first, let d = try? await file.load(.duration),
                   let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    seconds[id] = d.seconds
                    try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: min(d, total)), of: a, at: .zero)
                    plan.music = tr
                } else { missing.append(id) }
            } else { missing.append(id) }
        }
        return (plan, seconds, missing)
    }

    var narrationVolume: Double {
        min(1, max(0, num(((doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["volume"]) ?? 1))
    }
    func setNarrationVolume(_ value: Double) {
        let v = (value * 100).rounded() / 100
        guard v != narrationVolume, var audio = doc["audio"] as? [String: Any], var said = audio["narration"] as? [String: Any] else { return }
        said["volume"] = v; audio["narration"] = said
        edit { doc["audio"] = audio }
    }
    var ducking: Ducking {
        var d = Ducking()
        guard let m = music else { return d }
        if let o = m["ducking"] as? [String: Any] {
            d.on = o["enabled"] as? Bool ?? true
            d.db = abs(num(o["reduction_db"]) ?? d.db)
            d.attack = num(o["attack_ms"]).map { $0 / 1000 } ?? d.attack
            d.release = num(o["release_ms"]).map { $0 / 1000 } ?? d.release
        } else {
            d.on = m["ducking"] as? Bool ?? false
            d.db = num(m["ducking_db"]) ?? d.db
        }
        return d
    }
    func setDucking(on: Bool, db: Double) {
        guard var m = music, on != ducking.on || db.rounded() != ducking.db else { return }
        // The older top-level `music` allows only a switch there, so the amount goes beside it.
        if doc["music"] != nil, (doc["audio"] as? [String: Any])?["music"] == nil {
            m["ducking"] = on; m["ducking_db"] = db.rounded()
        } else {
            var o = m["ducking"] as? [String: Any] ?? [:]
            o["enabled"] = on; o["reduction_db"] = db.rounded(); m["ducking"] = o
        }
        edit { setMusic(m) }
    }

    /// While a slider moves: the running player gets the new levels, the preview is not built again.
    func liveMix(narration: Double? = nil) { player.currentItem?.audioMix = soundMix(sound, narration: narration) }

    func soundMix(_ plan: SoundPlan, narration: Double? = nil) -> AVAudioMix? {
        var out: [AVMutableAudioMixInputParameters] = []
        func add(_ track: AVMutableCompositionTrack, _ ramps: [SoundMath.Ramp]) {
            let p = AVMutableAudioMixInputParameters(track: track)
            for r in ramps where time(r.end) > time(r.start) {
                p.setVolumeRamp(fromStartVolume: r.from, toEndVolume: r.to, timeRange: CMTimeRange(start: time(r.start), end: time(r.end)))
            }
            out.append(p)
        }
        let primary = cuts.filter(\.primary), starts = starts()
        if let track = plan.clips, !track.segments.isEmpty, primary.contains(where: { $0.volume < 1 || $0.fadeIn > 0 || $0.fadeOut > 0 }) {
            let points = primary.flatMap { c -> [Double] in
                let a = starts[c.uid] ?? 0, b = a + c.length
                return [a, a + c.fadeIn, b - c.fadeOut, b]
            }
            add(track, SoundMath.ramps(points, total: plan.total) { t in
                guard let c = primary.first(where: { let a = starts[$0.uid] ?? 0; return t >= a && t < a + $0.length }) else { return 1 }
                return c.volume * SoundMath.fade(t - (starts[c.uid] ?? 0), length: c.length, in: c.fadeIn, out: c.fadeOut)
            })
        }
        let voice = narration ?? narrationVolume
        if voice < 1 { for track in plan.narration where !track.segments.isEmpty { add(track, [.init(start: 0, end: plan.total, from: Float(voice), to: Float(voice))]) } }
        if let track = plan.music, !track.segments.isEmpty {
            let length = track.timeRange.end.seconds
            let fadeIn = max(0, num(music?["fade_in_seconds"]) ?? 0), fadeOut = min(length, max(0, num(music?["fade_out_seconds"]) ?? 0))
            let d = ducking, gain = pow(10, -d.db / 20)
            var spans: [ClosedRange<Double>] = []
            if d.on {
                func heard(_ t: AVMutableCompositionTrack) -> [ClosedRange<Double>] {
                    t.segments.filter { !$0.isEmpty }.map { $0.timeMapping.target.start.seconds...$0.timeMapping.target.end.seconds }
                }
                if voice > 0 { spans = plan.narration.flatMap(heard) }
                // Clip sound: where the clip track has any, and the clip is not muted.
                let loud = primary.filter { $0.volume > 0 && $0.length > 0 }.map { c in (starts[c.uid] ?? 0)...((starts[c.uid] ?? 0) + c.length) }
                spans += (plan.clips.map(heard) ?? []).flatMap { s in loud.compactMap { l in
                    let a = max(s.lowerBound, l.lowerBound), b = min(s.upperBound, l.upperBound)
                    return b - a > 0.01 ? a...b : nil
                } }
                spans = SoundMath.merged(spans, gap: d.attack + d.release)
            }
            let points = [fadeIn, length - fadeOut, length] + spans.flatMap { [$0.lowerBound - d.attack, $0.lowerBound, $0.upperBound, $0.upperBound + d.release] }
            add(track, SoundMath.ramps(points, total: plan.total) { t in
                musicVolume * SoundMath.fade(t, length: length, in: fadeIn, out: fadeOut) * SoundMath.duck(t, under: spans, gain: gain, attack: d.attack, release: d.release)
            })
        }
        guard !out.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = out
        return mix
    }

    /// Sets a number of a clip; its usual value leaves the file as it was.
    func setSound(_ uid: UUID, _ key: String, _ value: Double) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        let usual = key == "volume" ? 1.0 : 0.0, v = (value * 100).rounded() / 100
        guard v != num(cuts[i].raw[key]) ?? usual else { return }
        edit { cuts[i].raw[key] = v == usual ? nil : v }
    }
}

/// Volume and fades of the clip picked by “Sound …”.
struct ClipSoundPopover: ViewModifier {
    @ObservedObject var p: VideoProject
    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { p.soundClip != nil }, set: { if !$0 { p.soundClip = nil } }), arrowEdge: .top) {
            if let c = p.cuts.first(where: { $0.uid == p.soundClip }) {
                Form {
                    Text(c.id).bold()
                    Toggle(L("Mute", "Stumm"), isOn: Binding(get: { c.volume == 0 }, set: { p.setSound(c.uid, "volume", $0 ? 0 : 1) }))
                    CleanSoundToggle(p: p, cut: c)
                    LevelSlider(name: L("Volume", "Lautstärke"), value: c.volume, range: 0...1) { p.setSound(c.uid, "volume", $0) }
                    LevelSlider(name: L("Fade in (s)", "Einblenden (s)"), value: c.fadeIn, range: 0...5) { p.setSound(c.uid, "fade_in_seconds", $0) }
                    LevelSlider(name: L("Fade out (s)", "Ausblenden (s)"), value: c.fadeOut, range: 0...5) { p.setSound(c.uid, "fade_out_seconds", $0) }
                }
                .id(c.uid).frame(width: 280).padding(12)
            }
        }
    }
}

/// A slider that counts when it is let go, so one drag is one step to undo.
struct LevelSlider: View {
    let name: String
    let value: Double
    let range: ClosedRange<Double>
    var live: (Double) -> Void = { _ in }
    let done: (Double) -> Void
    @State private var slide = Sliding()
    var body: some View {
        let v = slide.value ?? value
        Slider(value: Binding(get: { v }, set: { if let now = slide.set($0) { done(now) }; live($0) }), in: range) {
            Text(name + " " + v.formatted(.number.precision(.fractionLength(range.upperBound > 1 ? 1 : 2))))
        } onEditingChanged: { on in if let now = slide.hold(on) { done(now) } }
    }
}

/// The sound beside the editor's tools: how loud the narration is, and ducking.
struct SoundTools: View {
    @ObservedObject var p: VideoProject
    @State private var ducks = false
    @StateObject private var recorder = NarrationRecorder()
    var body: some View {
        Button { recorder.toggle(p) } label: { Image(systemName: recorder.recording ? "stop.circle.fill" : "mic").foregroundStyle(recorder.recording ? Color.red : .primary) }
            .accessibilityLabel(recorder.recording ? L("Stop recording", "Aufnahme beenden") : L("Record narration", "Sprecher aufnehmen"))
            .help(L("Records narration from the playhead while the preview plays muted", "Nimmt ab dem Abspielkopf den Sprecher auf, die Vorschau läuft stumm"))
            .onDisappear { recorder.stop(p) }
        SpeakButton(p: p)
        if p.soundRows().contains(where: { !$0.music }) {
            LevelSlider(name: L("Narration", "Sprecher"), value: p.narrationVolume, range: 0...1, live: { p.liveMix(narration: $0) }) { p.setNarrationVolume($0) }
                .frame(width: 180).font(.caption)
        }
        if p.music != nil {
            Button { ducks = true } label: { Image(systemName: p.ducking.on ? "waveform.badge.minus" : "waveform") }
                .accessibilityLabel(L("Ducking", "Musik absenken")).help(L("Music quieter while narration or a clip's sound is heard", "Musik leiser, während Sprecher oder Ton eines Clips zu hören ist"))
                .popover(isPresented: $ducks) {
                    Form {
                        Toggle(L("Music quieter under speech and clip sound", "Musik unter Sprache und Clip-Ton leiser"), isOn: Binding(get: { p.ducking.on }, set: { p.setDucking(on: $0, db: p.ducking.db) }))
                        LevelSlider(name: L("Quieter by (dB)", "Leiser um (dB)"), value: p.ducking.db, range: 3...24) { p.setDucking(on: p.ducking.on, db: $0) }
                            .disabled(!p.ducking.on)
                    }
                    .frame(width: 320).padding(12)
                }
        }
    }
}
