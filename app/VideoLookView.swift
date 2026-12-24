// Deploy Center — the video editor's (VideoEditor.swift) views for the look of a clip (VideoLook.swift): the
// inspector in a popover on its row, and on the preview dragging the picture around.

import SwiftUI

/// The row's button and its inspector; the context menu opens the same one.
struct LookButton: View {
    @ObservedObject var p: VideoProject
    let cut: VideoCut
    var body: some View {
        Button { p.looking = cut.uid } label: { Image(systemName: "slider.horizontal.3") }
            .buttonStyle(.borderless).help(L("Picture of this clip", "Bild dieses Clips")).accessibilityLabel(L("Picture of this clip", "Bild dieses Clips"))
            .popover(isPresented: Binding(get: { p.looking == cut.uid }, set: { if !$0, p.looking == cut.uid { p.looking = nil } })) {
                LookInspector(p: p, uid: cut.uid)
            }
    }
}

private struct LookInspector: View {
    @ObservedObject var p: VideoProject
    let uid: UUID
    var body: some View {
        if let o = p.overlays.first(where: { $0.cut?.uid == uid }), o.position != nil {
            OverlayInspector(p: p, overlay: o)
        } else if let c = p.cuts.first(where: { $0.uid == uid }) {
            let place = c.placement
            Form {
                Picker(L("Frame", "Rahmen"), selection: Binding(get: { place.fit }, set: { v in p.look(uid) { $0.placement.fit = v } })) {
                    Text(L("Fill", "Füllen")).tag(false)
                    Text(L("Fit", "Einpassen")).tag(true)
                }.pickerStyle(.segmented)
                let ramp = c.ramp, moving = abs(ramp.to - ramp.from) >= 0.001
                LookSlider(label: moving ? L("Zoom at the start", "Zoom am Anfang") : L("Zoom", "Zoom"), value: ramp.from, range: 0.25...4) { v in p.look(uid) { $0.ramp = (v, moving ? $0.ramp.to : v) } }
                Toggle(L("Slow zoom", "Langsamer Zoom"), isOn: Binding(get: { moving }, set: { on in p.look(uid) { $0.ramp = (ramp.from, on ? ramp.from * 1.2 : ramp.from) } }))
                if moving { LookSlider(label: L("Zoom at the end", "Zoom am Ende"), value: ramp.to, range: 0.25...4) { v in p.look(uid) { $0.ramp = ($0.ramp.from, v) } } }
                Group {
                    LookSlider(label: L("Left – right", "Links – rechts"), value: place.x, range: -1...1) { v in p.look(uid) { $0.placement.x = v } }
                    LookSlider(label: L("Up – down", "Oben – unten"), value: place.y, range: -1...1) { v in p.look(uid) { $0.placement.y = v } }
                }.disabled(c.follows)
                if c.primary, p.files[c.source].map({ !VideoProject.isStill($0) }) == true { FaceFollow(p: p, cut: c) }
                if let b = p.boundary(uid, out: false) {
                    TransitionPicker(p: p, uid: uid, out: false, label: L("Transition before", "Übergang davor"), boundary: b)
                    if p.boundary(uid, out: true) == p.transitions.count - 1 {
                        TransitionPicker(p: p, uid: uid, out: true, label: L("Transition at the end", "Übergang am Ende"), boundary: b + 1)
                    }
                }
                ColoursLikeMenu(p: p, uid: uid)
                ColourSliders(p: p, uid: uid)
                BackdropPicker(p: p, uid: uid)
                if c.primary, p.files[c.source].map({ !VideoProject.isStill($0) }) == true { SceneSplitter(p: p, uid: uid) }
                Button(L("Reset picture", "Bild zurücksetzen")) { p.look(uid) { $0.ramp = (1, 1); $0.placement = Placement(); $0.colour = LookColour(); $0.follows = false; $0.backdrop = nil } }
            }
            .padding(12).frame(width: 340)
        }
    }
}

