// Deploy Center — the video editor's cut as FCPXML 1.9, for Final Cut Pro and DaVinci Resolve: what the preview plays
// (primary clips with in, out and speed, missing files as gaps), narration and music connected under them, the frame.

import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct FCPClip { let url: URL?, name: String, inS: Double, outS: Double, speed: Double, still: Bool, seconds: Double, sound: Bool
    /// 0 is muted; the clip's own level, as the preview plays it.
    var volume = 1.0 }
/// Narration or music: where it begins on the timeline and how long it plays.
struct FCPSound { let url: URL, at: Double, length: Double, seconds: Double, volume: Double, music: Bool }

enum FCPXML {
    /// Times are whole frames at the cut's rate (`metadata.fps`, 30 without one), written as fractions.
    static func frames(_ s: Double, fps: Int = 30) -> Int { Int((s * Double(fps)).rounded()) }
    static func time(_ frames: Int, fps: Int = 30) -> String { frames == 0 ? "0s" : "\(frames * 100)/\(fps * 100)s" }

    /// `<adjust-volume>` for a level below 1, or nothing; -96 dB is as quiet as the format goes.
    static func gain(_ volume: Double) -> String {
        volume >= 1 ? "" : "<adjust-volume amount=\"\(String(format: "%.1f", max(-96, 20 * log10(max(volume, 0.00001)))))dB\"/>"
    }

    /// What the file cannot carry, in words, for the note after the export; empty when it all comes along.
    static func left(overlays: Int, transitions: Int, fades: Int, subtitles: Int) -> [String] {
        var r: [String] = []
        if overlays > 0 { r.append(L("overlays", "Overlays")) }
        if transitions > 0 { r.append(L("transitions", "Übergänge")) }
        if fades > 0 { r.append(L("fades", "Blenden")) }
        if subtitles > 0 { r.append(L("subtitles", "Untertitel")) }
        return r
    }

