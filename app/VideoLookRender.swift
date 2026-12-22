// Deploy Center — draws what VideoLook.swift describes: the video composition of the preview and the export.
// The pictures are layers with a time and a state at each moment; between two moments where something starts, ends
// or bends, AVFoundation's layer instructions ramp from one state to the next.

import AVFoundation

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
    /// Where the picture is and how much of it shows, at a second of the timeline.
    let at: (Double) -> (CGAffineTransform, Float)
}

enum LookRender {
    /// Layers are given from the back to the front, those of one track together. It is one instruction with one layer
    /// instruction per track: with an instruction per part of the timeline the export of still pictures now and then
    /// ends early.
    static func composition(_ layers: [LookLayer], size: CGSize, duration: CMTime) -> AVMutableVideoComposition {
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
        let v = AVMutableVideoComposition()
        v.renderSize = size; v.frameDuration = CMTime(value: 1, timescale: 30); v.instructions = [ins]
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
            let p = c.cut.placement(at: (t - c.start.seconds) / max(0.001, (c.end - c.start).seconds))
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
            middle.append(LookLayer(track: main.trackID, start: c.start, end: c.filled, bends: bends, at: state))

            // The incoming clip before the boundary, on top of the one going out.
            if let m = tIn, !first, m.kind != .black {
                let span = CMTimeRange(start: cm(start - inLong), end: c.start)
                if let id = extra(&head, c, handle(c, inLong, after: false), span) {
                    over.append(LookLayer(track: id, start: span.start, end: span.end) { t in
                        let done = min(1, max(0, 0.5 * (t - (start - inLong)) / inLong))
                        return (place(c, t, m.kind == .slide ? 1 - done : 0), Float(m.kind == .cross ? done : 1))
                    })
                }
            }
            // The outgoing clip behind the boundary, under the one coming in.
            if let m = tOut, !last, m.kind != .black {
                let span = CMTimeRange(start: c.end, end: cm(end + outLong))
                if let id = extra(&tail, c, handle(c, outLong, after: true), span) {
                    under.append(LookLayer(track: id, start: span.start, end: span.end) { t in
                        let done = min(1, max(0, 0.5 + 0.5 * (t - end) / outLong))
                        return (place(c, t, m.kind == .slide ? -done : 0), Float(m.kind == .cross && !covers(c) ? 1 - done : 1))
                    })
                }
            }
        }
        // Pictures over the cut, and under it for `background`.
        var above: [LookLayer] = [], behind: [LookLayer] = []
        for o in overlays where o.length > 0 && o.start < duration.seconds {
            guard let file = resolve(o.source) else { missing.append(o.source); continue }
            let still = Self.isStill(file)
            guard let u = still ? await Self.stillMovie(file) : file, case let asset = open(u),
                  let v = try? await asset.loadTracks(withMediaType: .video).first, let has = try? await v.load(.timeRange) else { missing.append(o.source); continue }
            let natural = (try? await v.load(.naturalSize)) ?? .zero, turn = (try? await v.load(.preferredTransform)) ?? .identity
            let speed = o.cut?.speed ?? 1, start = CMTime(seconds: o.start, preferredTimescale: 600)
            let long = min(CMTime(seconds: o.length, preferredTimescale: 600), duration - start)
            let part = still ? has : CMTimeRange(start: CMTime(seconds: o.cut?.inS ?? 0, preferredTimescale: 600), duration: CMTime(seconds: long.seconds * speed, preferredTimescale: 600)).intersection(has)
            guard !part.isEmpty, long > .zero else { continue }
            let span = CMTimeRange(start: start, duration: still ? long : CMTimeRange(start: .zero, duration: CMTime(seconds: part.duration.seconds / speed, preferredTimescale: 600)).duration)
            var track: AVMutableCompositionTrack?
            let clip = LookClip(cut: o.cut ?? VideoCut(raw: [:]), start: span.start, filled: span.end, end: span.end, video: v, has: has, still: still, natural: natural, turn: turn)
            guard let id = extra(&track, clip, part, span) else { missing.append(o.source); continue }
            let box = CGRect(origin: .zero, size: natural).applying(turn).size
            overlaySizes[o.source] = box
            let at: CGAffineTransform?
            if let position = o.position {
                let r = LookMath.overlayRect(position, natural: box, frame: size)
                let shown = CGRect(origin: .zero, size: natural).applying(turn)
                at = box.width > 0 && box.height > 0 ? turn.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
                    .concatenating(CGAffineTransform(scaleX: r.width / box.width, y: r.height / box.height))
                    .concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)) : turn
            } else { at = nil }
            let layer = LookLayer(track: id, start: span.start, end: span.end) { t in (at ?? place(clip, t, 0), Float(o.opacity)) }
            if o.below { behind.append(layer) } else { above.append(layer) }
        }
        return LookRender.composition(behind + under + middle + over + above, size: size, duration: duration)
    }
}
