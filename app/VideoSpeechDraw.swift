// Deploy Center — how a subtitle looks. One picture for both: laid over the player in the preview, and burnt
// into the export by Core Animation (AVVideoCompositionCoreAnimationTool does not work in a player).

import SwiftUI
@preconcurrency import AVFoundation

enum SubtitleArt {
    @MainActor private static let kept: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 200; return c }()
    /// The picture of a line in a video of `frame` pixels, only as big as the text needs.
    @MainActor static func image(_ s: ShownLine, word: Int?, look: SubtitleLook, scale: CGFloat, frame: CGSize) -> CGImage? {
        let parts = look == .word && !s.words.isEmpty ? s.words.map(\.text) : [s.text]
        let key = "\(look.rawValue)|\(scale)|\(word ?? -1)|\(Int(frame.width))x\(Int(frame.height))|\(parts.joined(separator: " "))" as NSString
        if let img = kept.object(forKey: key) { return img }
        let size = max(12, min(frame.width, frame.height) * 0.055) * scale
        let style = NSMutableParagraphStyle(); style.alignment = .center
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: style]
        if look != .box {
            let shadow = NSShadow(); shadow.shadowColor = NSColor.black; shadow.shadowBlurRadius = size * 0.12; shadow.shadowOffset = NSSize(width: 0, height: -size * 0.05)
            attributes[.shadow] = shadow
            attributes[.strokeColor] = NSColor.black; attributes[.strokeWidth] = -2.5
        }
        let text = NSMutableAttributedString(string: parts.joined(separator: " "), attributes: attributes)
        if let word, parts.indices.contains(word) {
            let before = parts.prefix(word).reduce(0) { $0 + ($1 as NSString).length + 1 }
            text.addAttribute(.foregroundColor, value: NSColor.systemYellow, range: NSRange(location: before, length: (parts[word] as NSString).length))
        }
        let pad = (size * 0.3).rounded()
        let used = text.boundingRect(with: CGSize(width: frame.width * 0.88, height: frame.height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        let width = Int(used.width.rounded(.up) + pad * 4), height = Int(used.height.rounded(.up) + pad * 2)
        guard width > 0, height > 0, let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if look == .box {
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.7))
            ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: pad, cornerHeight: pad, transform: nil))
            ctx.fillPath()
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        text.draw(with: CGRect(x: pad * 2, y: pad, width: CGFloat(width) - pad * 4, height: CGFloat(height) - pad * 2), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        NSGraphicsContext.restoreGraphicsState()
        let img = ctx.makeImage()
        if let img { kept.setObject(img, forKey: key) }
        return img
    }
}

extension VideoProject {
    var subtitleLook: SubtitleLook { SubtitleLook(rawValue: subtitles["look"] as? String ?? "") ?? .plain }
    /// Whether the preview and the export show them.
    var subtitlesInPicture: Bool { subtitles["burn"] as? Bool ?? true }
    var subtitleSize: SubtitleSize { SubtitleSize(rawValue: subtitles["size"] as? String ?? "") ?? .normal }
    /// The chosen place; without a choice it depends on the shape of the frame, so each exported format gets its own.
    func subtitlePlace(for frame: CGSize) -> SubtitlePlace { SubtitlePlace(rawValue: subtitles["place"] as? String ?? "") ?? .standard(frame) }

    /// The picture at second `t` with its subtitle drawn on: a picture and a GIF have no layers to carry it.
    func subtitled(_ img: CGImage, at t: Double, _ src: ExportSource) -> CGImage {
        guard subtitlesInPicture, let frame = src.built?.1?.renderSize, frame.width > 0, frame.height > 0, let s = SpeechText.line(at: t, src.said),
              let text = SubtitleArt.image(s, word: subtitleLook == .word ? SpeechText.word(at: t, s) : nil, look: subtitleLook, scale: subtitleSize.factor, frame: frame),
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        // A GIF's pictures are smaller than the frame; the place is the one the video export gives the line.
        let k = CGFloat(img.width) / frame.width, w = CGFloat(text.width) * k, h = CGFloat(text.height) * k
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.draw(text, in: CGRect(x: (CGFloat(img.width) - w) / 2, y: subtitlePlace(for: frame).lower(CGFloat(text.height), in: frame) * k, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    /// The composition of the export with the subtitles on top; as it was when there are none.
    func withSubtitles(_ plain: AVVideoComposition?, _ said: [ShownLine]) -> AVVideoComposition? {
        let shown = subtitlesInPicture ? said : []
        guard !shown.isEmpty, let plain, let out = plain.mutableCopy() as? AVMutableVideoComposition else { return plain }
        let frame = CGRect(origin: .zero, size: out.renderSize)
        let whole = CALayer(), video = CALayer()
        whole.frame = frame; video.frame = frame
        whole.addSublayer(video)
        let place = subtitlePlace(for: frame.size), scale = subtitleSize.factor
        for s in shown {
            for f in SpeechText.frames(s, look: subtitleLook) {
                guard let img = SubtitleArt.image(s, word: f.word, look: subtitleLook, scale: scale, frame: frame.size) else { continue }
                let layer = CALayer()
                layer.contents = img
                layer.frame = CGRect(x: (frame.width - CGFloat(img.width)) / 2, y: place.lower(CGFloat(img.height), in: frame.size), width: CGFloat(img.width), height: CGFloat(img.height))
                layer.opacity = 0
                // There only while this animation runs.
                let on = CABasicAnimation(keyPath: "opacity")
                on.fromValue = 1; on.toValue = 1
                on.beginTime = f.start > 0 ? f.start : AVCoreAnimationBeginTimeAtZero
                on.duration = f.end - f.start
                on.isRemovedOnCompletion = false
                layer.add(on, forKey: "shown")
                whole.addSublayer(layer)
            }
        }
        out.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: whole)
        return out
    }
}

/// The subtitle over the player, where the picture is inside it.
struct SubtitleOverlay: View {
    @ObservedObject var p: VideoProject
    @ObservedObject var clock: PlayClock

    var body: some View {
        GeometryReader { g in
            if p.subtitlesInPicture, let frame = p.built?.1?.renderSize, frame.width > 0, frame.height > 0,
               let s = SpeechText.line(at: clock.now, SpeechText.single(p.shownSubtitles)),
               let img = SubtitleArt.image(s, word: p.subtitleLook == .word ? SpeechText.word(at: clock.now, s) : nil, look: p.subtitleLook, scale: p.subtitleSize.factor, frame: frame) {
                let k = min(g.size.width / frame.width, g.size.height / frame.height)
                let w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
                Image(decorative: img, scale: 1).resizable().frame(width: w, height: h)
                    .position(x: g.size.width / 2, y: (g.size.height + frame.height * k) / 2 - p.subtitlePlace(for: frame).lower(CGFloat(img.height), in: frame) * k - h / 2)
                    .accessibilityLabel(s.text)
            }
        }
        .allowsHitTesting(false)
    }
}
