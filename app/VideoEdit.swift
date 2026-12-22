// Deploy Center — more of what the video editor (VideoEditor.swift) does with a cut: narration and markers that go
// along when clips change, a shelf for clips set aside, replace, copy and paste, markers, and what a renderer leaves out.

import SwiftUI
import AppKit

private func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

enum CutMath {
    /// Where a moment of the old timeline lies on the new one. It belongs to the clip that was playing then; when
    /// that clip is gone, to the start of the next one that is still there.
    static func moved(_ t: Double, from old: [VideoCut], to new: [VideoCut]) -> Double {
        let old = old.filter(\.primary), new = new.filter(\.primary)
        let known = Set(old.map(\.uid))
        var starts: [UUID: Double] = [:], end = 0.0
        for c in new { starts[c.uid] = end; end += c.length }
        var at = 0.0
        for (i, c) in old.enumerated() {
            if t >= at + c.length, i < old.count - 1 { at += c.length; continue }
            let s = c.inS + (t - at) * c.speed
            if let own = new.first(where: { $0.uid == c.uid }) {
                // The same clip, or the half a split made of it.
                let parts = [own] + new.filter { !known.contains($0.uid) && $0.source == c.source }.reversed()
                if let n = parts.first(where: { $0.inS <= s && s < $0.outS }), let x = starts[n.uid] { return x + (s - n.inS) / n.speed }
                return (starts[own.uid] ?? 0) + min(max(0, s - own.inS) / own.speed, own.length)
            }
            for next in old[(i + 1)...] { if let x = starts[next.uid] { return x } }
            return end
        }
        return t
    }
    /// `t`, or the nearest of `points` when it is no further away than `within`.
    static func snap(_ t: Double, to points: [Double], within: Double) -> Double {
        guard let p = points.min(by: { abs($0 - t) < abs($1 - t) }), abs(p - t) <= within else { return t }
        return p
    }
}

struct VideoMarker: Identifiable, Equatable { let index: Int, at: Double, text: String; var id: Int { index } }

extension VideoProject {
    private var meta: [String: Any] {
        get { doc["metadata"] as? [String: Any] ?? [:] }
        set { doc["metadata"] = newValue.isEmpty ? nil : newValue }
    }

    /// Narration and markers go along with the clips they lie over; the music stays where it is.
    func follow(_ old: [VideoCut]) {
        guard old.map(\.uid) != cuts.map(\.uid) || old.map(\.length) != cuts.map(\.length) || old.map(\.inS) != cuts.map(\.inS) else { return }
        func to(_ t: Double) -> Double { (CutMath.moved(t, from: old, to: cuts) * 100).rounded() / 100 }
        followLook(old, to)
        if var audio = doc["audio"] as? [String: Any], var said = audio["narration"] as? [String: Any], let parts = said["segments"] as? [[String: Any]] {
            said["segments"] = parts.map { part -> [String: Any] in
                var p = part
                let start = num(p["start_seconds"]), by = to(start) - start
                guard abs(by) >= 0.01 else { return p }
                p["start_seconds"] = start + by
                if p["end_seconds"] != nil { p["end_seconds"] = num(p["end_seconds"]) + by }
                return p
            }
            audio["narration"] = said; doc["audio"] = audio
        }
        if let m = meta["markers"] as? [[String: Any]] {
            meta["markers"] = m.map { x -> [String: Any] in var y = x; y["seconds"] = to(num(x["seconds"])); return y }
        }
    }

    // MARK: Markers

    var markers: [VideoMarker] {
        (meta["markers"] as? [[String: Any]] ?? []).enumerated().map { VideoMarker(index: $0.offset, at: num($0.element["seconds"]), text: $0.element["text"] as? String ?? "") }
    }
    func addMarker(at t: Double) {
        edit { meta["markers"] = (meta["markers"] as? [[String: Any]] ?? []) + [["seconds": (t * 100).rounded() / 100, "text": ""]] }
    }
    /// Changes the note of a marker; nil takes the marker away.
    func setMarker(_ i: Int, _ text: String?) {
        guard var m = meta["markers"] as? [[String: Any]], m.indices.contains(i), text != (m[i]["text"] as? String ?? "") else { return }
        if let text { m[i]["text"] = text } else { m.remove(at: i) }
        edit { meta["markers"] = m.isEmpty ? nil : m }
    }

    // MARK: Clips set aside