private struct FaceFollow: View {
    let p: VideoProject
    let cut: VideoCut
    @State private var looking = false
    var body: some View {
        HStack {
            Toggle(L("Follow the face", "Dem Gesicht folgen"), isOn: Binding(get: { cut.follows }, set: { on in
                if on, cut.faceKeys.isEmpty { find() } else { p.look(cut.uid) { $0.follows = on } }
            })).disabled(looking)
            if looking { ProgressView().controlSize(.small) }
            else if cut.follows { Button(L("Look again", "Neu suchen")) { find() }.buttonStyle(.link) }
        }
    }
    private func find() { looking = true; Task { await p.followFace(cut.uid); looking = false } }
}

private struct ColourSliders: View {
    let p: VideoProject
    let uid: UUID
    var body: some View {
        if let now = p.cuts.first(where: { $0.uid == uid })?.colour {
            slider(L("Brightness", "Helligkeit"), now.brightness, -0.5...0.5, \.brightness)
            slider(L("Contrast", "Kontrast"), now.contrast, 0.5...1.5, \.contrast)
            slider(L("Saturation", "Sättigung"), now.saturation, 0...2, \.saturation)
            slider(L("Warmth", "Wärme"), now.warmth, -1...1, \.warmth)
        }
    }
    private func slider(_ label: String, _ value: Double, _ range: ClosedRange<Double>, _ key: WritableKeyPath<LookColour, Double>) -> some View {
        LookSlider(label: label, value: value, range: range) { v in p.look(uid) { $0.colour[keyPath: key] = v } }
    }
}

/// Time and place of an overlay; the values are parts of the frame, written back as pixels.
private struct OverlayInspector: View {
    let p: VideoProject
    let overlay: LookOverlay
    var body: some View {
        let f = p.overlayFrame, box = p.overlayBox(overlay)
        func set(_ x: Double? = nil, _ y: Double? = nil, _ w: Double? = nil) {
            var to = overlay.position ?? [:]
            if let x { to["x"] = Int((x * f.width).rounded()) }
            if let y { to["y"] = Int((y * f.height).rounded()) }
            if let w { to = ["x": Int(box.minX.rounded()), "y": Int(box.minY.rounded()), "width": Int((w * f.width).rounded())] }
            p.setOverlay(overlay, position: to)
        }
        return Form {
            LookSlider(label: L("From the left", "Von links"), value: box.minX / f.width, range: 0...1) { set($0) }
            LookSlider(label: L("From the top", "Von oben"), value: box.minY / f.height, range: 0...1) { set(nil, $0) }
            LookSlider(label: L("Width", "Breite"), value: box.width / f.width, range: 0.05...1) { set(nil, nil, $0) }
            LookSlider(label: L("Start (s)", "Beginn (s)"), value: overlay.start, range: 0...max(1, p.total)) { p.setOverlay(overlay, start: $0) }
            LookSlider(label: L("Seconds", "Sekunden"), value: overlay.length, range: 0.1...max(1, p.total)) { p.setOverlay(overlay, length: $0) }
            if let uid = overlay.cut?.uid { ColourSliders(p: p, uid: uid); BackdropPicker(p: p, uid: uid) }
        }
        .padding(12).frame(width: 340)
    }
}

private struct TransitionPicker: View {
    let p: VideoProject
    let uid: UUID, out: Bool, label: String, boundary: Int
    var body: some View {
        let all = p.transitions, now = all.indices.contains(boundary) ? all[boundary] : nil
        Picker(label, selection: Binding(get: { now?.kind.rawValue ?? "" }, set: { p.setTransition(uid, out: out, TransitionKind(rawValue: $0), seconds: now?.seconds ?? 0.5) })) {
            Text(L("Hard cut", "Harter Schnitt")).tag("")
            ForEach(TransitionKind.allCases) { Text($0.title).tag($0.rawValue) }
        }
        if let now { LookSlider(label: L("Seconds", "Sekunden"), value: now.seconds, range: 0.1...2) { p.setTransition(uid, out: out, now.kind, seconds: $0) } }
    }
}

