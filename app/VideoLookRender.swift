// Deploy Center — draws what VideoLook.swift describes: the video composition of the preview and the export.
// The pictures are layers with a time and a state at each moment; between two moments where something starts, ends
// or bends, AVFoundation's layer instructions ramp from one state to the next.

import AVFoundation
import CoreImage

/// A primary clip as `rebuild()` put it on the main track.
struct LookClip {
    let cut: VideoCut
    /// Its place on the timeline; `filled` ends before `end` when the file is shorter than the cut says.
    let start: CMTime, filled: CMTime, end: CMTime
    let video: AVAssetTrack
    /// What the file has, and whether it is a picture: what a transition may take beyond in and out.
    let has: CMTimeRange, still: Bool
    let natural: CGSize, turn: CGAffineTransform
}

/// One picture on the screen from `start` to `end`.
struct LookLayer {
    let track: CMPersistentTrackID
    let start: CMTime, end: CMTime
    /// Further moments where the movement bends.
    var bends: [CMTime] = []
    /// Only the compositor (VideoLookColor.swift) draws these two: colours, and a picture that needs no track.
    var colour: LookColour?
    var still: CIImage?
    var backdrop: LookBackdrop?
    /// Covered rectangles of its own picture at a second of the timeline (VideoBlur.swift).
    var cover: ((Double) -> [CGRect])?
    /// Where the picture is and how much of it shows, at a second of the timeline.
    let at: (Double) -> (CGAffineTransform, Float)
}

enum LookRender {
    /// Layers are given from the back to the front, those of one track together. It is one instruction with one layer
    /// instruction per track: with an instruction per part of the timeline the export of still pictures now and then
    /// ends early.
    static func composition(_ layers: [LookLayer], size: CGSize, duration: CMTime) -> AVMutableVideoComposition {
        let v = AVMutableVideoComposition()
        v.renderSize = size; v.frameDuration = CMTime(value: 1, timescale: 30)
        if layers.contains(where: { $0.colour != nil || $0.still != nil || $0.backdrop != nil || $0.cover != nil }) {
            v.customVideoCompositorClass = LookCompositor.self
            v.instructions = [LookInstruction(layers, duration: duration)]
            return v
        }
        var tracks: [CMPersistentTrackID] = []
        for l in layers where !tracks.contains(l.track) { tracks.append(l.track) }
        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, duration: duration)
        ins.layerInstructions = tracks.reversed().map { id in
            let layer = AVMutableVideoCompositionLayerInstruction()
            layer.trackID = id
            for l in layers where l.track == id {
                var marks: [CMTime] = []
                for m in ([l.start, l.end] + l.bends).map({ min(max($0, .zero), duration) }).sorted() where marks.last != m { marks.append(m) }
                for (from, to) in zip(marks, marks.dropFirst()) where from >= l.start && to <= l.end {
                    let range = CMTimeRange(start: from, end: to)
                    let (a, ao) = l.at(from.seconds), (b, bo) = l.at(to.seconds)
                    if a == b { layer.setTransform(a, at: from) } else { layer.setTransformRamp(fromStart: a, toEnd: b, timeRange: range) }
                    if ao == bo { layer.setOpacity(ao, at: from) } else { layer.setOpacityRamp(fromStartOpacity: ao, toEndOpacity: bo, timeRange: range) }
                }
            }
            return layer
        }
        v.instructions = [ins]
        return v
    }
}

