// Deploy Center — a small video editor for cuts made by OpenMontage. It reads the `edit_decisions.json`
// that OpenMontage writes (cuts with source, in, out, speed; narration; music; subtitles), plays the cut
// with AVFoundation and lets you trim, split, reorder, delete and change the music volume. Save writes the
// same file back (every other field kept, the first original kept as .bak), so Claude or OpenMontage can
// render it again; Export writes an MP4 of the preview. Opened by deploycenter://video?path=… or View menu.

import SwiftUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers

struct VideoCut: Identifiable {
    var uid = UUID()
    var id: String { raw["id"] as? String ?? "" }
    var raw: [String: Any]
    var source: String { raw["source"] as? String ?? "" }
    var inS: Double { get { num(raw["in_seconds"]) } set { raw["in_seconds"] = (newValue * 100).rounded() / 100 } }
    var outS: Double { get { num(raw["out_seconds"]) } set { raw["out_seconds"] = (newValue * 100).rounded() / 100 } }
    var speed: Double { get { let s = num(raw["speed"]); return s > 0 ? s : 1 } set { raw["speed"] = newValue } }
    var primary: Bool { (raw["layer"] as? String ?? "primary") == "primary" }
    /// Seconds on the finished timeline.
    var length: Double { max(0, outS - inS) / speed }
}

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
private func sec(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

@MainActor final class VideoProject: ObservableObject {
    let url: URL
    @Published var cuts: [VideoCut] = []
    @Published var musicVolume: Double = 1
    @Published var dirty = false
    @Published var note = ""
    @Published var exporting = false
    let player = AVPlayer()
    private var doc: [String: Any] = [:]
    private var assets: [String: String] = [:]
    private var generation = 0
    private var built: (AVComposition, AVVideoComposition?, AVAudioMix?)?

    init(path: String) {
        url = URL(fileURLWithPath: path)
        if !path.isEmpty { load() }
    }

    static func pick() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.message = L("Choose an edit_decisions.json from OpenMontage", "edit_decisions.json aus OpenMontage wählen")
        return p.runModal() == .OK ? p.url?.path : nil
    }

    func load() {
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            note = L("Could not read \(url.lastPathComponent).", "\(url.lastPathComponent) ließ sich nicht lesen."); return
        }
        doc = o
        cuts = (o["cuts"] as? [[String: Any]] ?? []).map { VideoCut(raw: $0) }
        let music = (o["audio"] as? [String: Any])?["music"] as? [String: Any] ?? o["music"] as? [String: Any]
        musicVolume = (music?["volume"] as? NSNumber)?.doubleValue ?? 1
        assets = [:]
        for dir in [url.deletingLastPathComponent(), url.deletingLastPathComponent().deletingLastPathComponent()] {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for f in files where f.hasPrefix("asset_manifest") && f.hasSuffix(".json") {
                guard let d = try? Data(contentsOf: dir.appendingPathComponent(f)),
                      let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                for a in m["assets"] as? [[String: Any]] ?? [] {
                    if let id = a["id"] as? String, let p = a["path"] as? String { assets[id] = p }
                }
            }
        }
        dirty = false
    }

    /// A cut's source as a file: an absolute path, a path next to the JSON (or one or two folders up),
    /// or an asset id from asset_manifest.json, the same order OpenMontage resolves them in.
    func resolve(_ s: String) -> URL? {
        let p = assets[s] ?? s
        if p.hasPrefix("/") { return FileManager.default.fileExists(atPath: p) ? URL(fileURLWithPath: p) : nil }
        var base = url.deletingLastPathComponent()
        for _ in 0..<3 {
            let u = base.appendingPathComponent(p)
            if FileManager.default.fileExists(atPath: u.path) { return u }
            base = base.deletingLastPathComponent()
        }
        return nil
    }

    var total: Double { cuts.filter(\.primary).reduce(0) { $0 + $1.length } }

    /// Start of each primary cut on the finished timeline, by uid.
    func starts() -> [UUID: Double] {
        var t = 0.0, r: [UUID: Double] = [:]
        for c in cuts where c.primary { r[c.uid] = t; t += c.length }
        return r
    }

    func changed() { dirty = true }

    /// The output frame from `metadata.resolution` ("1080x1920"); nil means the first video's frame.
    static func frame(_ doc: [String: Any]) -> CGSize? {
        let parts = ((doc["metadata"] as? [String: Any])?["resolution"] as? String)?.lowercased().split(separator: "x").compactMap { Double($0) } ?? []
        return parts.count == 2 && parts[0] > 0 && parts[1] > 0 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    /// Splits the cut under the playhead in two at that point.
    func splitAtPlayhead() {
        let now = player.currentTime().seconds
        let st = starts()
        guard let i = cuts.firstIndex(where: { c in c.primary && (st[c.uid] ?? 0) < now && now < (st[c.uid] ?? 0) + c.length }) else { return }
        let at = cuts[i].inS + (now - (st[cuts[i].uid] ?? 0)) * cuts[i].speed
        var a = cuts[i], b = cuts[i]
        a.outS = at; b.inS = at
        b.uid = UUID()
        b.raw["id"] = a.id + "-b"
        cuts.replaceSubrange(i...i, with: [a, b])
        changed()
    }

    /// The preview: primary cuts one after another (images and missing files as black), narration and
    /// music laid under them. Every clip is scaled to fill the frame of the first video.
    func rebuild() async {
        generation += 1
        let mine = generation
        let comp = AVMutableComposition()
        guard let vt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let at = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vt)
        var size = Self.frame(doc), t = CMTime.zero, missing: [String] = []
        for c in cuts where c.primary && c.outS > c.inS {
            let dur = sec(c.outS - c.inS)
            let shownDur = sec((c.outS - c.inS) / c.speed)
            guard let u = resolve(c.source) else { missing.append(c.source); vt.insertEmptyTimeRange(CMTimeRange(start: t, duration: shownDur)); t = t + shownDur; continue }
            let asset = AVURLAsset(url: u)
            let range = CMTimeRange(start: sec(c.inS), duration: dur)
            guard let v = try? await asset.loadTracks(withMediaType: .video).first,
                  (try? vt.insertTimeRange(range, of: v, at: t)) != nil else {
                missing.append(c.source); vt.insertEmptyTimeRange(CMTimeRange(start: t, duration: shownDur)); t = t + shownDur; continue
            }
            if let a = try? await asset.loadTracks(withMediaType: .audio).first { try? at.insertTimeRange(range, of: a, at: t) }
            let natural = (try? await v.load(.naturalSize)) ?? .zero
            let pref = (try? await v.load(.preferredTransform)) ?? .identity
            let shown = natural.applying(pref)
            let box = CGSize(width: abs(shown.width), height: abs(shown.height))
            if size == nil { size = box }
            if let size, box.width > 0, box.height > 0 {
                let k = max(size.width / box.width, size.height / box.height)
                let fix = pref.concatenating(CGAffineTransform(translationX: shown.width < 0 ? box.width : 0, y: shown.height < 0 ? box.height : 0))
                let fill = fix.concatenating(CGAffineTransform(scaleX: k, y: k))
                    .concatenating(CGAffineTransform(translationX: (size.width - box.width * k) / 2, y: (size.height - box.height * k) / 2))
                layer.setTransform(fill, at: t)
            }
            if c.speed != 1 {
                let r = CMTimeRange(start: t, duration: dur), to = sec((c.outS - c.inS) / c.speed)
                vt.scaleTimeRange(r, toDuration: to); at.scaleTimeRange(r, toDuration: to)
                t = t + to
            } else { t = t + dur }
        }
        // Narration and music under the cut.
        var mix: [AVMutableAudioMixInputParameters] = []
        let audio = doc["audio"] as? [String: Any]
        for s in (audio?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? [] {
            guard let id = s["asset_id"] as? String, let u = resolve(id), let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let a = try? await AVURLAsset(url: u).loadTracks(withMediaType: .audio).first,
                  let d = try? await AVURLAsset(url: u).load(.duration) else { continue }
            let start = sec(num(s["start_seconds"]))
            let len = s["end_seconds"] != nil ? min(d, sec(num(s["end_seconds"]) - num(s["start_seconds"]))) : d
            try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: a, at: start)
        }
        let music = audio?["music"] as? [String: Any] ?? doc["music"] as? [String: Any]
        if let id = music?["asset_id"] as? String, let u = resolve(id),
           let a = try? await AVURLAsset(url: u).loadTracks(withMediaType: .audio).first,
           let d = try? await AVURLAsset(url: u).load(.duration),
           let tr = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? tr.insertTimeRange(CMTimeRange(start: .zero, duration: min(d, t)), of: a, at: .zero)
            let p = AVMutableAudioMixInputParameters(track: tr)
            p.setVolume(Float(musicVolume), at: .zero)
            mix.append(p)
        }
        var vc: AVMutableVideoComposition?
        if let size, t > .zero {
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = CMTimeRange(start: .zero, duration: t)
            ins.layerInstructions = [layer]
            let v = AVMutableVideoComposition()
            v.renderSize = size; v.frameDuration = CMTime(value: 1, timescale: 30); v.instructions = [ins]
            vc = v
        }
        let am: AVMutableAudioMix? = mix.isEmpty ? nil : { let m = AVMutableAudioMix(); m.inputParameters = mix; return m }()
        guard mine == generation, !Task.isCancelled else { return }
        built = (comp, vc, am)
        let item = AVPlayerItem(asset: comp)
        item.videoComposition = vc
        item.audioMix = am
        let keep = player.currentTime()
        player.replaceCurrentItem(with: item)
        await player.seek(to: min(keep, t))
        note = missing.isEmpty ? "" : L("Not found (shown black): ", "Nicht gefunden (schwarz): ") + Set(missing).sorted().joined(separator: ", ")
    }

    /// Writes the cut back into the same file. The file as it was first is kept once as .bak.
    func save() {
        doc["cuts"] = cuts.map(\.raw)
        if var audio = doc["audio"] as? [String: Any], var m = audio["music"] as? [String: Any] {
            m["volume"] = musicVolume; audio["music"] = m; doc["audio"] = audio
        } else if var m = doc["music"] as? [String: Any] {
            m["volume"] = musicVolume; doc["music"] = m
        }
        let bak = url.appendingPathExtension("bak")
        if !FileManager.default.fileExists(atPath: bak.path) { try? FileManager.default.copyItem(at: url, to: bak) }
        do {
            let d = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .withoutEscapingSlashes])
            try d.write(to: url, options: .atomic)
            dirty = false
            note = L("Saved. Ask Claude to render it again with OpenMontage.", "Gespeichert. Claude kann es jetzt mit OpenMontage neu rendern.")
        } catch { note = error.localizedDescription }
    }

    func export() {
        guard let (comp, vc, am) = built else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.mpeg4Movie]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + "-edit.mp4"
        guard p.runModal() == .OK, let out = p.url, let s = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { return }
        s.videoComposition = vc
        s.audioMix = am
        exporting = true
        note = L("Exporting …", "Exportiere …")
        Task {
            let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-export.mp4")
            do {
                try await s.export(to: tmp, as: .mp4)
                if FileManager.default.fileExists(atPath: out.path) { _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp) }
                else { try FileManager.default.moveItem(at: tmp, to: out) }
                note = L("Exported: ", "Exportiert: ") + out.lastPathComponent
                NSWorkspace.shared.activateFileViewerSelecting([out])
            } catch { try? FileManager.default.removeItem(at: tmp); note = error.localizedDescription }
            exporting = false
        }
    }
}