    /// Not in `cuts`: a renderer would play them there.
    var aside: [[String: Any]] { meta["clips_set_aside"] as? [[String: Any]] ?? [] }
    func setAside(_ uid: UUID) {
        guard let i = cuts.firstIndex(where: { $0.uid == uid }) else { return }
        edit { meta["clips_set_aside"] = aside + [cuts[i].raw]; cuts.remove(at: i) }
    }
    func bringBack(_ i: Int, after uid: UUID?) {
        guard aside.indices.contains(i) else { return }
        edit {
            var rest = aside
            let raw = rest.remove(at: i)
            meta["clips_set_aside"] = rest.isEmpty ? nil : rest
            insert([fresh(raw)], after: uid)
        }
    }

    // MARK: Replace, copy, paste

    /// A clip from its fields, with an id that is free here.
    private func fresh(_ fields: [String: Any]) -> VideoCut {
        var raw = fields
        raw["id"] = Self.freeID(raw["id"] as? String ?? "clip", Set(cuts.map(\.id)))
        return VideoCut(raw: raw)
    }
    func insert(_ new: [VideoCut], after uid: UUID?) {
        cuts.insert(contentsOf: new, at: cuts.firstIndex { $0.uid == uid }.map { $0 + 1 } ?? cuts.count)
    }
    /// Another file in the same place, as long as before where the file has that much.
    func replace(_ uid: UUID, with file: URL) async {
        guard let new = await Self.newCuts([file]).first, let i = cuts.firstIndex(where: { $0.uid == uid }) else {
            note = L("\(file.lastPathComponent) cannot be read.", "\(file.lastPathComponent) ist nicht lesbar."); return
        }
        let long = cuts[i].outS - cuts[i].inS
        edit {
            cuts[i].raw["source"] = file.path; cuts[i].inS = 0; cuts[i].extra["follow"] = nil   // the face of the old file
            cuts[i].outS = Self.isStill(file) ? long : min(long, new.outS)
        }
    }
    static let clip = NSPasteboard.PasteboardType("app.deploycenter.video-clip")
    /// With its full path, so it can be pasted into another cut.
    func copy(_ uid: UUID, to board: NSPasteboard = .general) { copy([uid], to: board) }
    /// One clip goes as its fields, several as a list of them, in the order they play.
    func copy(_ ids: Set<UUID>, to board: NSPasteboard = .general) {
        let all = cuts.filter { ids.contains($0.uid) }.map { c -> [String: Any] in
            var raw = c.raw
            if let u = resolve(c.source) { raw["source"] = u.path; raw["covers"] = covers(of: u).isEmpty ? nil : covers(of: u).map(\.written) }
            return raw
        }
        guard !all.isEmpty, let d = try? JSONSerialization.data(withJSONObject: all.count == 1 ? all[0] as Any : all) else { return }
        board.clearContents(); board.setData(d, forType: Self.clip)
    }
    func paste(after uid: UUID?, from board: NSPasteboard = .general) -> Bool {
        guard let d = board.data(forType: Self.clip), let o = try? JSONSerialization.jsonObject(with: d),
              let all = o as? [[String: Any]] ?? (o as? [String: Any]).map({ [$0] }) else { return false }
        edit {
            var at = uid
            for var raw in all {
                // What was covered in the cut it comes from is covered here too.
                if let hidden = (raw.removeValue(forKey: "covers") as? [[String: Any]])?.compactMap(CoverArea.init) {
                    let source = raw["source"] as? String ?? "", there = covers(source)
                    storeCovers(source, there + hidden.filter { !there.contains($0) })
                }
                let c = fresh(raw); insert([c], after: at); if at != nil { at = c.uid }
            }
        }
        return true
    }

    // MARK: What to know before rendering

    /// Mistakes in the file, and what the renderer it names leaves out. The editor's own export plays it all.
    var remarks: [String] {
        var out: [String] = coverRemarks
        let twice = Dictionary(grouping: cuts, by: \.id).filter { !$0.key.isEmpty && $0.value.count > 1 }.keys.sorted()
        if !twice.isEmpty { out.append(L("Two clips with the same id: ", "Zwei Clips mit derselben ID: ") + twice.joined(separator: ", ")) }
        let none = cuts.filter { $0.outS <= $0.inS }.map(\.id)
        if !none.isEmpty { out.append(L("Out is not after In, so nothing plays: ", "„Aus“ liegt nicht nach „Ein“, es läuft nichts: ") + none.joined(separator: ", ")) }
        if doc["render_runtime"] as? String == "ffmpeg", !soundRows().isEmpty {
            out.append(L("OpenMontage's ffmpeg renderer leaves narration and music out; Export here has them.", "Der ffmpeg-Renderer von OpenMontage lässt Sprecher und Musik weg; der Export hier hat sie."))
        }
        return out
    }
}

