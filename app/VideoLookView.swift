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
        if let c = p.cuts.first(where: { $0.uid == uid }) {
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
                LookSlider(label: L("Left – right", "Links – rechts"), value: place.x, range: -1...1) { v in p.look(uid) { $0.placement.x = v } }
                LookSlider(label: L("Up – down", "Oben – unten"), value: place.y, range: -1...1) { v in p.look(uid) { $0.placement.y = v } }
                Button(L("Reset picture", "Bild zurücksetzen")) { p.look(uid) { $0.ramp = (1, 1); $0.placement = Placement() } }
            }
            .padding(12).frame(width: 340)
        }
    }
}

/// Counts when it is let go, so dragging is one step for ⌘Z.
struct LookSlider: View {
    let label: String
    let value: Double, range: ClosedRange<Double>
    let done: (Double) -> Void
    @State private var sliding: Double?
    var body: some View {
        HStack {
            Slider(value: Binding(get: { sliding ?? value }, set: { sliding = $0 }), in: range) { Text(label) } onEditingChanged: { on in
                if !on, let v = sliding { done(v); sliding = nil }
            }
            Text((sliding ?? value).formatted(.number.precision(.fractionLength(2)))).monospacedDigit().frame(width: 40, alignment: .trailing)
        }
    }
}

/// Over the preview: the selected clip, while it is the one at the playhead, can be dragged.
struct LookPreview: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    @State private var by = CGSize.zero

    var body: some View {
        GeometryReader { g in
            let video = LookMath.inside(p.built?.1?.renderSize ?? .zero, g.size)
            ZStack(alignment: .topLeading) {
                if let uid = selected, uid == p.playing, video.width > 0 {
                    // The player's own controls lie at the bottom and stay free.
                    Color.clear.frame(width: video.width, height: max(0, video.height - 70)).contentShape(Rectangle())
                        .offset(x: video.minX, y: video.minY)
                        .gesture(DragGesture(minimumDistance: 3)
                            .onChanged { v in p.player.pause(); by = v.translation }
                            .onEnded { v in
                                by = .zero
                                p.look(uid) { $0.placement.x += v.translation.width / video.width; $0.placement.y += v.translation.height / video.height }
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