struct VideoEditorView: View {
    let path: String
    @StateObject private var p: VideoProject
    @State private var selected: UUID?
    @State private var version = 0
    @Environment(\.openWindow) private var openWindow

    init(path: String) { self.path = path; _p = StateObject(wrappedValue: VideoProject(path: path)) }

    var body: some View {
        if path.isEmpty {
            VStack(spacing: 12) {
                Text(L("Open a cut from OpenMontage (edit_decisions.json).", "Einen Schnitt aus OpenMontage öffnen (edit_decisions.json)."))
                Button(L("Open …", "Öffnen …")) { if let path = VideoProject.pick() { openWindow(id: "video", value: path) } }
            }.frame(minWidth: 480, minHeight: 240)
        } else { editor }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            PlayerView(player: p.player).frame(minHeight: 320)
            timeline.frame(height: 36).padding(.horizontal, 8).padding(.vertical, 6)
            HStack {
                Button(L("Split at playhead", "Am Abspielkopf teilen")) { p.splitAtPlayhead(); version += 1 }
                Text(L("Music", "Musik"))
                Slider(value: $p.musicVolume, in: 0...1) { _ in p.changed(); version += 1 }.frame(width: 140)
                Spacer()
                Text(String(format: "%.1f s", p.total)).monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal, 8)
            List(selection: $selected) {
                ForEach($p.cuts) { $c in row($c).tag(c.uid) }
                    .onMove { p.cuts.move(fromOffsets: $0, toOffset: $1); p.changed(); version += 1 }
                    .onDelete { p.cuts.remove(atOffsets: $0); p.changed(); version += 1 }
            }
            .frame(minHeight: 200)
            if !p.note.isEmpty { Text(p.note).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
        }
        .frame(minWidth: 720, minHeight: 640)
        .navigationTitle(p.url.deletingLastPathComponent().lastPathComponent + " – " + p.url.lastPathComponent + (p.dirty ? " •" : ""))
        .toolbar {
            Button(L("Reload", "Neu laden")) { p.load(); version += 1 }
            Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
            Button(L("Export MP4 …", "MP4 exportieren …")) { p.export() }.disabled(p.exporting)
            Button(L("Save", "Sichern")) { p.save() }.keyboardShortcut("s").disabled(!p.dirty)
        }
        .task(id: version) { await p.rebuild() }
        .onDeleteCommand { if let s = selected, let i = p.cuts.firstIndex(where: { $0.uid == s }) { p.cuts.remove(at: i); p.changed(); version += 1 } }
    }

