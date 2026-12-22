// Deploy Center — colour per clip in the video editor (VideoEditor.swift), and the compositor that draws a cut
// which needs it: AVFoundation's layer instructions change no colours and keep no transparency of a still picture.
// It draws the same layers (VideoLookRender.swift), moves, transitions and overlays included.

import AVFoundation
import CoreImage

struct LookColour: Equatable {
    var brightness = 0.0, contrast = 1.0, saturation = 1.0, warmth = 0.0

    init() {}
    init(_ d: [String: Any]?) {
        func v(_ k: String, _ or: Double) -> Double { (d?[k] as? NSNumber)?.doubleValue ?? or }
        brightness = v("brightness", 0); contrast = v("contrast", 1); saturation = v("saturation", 1); warmth = v("warmth", 0)
    }
    var written: [String: Any]? {
        self == LookColour() ? nil : ["brightness": LookMath.round(brightness), "contrast": LookMath.round(contrast), "saturation": LookMath.round(saturation), "warmth": LookMath.round(warmth)]
    }
    func apply(_ image: CIImage) -> CIImage {
        var out = image
        if brightness != 0 || contrast != 1 || saturation != 1 {
            out = out.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation])
        }
        if warmth != 0 { out = out.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500 + warmth * 3000, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)]) }
        return out
    }
}

extension VideoCut {
    var colour: LookColour {
        get { LookColour(extra["color"] as? [String: Any]) }
        set { extra["color"] = newValue.written }
    }
}

final class LookInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    // Without the first, the export leaves out what an animation tool draws: the subtitles.
    let enablePostProcessing = true, containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let layers: [LookLayer]
    init(_ layers: [LookLayer], duration: CMTime) {
        self.layers = layers
        timeRange = CMTimeRange(start: .zero, duration: duration)
        requiredSourceTrackIDs = Set(layers.filter { $0.still == nil }.map(\.track)).map { NSNumber(value: $0) }
    }
}

final class LookCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    // Without a working space the colours of a picture nothing is done to stay as they are.
    private let context = CIContext(options: [.workingColorSpace: NSNull()])
    private let queue = DispatchQueue(label: "video-look")
    private static let pixels: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.pixels }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.pixels }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [context] in
            guard let ins = request.videoCompositionInstruction as? LookInstruction, let out = request.renderContext.newPixelBuffer() else {
                request.finish(with: CocoaError(.featureUnsupported)); return
            }
            let size = request.renderContext.size, frame = CGRect(origin: .zero, size: size), t = request.compositionTime
            var picture = CIImage(color: .black).cropped(to: frame)
            for l in ins.layers where l.start <= t && t < l.end {
                guard let source = l.still ?? request.sourceFrame(byTrackID: l.track).map({ CIImage(cvPixelBuffer: $0) }) else { continue }
                let (move, alpha) = l.at(t.seconds)
                if alpha <= 0 { continue }
                // Core Image counts from the bottom, the transforms from the top.
                func flip(_ h: CGFloat) -> CGAffineTransform { CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h) }
                var image = (l.backdrop?.apply(source, colour: l.colour) ?? l.colour.map { $0.apply(source) } ?? source)
                // Covered last: nothing of what is under it is drawn (VideoBlur.swift).
                if let hide = l.cover?(t.seconds), !hide.isEmpty { image = CoverMath.cover(image, hide, of: source.extent) }
                image = image.transformed(by: flip(source.extent.height).concatenating(move).concatenating(flip(size.height)))
                if alpha < 1 { image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(alpha))]) }
                picture = image.composited(over: picture)
            }
            context.render(picture.cropped(to: frame), to: out)
            request.finish(withComposedVideoFrame: out)
        }
    }
}