    private static func escape(_ s: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;")].reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func document(name: String, size: CGSize, clips: [FCPClip], sounds: [FCPSound], fps: Int = 30) -> String {
        func frames(_ s: Double) -> Int { Self.frames(s, fps: fps) }
        func time(_ n: Int) -> String { Self.time(n, fps: fps) }
        let w = Int(size.width), h = Int(size.height)
        var assets: [URL: String] = [:], resources = ""
        func asset(_ u: URL, frames n: Int, _ attributes: String) -> String {
            if let id = assets[u] { return id }
            let id = "a\(assets.count + 1)"
            assets[u] = id
            resources += """
                <asset id="\(id)" name="\(escape(u.lastPathComponent))" start="0s" duration="\(time(n))" \(attributes)>
                  <media-rep kind="original-media" src="\(escape(u.absoluteString))"/>
                </asset>

            """
            return id
        }
        /// One element of the spine; `head` and `tail` leave room for what is connected to it.
        struct Item { let tag: String, head: String, offset: Int, start: Int, length: Int, own: String; var under = "" }
        var items: [Item] = [], at = 0.0
        for c in clips {
            let offset = frames(at)
            at += max(0, c.outS - c.inS) / c.speed
            let length = frames(at) - offset
            guard length > 0 else { continue }
            let label = "name=\"\(escape(c.name))\""
            guard let u = c.url else { items.append(Item(tag: "gap", head: label, offset: offset, start: 0, length: length, own: "")); continue }
            let fill = "<adjust-conform type=\"fill\"/>"
            if c.still {
                let ref = asset(u, frames: 0, "hasVideo=\"1\" format=\"r2\"")
                items.append(Item(tag: "video", head: "ref=\"\(ref)\" \(label)", offset: offset, start: 0, length: length, own: fill))
                continue
            }
            let start = frames(c.inS / c.speed)
            let whole = max(frames(max(c.seconds, c.outS)), frames(c.inS) + (c.speed == 1 ? length : 0))
            let ref = asset(u, frames: whole, "hasVideo=\"1\"" + (c.sound ? " hasAudio=\"1\"" : ""))
            var own = fill
            // With a time map, start and duration count in the changed time.
            if c.speed != 1 {
                own = "<timeMap><timept time=\"0s\" value=\"0s\" interp=\"linear\"/><timept time=\"\(time(frames(max(c.seconds, c.outS) / c.speed)))\" value=\"\(time(whole))\" interp=\"linear\"/></timeMap>" + fill
            }
            items.append(Item(tag: "asset-clip", head: "ref=\"\(ref)\" \(label)", offset: offset, start: start, length: length, own: own + (c.sound ? Self.gain(c.volume) : "")))
        }
        for s in sounds {
            let from = frames(s.at), length = frames(s.length)
            guard length > 0, let i = items.lastIndex(where: { $0.offset <= from }) else { continue }
            let ref = asset(s.url, frames: max(frames(s.seconds), length), "hasAudio=\"1\"")
            let gain = Self.gain(s.volume)
            items[i].under += "<asset-clip ref=\"\(ref)\" lane=\"\(s.music ? -2 : -1)\" offset=\"\(time(items[i].start + from - items[i].offset))\" name=\"\(escape(s.url.lastPathComponent))\" start=\"0s\" duration=\"\(time(length))\" audioRole=\"\(s.music ? "music" : "dialogue")\">\(gain)</asset-clip>"
        }
        let spine = items.map { "            <\($0.tag) \($0.head) offset=\"\(time($0.offset))\" start=\"\(time($0.start))\" duration=\"\(time($0.length))\">\($0.own)\($0.under)</\($0.tag)>" }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE fcpxml>
        <fcpxml version="1.9">
          <resources>
            <format id="r1" frameDuration="100/\(fps * 100)s" width="\(w)" height="\(h)"/>
            <format id="r2" name="FFVideoFormatRateUndefined" width="\(w)" height="\(h)"/>
        \(resources)  </resources>
          <library>
            <event name="\(escape(name))">
              <project name="\(escape(name))">
                <sequence format="r1" duration="\(time(frames(at)))" tcStart="0s">
                  <spine>
        \(spine.joined(separator: "\n"))
                  </spine>
                </sequence>
              </project>
            </event>
          </library>
        </fcpxml>

        """
    }
}

extension VideoProject {
    /// The cut as the FCPXML text, with what the files say about their length and sound.
    func fcpxml() async -> String { await fcpxmlWithLeft().text }

    /// The text and, in words, what the file cannot carry (overlays, transitions, fades, subtitles).
    func fcpxmlWithLeft() async -> (text: String, left: [String]) {
        func probe(_ u: URL) async -> (seconds: Double, sound: Bool) {
            let a = AVURLAsset(url: u)
            let d = (try? await a.load(.duration).seconds) ?? 0
            return (d.isFinite ? d : 0, ((try? await a.loadTracks(withMediaType: .audio)) ?? []).isEmpty == false)
        }
        var clips: [FCPClip] = []
        for c in cuts where c.primary && c.outS > c.inS {
            let u = resolve(c.source), still = u.map(Self.isStill) ?? false
            var has = (seconds: 0.0, sound: false)
            if let u, !still { has = await probe(u) }
            clips.append(FCPClip(url: u, name: c.id, inS: still ? 0 : c.inS, outS: still ? c.length : c.outS, speed: still ? 1 : c.speed, still: still, seconds: has.seconds, sound: has.sound, volume: c.volume))
        }
        func n(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        var sounds: [FCPSound] = []
        for s in ((doc["audio"] as? [String: Any])?["narration"] as? [String: Any])?["segments"] as? [[String: Any]] ?? [] {
            guard let id = s["asset_id"] as? String, let u = resolve(id) else { continue }
            let all = await probe(u).seconds, at = n(s["start_seconds"])
            let length = s["end_seconds"] != nil ? min(all, n(s["end_seconds"]) - at) : all
            sounds.append(FCPSound(url: u, at: at, length: min(length, total - at), seconds: all, volume: narrationVolume, music: false))
        }
        if let id = music?["asset_id"] as? String, let u = resolve(id) {
            let all = await probe(u).seconds
            sounds.append(FCPSound(url: u, at: 0, length: min(all, total), seconds: all, volume: musicVolume, music: true))
        }
        let rate = fps.map { Int($0.rounded()) }.flatMap { $0 >= 1 ? $0 : nil } ?? 30
        let text = FCPXML.document(name: url.deletingLastPathComponent().lastPathComponent,
                                   size: Self.frame(doc) ?? built?.1?.renderSize ?? CGSize(width: 1920, height: 1080), clips: clips, sounds: sounds, fps: rate)
        let played = cuts.filter { $0.primary && $0.outS > $0.inS }
        let left = FCPXML.left(overlays: cuts.filter { !$0.primary }.count,
                               transitions: played.filter { $0.raw["transition_in"] != nil || $0.raw["transition_out"] != nil }.count + ((doc["transitions"] as? [[String: Any]])?.count ?? 0),
                               fades: played.filter { $0.fadeIn > 0 || $0.fadeOut > 0 }.count,
                               subtitles: SpeechText.single(shownSubtitles).count)
        return (text, left)
    }

    func exportFCPXML() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "fcpxml") ?? .xml]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".fcpxml"
        guard p.runModal() == .OK, let to = p.url else { return }
        Task {
            do {
                let made = await fcpxmlWithLeft()
                try made.text.write(to: to, atomically: true, encoding: .utf8)
                note = L("Exported for Final Cut Pro and DaVinci Resolve.", "Für Final Cut Pro und DaVinci Resolve exportiert.")
                    + (made.left.isEmpty ? "" : L(" Not in the file: ", " Nicht in der Datei: ") + made.left.joined(separator: ", ") + ".")
            } catch { note = error.localizedDescription }
        }
    }
}
