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
    /// Layers are given from the back to the front.
    static func composition(_ layers: [LookLayer], size: CGSize, duration: CMTime) -> AVMutableVideoComposition {
        var marks: [CMTime] = [.zero, duration]
        for l in layers { marks += [l.start, l.end] + l.bends }
        marks = marks.filter { $0 >= .zero && $0 <= duration }.sorted()
        var cuts: [CMTime] = []
        for m in marks where cuts.last != m { cuts.append(m) }
        let v = AVMutableVideoComposition()
        v.renderSize = size; v.frameDuration = CMTime(value: 1, timescale: 30)
        v.instructions = zip(cuts, cuts.dropFirst()).map { from, to in
            let range = CMTimeRange(start: from, end: to)
            let ins = AVMutableVideoCompositionInstruction()
            ins.timeRange = range
            ins.layerInstructions = layers.filter { $0.start <= from && $0.end >= to }.reversed().map { l in
                let layer = AVMutableVideoCompositionLayerInstruction()
                layer.trackID = l.track
                let (a, ao) = l.at(from.seconds), (b, bo) = l.at(to.seconds)
                if a == b { layer.setTransform(a, at: from) } else { layer.setTransformRamp(fromStart: a, toEnd: b, timeRange: range) }
                if ao != bo { layer.setOpacityRamp(fromStartOpacity: ao, toEndOpacity: bo, timeRange: range) } else if ao != 1 { layer.setOpacity(ao, at: from) }
                return layer
            }
            return ins
        }
        return v
    }
}

extension VideoProject {
    /// The video composition for the clips on the main track `main`.
    func lookVideo(main: AVMutableCompositionTrack, clips: [LookClip], size: CGSize, duration: CMTime) -> AVMutableVideoComposition {
        let layers = clips.map { c -> LookLayer in
            let from = c.start.seconds, long = max(0.001, (c.end - c.start).seconds)
            return LookLayer(track: main.trackID, start: c.start, end: c.filled) { t in
                (LookMath.transform(natural: c.natural, turn: c.turn, frame: size, c.cut.placement(at: (t - from) / long)), 1)
            }
        }
        return LookRender.composition(layers, size: size, duration: duration)
    }
}