extension VideoProject {
    /// The video composition for the clips on the main track `main`. A transition takes the pictures the other clip
    /// needs for it from beyond its in or out point, on a track of their own; where the file has none, a frame holds.
    func lookVideo(_ comp: AVMutableComposition, main: AVMutableCompositionTrack, clips: [LookClip], size: CGSize, duration: CMTime,
                   open: (URL) -> AVURLAsset, missing: inout [String]) async -> AVMutableVideoComposition {
        let moves = transitions
        var head: AVMutableCompositionTrack?, tail: AVMutableCompositionTrack?
        var under: [LookLayer] = [], middle: [LookLayer] = [], over: [LookLayer] = []
        let frame = CGRect(origin: .zero, size: size)
        func colour(_ c: VideoCut?) -> LookColour? { c.map(\.colour).flatMap { $0 == LookColour() ? nil : $0 } }

        /// `part` of a clip's file over `span` of the timeline.
        func extra(_ track: inout AVMutableCompositionTrack?, _ c: LookClip, _ part: CMTimeRange, _ span: CMTimeRange) -> CMPersistentTrackID? {
            if track == nil { track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
            guard let track else { return nil }
            // An empty track makes every export fail.
            guard (try? track.insertTimeRange(part, of: c.video, at: span.start)) != nil else { if track.segments.isEmpty { comp.removeTrack(track) }; return nil }
            track.scaleTimeRange(CMTimeRange(start: span.start, duration: part.duration), toDuration: span.duration)
            return track.trackID
        }
        /// The seconds of the file a transition of `half` seconds uses before the clip's in point (`after`: behind its out point).
        func handle(_ c: LookClip, _ half: Double, after: Bool) -> CMTimeRange {
            if c.still { return c.has }
            let frameLong = CMTime(value: 1, timescale: 30), long = CMTime(seconds: half * c.cut.speed, preferredTimescale: 600)
            let edge = CMTime(seconds: after ? c.cut.outS : c.cut.inS, preferredTimescale: 600)
            let wanted = CMTimeRange(start: after ? edge : edge - long, duration: long).intersection(c.has)
            if wanted.duration >= frameLong { return wanted }
            let held = after ? min(edge, c.has.end) - frameLong : max(edge, c.has.start)
            return CMTimeRange(start: max(c.has.start, held), duration: frameLong)
        }
        /// A clip's picture at a second of the timeline, moved `dx` frames to the side.
        func place(_ c: LookClip, _ t: Double, _ dx: Double) -> CGAffineTransform {
            let p = c.cut.placement(at: (t - c.start.seconds) / max(0.001, (c.end - c.start).seconds),
                                    box: CGRect(origin: .zero, size: c.natural).applying(c.turn).size, frame: size)
            return LookMath.transform(natural: c.natural, turn: c.turn, frame: size, p).concatenating(CGAffineTransform(translationX: dx * size.width, y: 0))
        }
        func covers(_ c: LookClip) -> Bool {
            let box = CGRect(origin: .zero, size: c.natural).applying(c.turn).size
            return LookMath.rect(box: box, frame: size, c.cut.placement).insetBy(dx: -1, dy: -1).contains(frame)
        }

        // The boundaries of the cuts, as `moves` counts them; a clip whose file is missing is not among `clips`.
        let order = cuts.filter { $0.primary && $0.outS > $0.inS }.map(\.uid)
        for c in clips {
            guard let n = order.firstIndex(of: c.cut.uid), moves.indices.contains(n + 1) else { continue }
            let tIn = moves[n], tOut = moves[n + 1]
            let start = c.start.seconds, end = c.end.seconds
            let first = n == 0, last = n + 1 == order.count
            // How much of each transition lies inside this clip: half, but all of it at the ends of the cut.
            let inLong = tIn.map { first ? $0.seconds : $0.seconds / 2 } ?? 0, outLong = tOut.map { last ? $0.seconds : $0.seconds / 2 } ?? 0
            func cm(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
            var bends: [CMTime] = []
            if tIn != nil { bends.append(cm(start + inLong)) }
            if tOut != nil { bends.append(cm(end - outLong)) }
            if c.cut.follows { bends += c.cut.faceKeys.compactMap { $0.first.map { cm(start + ($0 - c.cut.inS) / c.cut.speed) } }.filter { $0 > c.start && $0 < c.filled } }

            func state(_ t: Double) -> (CGAffineTransform, Float) {
                var alpha = 1.0, dx = 0.0
                // Fade through black; at the ends of the cut every kind is that.
                if let m = tIn, first || m.kind == .black { alpha = min(alpha, (t - start) / inLong) }
                if let m = tOut, last || m.kind == .black { alpha = min(alpha, (end - t) / outLong) }
                // Behind the boundary the incoming clip finishes its way in; before it, it starts on its way out.
                if let m = tIn, !first, t < start + inLong {
                    let done = 0.5 + 0.5 * (t - start) / inLong
                    if m.kind == .cross { alpha = done }
                    if m.kind == .slide { dx = 1 - done }
                }
                if let m = tOut, !last, t > end - outLong {
                    let done = 0.5 * (t - (end - outLong)) / outLong
                    if m.kind == .slide { dx = -done }
                    if m.kind == .cross, !covers(c) { alpha = 1 - done }
                }
                return (place(c, t, dx), Float(min(1, max(0, alpha))))
            }
            func hide(_ second: @escaping (Double) -> Double) -> ((Double) -> [CGRect])? {
                coverAt(resolve(c.cut.source), natural: c.natural, turn: c.turn, still: c.still, second: second)
            }
            /// The seconds of the file that `part`, spread over `span`, shows at `t`.
            func inside(_ part: CMTimeRange, _ span: CMTimeRange) -> (Double) -> Double {
                { t in part.start.seconds + (t - span.start.seconds) / max(0.001, span.duration.seconds) * part.duration.seconds }
            }
            var layer = LookLayer(track: main.trackID, start: c.start, end: c.filled, bends: bends, colour: colour(c.cut), backdrop: lookBackdrop(c.cut, turn: c.turn), at: state)
            layer.cover = hide { c.cut.inS + ($0 - start) * c.cut.speed }
            middle.append(layer)

            // The incoming clip before the boundary, on top of the one going out.
            if let m = tIn, !first, m.kind != .black {
                let span = CMTimeRange(start: cm(start - inLong), end: c.start)
                let part = handle(c, inLong, after: false)
                if let id = extra(&head, c, part, span) {
                    var layer = LookLayer(track: id, start: span.start, end: span.end, colour: colour(c.cut), backdrop: lookBackdrop(c.cut, turn: c.turn)) { t in
                        let done = min(1, max(0, 0.5 * (t - (start - inLong)) / inLong))
                        return (place(c, t, m.kind == .slide ? 1 - done : 0), Float(m.kind == .cross ? done : 1))
                    }
                    layer.cover = hide(inside(part, span))
                    over.append(layer)
                }
            }
            // The outgoing clip behind the boundary, under the one coming in.
            if let m = tOut, !last, m.kind != .black {
                let span = CMTimeRange(start: c.end, end: cm(end + outLong))
                let part = handle(c, outLong, after: true)
                if let id = extra(&tail, c, part, span) {
                    var layer = LookLayer(track: id, start: span.start, end: span.end, colour: colour(c.cut), backdrop: lookBackdrop(c.cut, turn: c.turn)) { t in
                        let done = min(1, max(0, 0.5 + 0.5 * (t - end) / outLong))
                        return (place(c, t, m.kind == .slide ? -done : 0), Float(m.kind == .cross && !covers(c) ? 1 - done : 1))
                    }
                    layer.cover = hide(inside(part, span))
                    under.append(layer)
                }
            }
        }
        // Pictures over the cut, and under it for `background`.
        var above: [LookLayer] = [], behind: [LookLayer] = []
        for o in overlays where o.length > 0 && o.start < duration.seconds {
            guard let file = resolve(o.source) else { missing.append(o.source); continue }
            let start = CMTime(seconds: o.start, preferredTimescale: 600)
            var long = min(CMTime(seconds: o.length, preferredTimescale: 600), duration - start)
            guard long > .zero else { continue }
            // A picture is drawn as it is, so what is see-through in it stays so; a video goes on a track of its own.
            var picture: CIImage?, id = kCMPersistentTrackID_Invalid
            var natural = CGSize.zero, turn = CGAffineTransform.identity
            if Self.isStill(file) {
                guard let image = CIImage(contentsOf: file, options: [.applyOrientationProperty: true]) else { missing.append(o.source); continue }
                picture = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                natural = image.extent.size
            } else {
                let asset = open(file)
                guard let v = try? await asset.loadTracks(withMediaType: .video).first, let has = try? await v.load(.timeRange) else { missing.append(o.source); continue }
                natural = (try? await v.load(.naturalSize)) ?? .zero
                turn = (try? await v.load(.preferredTransform)) ?? .identity
                let speed = o.cut?.speed ?? 1
                let part = CMTimeRange(start: CMTime(seconds: o.cut?.inS ?? 0, preferredTimescale: 600), duration: CMTime(seconds: long.seconds * speed, preferredTimescale: 600)).intersection(has)
                guard !part.isEmpty else { continue }
                long = CMTime(seconds: part.duration.seconds / speed, preferredTimescale: 600)
                guard let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                guard (try? track.insertTimeRange(part, of: v, at: start)) != nil else { comp.removeTrack(track); missing.append(o.source); continue }
                track.scaleTimeRange(CMTimeRange(start: start, duration: part.duration), toDuration: long)
                id = track.trackID
            }
            let shown = CGRect(origin: .zero, size: natural).applying(turn)
            guard shown.width > 0, shown.height > 0 else { continue }
            overlaySizes[o.source] = shown.size
            let move: CGAffineTransform
            if let position = o.position {
                let r = LookMath.overlayRect(position, natural: shown.size, frame: size)
                move = turn.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
                    .concatenating(CGAffineTransform(scaleX: r.width / shown.width, y: r.height / shown.height))
                    .concatenating(CGAffineTransform(translationX: r.minX, y: r.minY))
            } else {
                move = LookMath.transform(natural: natural, turn: turn, frame: size, o.cut?.placement ?? Placement())
            }
            let opacity = Float(o.opacity)
            var layer = LookLayer(track: id, start: start, end: start + long, colour: colour(o.cut), backdrop: lookBackdrop(o.cut, turn: turn)) { _ in (move, opacity) }
            layer.still = picture
            let from = o.cut?.inS ?? 0, speed = o.cut?.speed ?? 1
            layer.cover = coverAt(file, natural: natural, turn: turn, still: picture != nil) { from + ($0 - start.seconds) * speed }
            if o.below { behind.append(layer) } else { above.append(layer) }
        }
        missing += cuts.compactMap { if case .picture(let p) = $0.backdrop, resolve(p) == nil { p } else { nil } }
        return LookRender.composition(behind + under + middle + over + above, size: size, duration: duration)
    }
}