/// Counts when it is let go, so dragging is one step for ⌘Z.
struct LookSlider: View {
    let label: String
    let value: Double, range: ClosedRange<Double>
    let done: (Double) -> Void
    @State private var slide = Sliding()
    var body: some View {
        HStack {
            Slider(value: Binding(get: { slide.value ?? value }, set: { if let v = slide.set($0) { done(v) } }), in: range) { Text(label) } onEditingChanged: { on in
                if let v = slide.hold(on) { done(v) }
            }
            Text((slide.value ?? value).formatted(.number.precision(.fractionLength(2)))).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}

/// Which app's margins the preview shows; the export never has them.
struct SafeAreaMenu: View {
    @AppStorage(SafeArea.key) private var safe = ""
    var body: some View {
        Picker(selection: $safe) {
            Text(L("Safe areas off", "Sichere Bereiche aus")).tag("")
            ForEach(SafeArea.allCases) { Text($0.name).tag($0.rawValue) }
        } label: { Image(systemName: "iphone") }
        .fixedSize().accessibilityLabel(L("Safe areas", "Sichere Bereiche"))
        .help(L("Shows what Reels, TikTok or Shorts cover, on the preview only", "Zeigt, was Reels, TikTok oder Shorts verdecken, nur in der Vorschau"))
    }
}

/// Over the preview: the safe areas, and the selected clip, while it is the one at the playhead, can be dragged.
struct LookPreview: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    @State private var by = CGSize.zero
    @AppStorage(SafeArea.key) private var safe = ""

    var body: some View {
        GeometryReader { g in
            let video = LookMath.inside(p.built?.1?.renderSize ?? .zero, g.size)
            ZStack(alignment: .topLeading) {
                if let area = SafeArea(rawValue: safe), video.width > 0 {
                    let free = area.free(in: video)
                    Path { $0.addRect(video); $0.addRect(free) }.fill(.black.opacity(0.35), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                    Rectangle().strokeBorder(.yellow.opacity(0.8)).frame(width: free.width, height: free.height).offset(x: free.minX, y: free.minY).allowsHitTesting(false)
                }
                let over = p.overlays.first { $0.cut?.uid == selected && $0.position != nil && selected != nil }
                if let uid = selected, uid == p.playing || over != nil, video.width > 0 {
                    // The player's own controls lie at the bottom and stay free.
                    Color.clear.frame(width: video.width, height: max(0, video.height - 70)).contentShape(Rectangle())
                        .offset(x: video.minX, y: video.minY)
                        .gesture(DragGesture(minimumDistance: 3)
                            .onChanged { v in p.player.pause(); by = v.translation }
                            .onEnded { v in
                                by = .zero
                                let dx = v.translation.width / video.width, dy = v.translation.height / video.height
                                // Dragging a picture that follows the face takes it over from where it is at the playhead.
                                guard let o = over else {
                                    let start = p.starts()[uid] ?? 0
                                    p.look(uid) {
                                        let at = $0.placement(at: (p.clock.now - start) / max(0.001, $0.length), box: p.clipBoxes[uid], frame: p.overlayFrame)
                                        $0.follows = false; $0.placement.x = at.x + dx; $0.placement.y = at.y + dy
                                    }
                                    return
                                }
                                let f = p.overlayFrame, box = p.overlayBox(o)
                                var to = o.position ?? [:]
                                // Both in pixels now, whatever the file had.
                                to["x"] = Int((box.minX + dx * f.width).rounded()); to["y"] = Int((box.minY + dy * f.height).rounded())
                                to["width"] = Int(box.width.rounded()); to["height"] = o.position?["height"] == nil ? nil : Int(box.height.rounded())
                                p.setOverlay(o, position: to)
                            })
                        .pointerStyle(.grabIdle)
                    if by != .zero {
                        Rectangle().strokeBorder(.yellow, style: StrokeStyle(lineWidth: 2, dash: [6]))
                            .frame(width: video.width, height: video.height).offset(x: video.minX + by.width, y: video.minY + by.height).allowsHitTesting(false)
                    }
                }
            }
        }
    }
}