/// What a right click on a clip offers, on the timeline and in the list.
struct ClipActions: View {
    let p: VideoProject
    let clip: VideoCut
    var body: some View {
        let ids = p.chosen(clip.uid)
        if ids.count > 1 { ManyClipActions(p: p, ids: ids) } else { one }
    }
    @ViewBuilder private var one: some View {
        Button(L("Duplicate", "Duplizieren")) { p.duplicate(clip.uid) }
        Button(L("Copy", "Kopieren")) { p.copy(clip.uid) }
        Button(L("Replace …", "Austauschen …")) { if let f = VideoProject.pickClips().first { Task { await p.replace(clip.uid, with: f) } } }
        if let u = p.resolve(clip.source), !VideoProject.isStill(u) {
            Button(L("Source preview …", "Quelle ansehen …")) { p.peek = SourcePeek(source: clip.source, file: u, from: clip.inS, to: clip.outS, after: clip.uid) }
        }
        if clip.primary { Button(L("Sound …", "Ton …")) { p.soundClip = clip.uid } }
        Button(L("Set aside", "Beiseitelegen")) { p.setAside(clip.uid) }
        Button(L("Picture …", "Bild …")) { p.looking = clip.uid }
        if clip.primary { Button(L("Show over the video", "Über das Video legen")) { p.showAsOverlay(clip.uid) }.disabled(p.cuts.filter(\.primary).count < 2) }
        else { Button(L("Back to the main track", "Zurück auf die Hauptspur")) { p.backToMain(clip.uid) } }
        Divider()
        Button(L("Delete", "Löschen"), role: .destructive) { p.remove(clip.uid) }
    }
}

/// Markers and clips set aside, beside the tools.
struct ShelfMenus: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    var body: some View {
        Menu {
            Button(L("Marker here (M)", "Marker setzen (M)")) { p.addMarker(at: p.clock.now) }
            if !p.markers.isEmpty { Divider() }
            ForEach(p.markers.sorted { $0.at < $1.at }) { m in
                Button(TimelineMath.label(m.at, digits: 1) + (m.text.isEmpty ? "" : "  " + m.text)) { p.clock.scrub(to: m.at) }
            }
        } label: { Image(systemName: "bookmark") }
        .fixedSize().accessibilityLabel(L("Markers", "Marker")).help(L("Markers: set one at the playhead, jump to one", "Marker: am Abspielkopf setzen, zu einem springen"))
        if !p.aside.isEmpty {
            Menu {
                ForEach(p.aside.indices, id: \.self) { i in Button(p.aside[i]["id"] as? String ?? "?") { p.bringBack(i, after: selected) } }
            } label: { Label("\(p.aside.count)", systemImage: "tray.full") }
            .fixedSize().help(L("Clips set aside: a click brings one back behind the selected clip", "Beiseitegelegte Clips: ein Klick holt einen hinter den gewählten Clip zurück"))
        }
    }
}

/// A marker on the ruler; a click jumps there and opens its note.
struct MarkerFlag: View {
    let p: VideoProject
    let marker: VideoMarker
    @State private var open = false
    @State private var text = ""
    @State private var removed = false
    var body: some View {
        Button { removed = false; text = marker.text; p.player.pause(); p.clock.scrub(to: marker.at); open = true } label: {
            Image(systemName: "bookmark.fill").font(.system(size: 10)).foregroundStyle(.yellow).frame(width: 12, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(marker.text.isEmpty ? L("Marker", "Marker") : marker.text)
        .accessibilityLabel(L("Marker", "Marker") + " " + TimelineMath.label(marker.at, digits: 1) + " " + marker.text)
        // A click beside the popover keeps what was typed.
        .onChange(of: open) { if !open, !removed { p.setMarker(marker.index, text) } }
        .popover(isPresented: $open) {
            HStack {
                TextField(L("Note", "Notiz"), text: $text).frame(width: 220).onSubmit { p.setMarker(marker.index, text); open = false }
                Button(L("Remove", "Entfernen"), role: .destructive) { removed = true; open = false; p.setMarker(marker.index, nil) }
            }.padding(10)
        }
    }
}