    /// Each primary cut as a block, as wide as it lasts; a click jumps there.
    private var timeline: some View {
        GeometryReader { g in
            let total = max(p.total, 0.01), st = p.starts()
            HStack(spacing: 1) {
                ForEach(p.cuts.filter(\.primary)) { c in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(c.uid == selected ? Color.accentColor : Color.accentColor.opacity(0.35))
                        .frame(width: max(2, g.size.width * c.length / total - 1))
                        .overlay(Text(c.id).font(.caption2).lineLimit(1).padding(.horizontal, 2))
                        .onTapGesture { selected = c.uid; p.player.seek(to: sec(st[c.uid] ?? 0)) }
                }
            }
        }
    }

    private func row(_ c: Binding<VideoCut>) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(c.wrappedValue.id).bold()
                Text((c.wrappedValue.source as NSString).lastPathComponent).font(.caption).foregroundStyle(p.resolve(c.wrappedValue.source) == nil ? .red : .secondary)
                if let why = c.wrappedValue.raw["reason"] as? String { Text(why).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            field(L("In", "Ein"), c.inS)
            field(L("Out", "Aus"), c.outS)
            field(L("Speed", "Tempo"), c.speed)
            Text(String(format: "%.2f s", c.wrappedValue.length)).monospacedDigit().frame(width: 60, alignment: .trailing)
        }
    }

    private func field(_ label: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: v, format: .number.precision(.fractionLength(0...2)))
                .frame(width: 56).multilineTextAlignment(.trailing)
                .onSubmit { p.changed(); version += 1 }
        }
    }
}

/// AppKit's player view. SwiftUI's VideoPlayer (the _AVKit_SwiftUI overlay) aborts at launch in this build.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.player = player; v.controlsStyle = .floating; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { v.player = player }
}
