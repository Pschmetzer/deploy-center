// Deploy Center — another background behind the people in a clip or picture of the video editor (VideoEditor.swift):
// Vision finds the people in each frame, a colour or a picture takes the rest. Drawn by the compositor in
// VideoLookColor.swift, noted in `metadata.look` like the colours.

import SwiftUI
import CoreImage
import Vision

/// What comes behind the people: a colour as "#rrggbb", or a picture file.
enum Backdrop: Equatable {
    case colour(String), picture(String)

    init?(_ d: [String: Any]?) {
        if let c = d?["color"] as? String, Self.rgb(c) != nil { self = .colour(c) }
        else if let p = d?["picture"] as? String { self = .picture(p) }
        else { return nil }
    }
    var written: [String: Any] {
        switch self {
        case .colour(let c): ["color": c]
        case .picture(let p): ["picture": p]
        }
    }
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, h.allSatisfy(\.isHexDigit), let v = UInt32(h, radix: 16) else { return nil }
        return (Double(v >> 16) / 255, Double(v >> 8 & 0xff) / 255, Double(v & 0xff) / 255)
    }
}

extension VideoCut {
    var backdrop: Backdrop? {
        get { Backdrop(extra["background"] as? [String: Any]) }
        set { extra["background"] = newValue?.written }
    }
}

/// A backdrop ready to be drawn behind the people of one layer.
struct LookBackdrop: @unchecked Sendable {
    let behind: CIImage
    /// How the file's frames are turned to stand upright: Vision finds upright people far better.
    let turn: CGImagePropertyOrientation

    static func upright(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        if t.a == 0, t.b > 0, t.c < 0 { return .right }
        if t.a == 0, t.b < 0, t.c > 0 { return .left }
        return t.a < 0 && t.d < 0 ? .down : .up
    }

    /// `source` with its people over the backdrop; the colours of the clip are theirs, not the backdrop's.
    /// The frame stays as it was when Vision cannot look at it.
    func apply(_ source: CIImage, colour: LookColour?) -> CIImage {
        let up = source.oriented(turn), frame = up.extent
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        guard (try? VNImageRequestHandler(ciImage: up).perform([request])) != nil, let found = request.results?.first?.pixelBuffer else {
            return colour?.apply(source) ?? source
        }
        let mask = CIImage(cvPixelBuffer: found)
        var back = behind
        if !back.extent.isInfinite {   // a picture fills the frame, its middle kept
            let k = max(frame.width / back.extent.width, frame.height / back.extent.height)
            back = back.transformed(by: CGAffineTransform(translationX: -back.extent.midX, y: -back.extent.midY)
                .concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY)))
        }
        let out = (colour?.apply(up) ?? up).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: back.cropped(to: frame),
            kCIInputMaskImageKey: mask.transformed(by: CGAffineTransform(scaleX: frame.width / mask.extent.width, y: frame.height / mask.extent.height)),
        ]).cropped(to: frame)
        return out.oriented(turn == .right ? .left : turn == .left ? .right : turn)
    }
}

extension VideoProject {
    /// Nil when the clip keeps its background, or the picture for it cannot be read.
    func lookBackdrop(_ c: VideoCut?, turn: CGAffineTransform) -> LookBackdrop? {
        let behind: CIImage?
        switch c?.backdrop {
        case .colour(let hex): behind = Backdrop.rgb(hex).map { CIImage(color: CIColor(red: $0.0, green: $0.1, blue: $0.2)) }
        case .picture(let path): behind = resolve(path).flatMap { CIImage(contentsOf: $0, options: [.applyOrientationProperty: true]) }
        case nil: behind = nil
        }
        return behind.map { LookBackdrop(behind: $0, turn: LookBackdrop.upright(turn)) }
    }
}

/// In the picture inspector.
struct BackdropPicker: View {
    let p: VideoProject
    let uid: UUID
    private static let colours = ["#000000", "#ffffff", "#00b140", "#1f4ed8", "#808080"]

    var body: some View {
        if let c = p.cuts.first(where: { $0.uid == uid }) {
            let now = c.backdrop
            Picker(L("Behind people", "Hinter Personen"), selection: Binding(get: { kind(now) }, set: { choose($0) })) {
                Text(L("As filmed", "Wie gefilmt")).tag(0)
                Text(L("Colour", "Farbe")).tag(1)
                Text(L("Picture", "Bild")).tag(2)
            }.pickerStyle(.segmented)
                .help(L("Keeps the people and replaces the rest. This editor draws it; OpenMontage's renderer does not.", "Behält die Personen und ersetzt den Rest. Dieser Editor zeichnet das; der Renderer von OpenMontage nicht."))
            if case .colour(let hex) = now {
                HStack {
                    ForEach(Self.colours, id: \.self) { h in
                        Button { set(.colour(h)) } label: {
                            Circle().fill(swatch(h)).frame(width: 18, height: 18).overlay(Circle().strokeBorder(h == hex ? Color.accentColor : .secondary, lineWidth: h == hex ? 3 : 1))
                        }.buttonStyle(.plain).accessibilityLabel(h)
                    }
                    HexField(value: hex) { set(.colour($0)) }.id(hex)
                }
            }
            if case .picture(let path) = now {
                Button((path as NSString).lastPathComponent + " …") { choose(2) }
            }
        }
    }

    private func kind(_ b: Backdrop?) -> Int {
        switch b {
        case nil: 0
        case .colour: 1
        case .picture: 2
        }
    }
    private func swatch(_ hex: String) -> Color { Backdrop.rgb(hex).map { Color(red: $0.0, green: $0.1, blue: $0.2) } ?? .clear }
    private func set(_ b: Backdrop?) { p.look(uid) { $0.backdrop = b } }
    private func choose(_ kind: Int) {
        if kind == 0 { set(nil) }
        else if kind == 1 { set(.colour(Self.colours[2])) }
        else if let u = VideoProject.pickMedia([.image], message: L("Choose the picture for the background", "Bild für den Hintergrund wählen")).first { set(.picture(u.path)) }
    }
}

/// "#rrggbb", taken on ⏎.
private struct HexField: View {
    let done: (String) -> Void
    @State private var text: String
    init(value: String, done: @escaping (String) -> Void) { self.done = done; _text = State(initialValue: value) }
    var body: some View {
        TextField(L("Hex colour", "Hex-Farbe"), text: $text).labelsHidden().frame(width: 80)
            .onSubmit { if Backdrop.rgb(text) != nil { done(text.hasPrefix("#") ? text : "#" + text) } }
    }
}
