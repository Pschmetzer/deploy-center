// Deploy Center — the beats of the video editor's music (VideoEditor.swift), found from its energy, and the cut
// points moved onto them.

import SwiftUI

extension SoundMath {
    /// Seconds at which the energy jumps: well above what is usual around it, and the biggest jump nearby.
    static func beats(_ peaks: [Float], rate: Double = Waveform.rate) -> [Double] {
        let energy = peaks.map { $0 * $0 }
        let rise = energy.indices.map { max(0, energy[$0] - ($0 > 0 ? energy[$0 - 1] : 0)) }
        guard let most = rise.max(), most > 0.001 else { return [] }
        let near = Int(rate / 4), around = Int(rate)
        var out: [Int] = []
        for i in rise.indices where rise[i] > most / 10 {
            let wide = rise[max(0, i - around)..<min(rise.count, i + around + 1)]
            guard rise[i] > 2 * wide.reduce(0, +) / Float(wide.count),
                  rise[i] == rise[max(0, i - near)..<min(rise.count, i + near + 1)].max(),
                  out.last.map({ i - $0 > near }) ?? true else { continue }
            out.append(i)
        }
        return out.map { Double($0) / rate }
    }
}

extension VideoProject {
    /// Moves every cut point to the nearest beat at most a second away, as far as the clip before it reaches; one step to undo.
    @discardableResult func cuts(on beats: [Double]) -> Int {
        var new = cuts, t = 0.0, moved = 0
        for i in new.indices.filter({ new[$0].primary }).dropLast() {
            let c = new[i], end = t + c.length
            if let beat = beats.min(by: { abs($0 - end) < abs($1 - end) }), abs(beat - end) <= 1, beat - t >= 0.1 {
                // An out point already behind the end of the file may stay, but not move further.
                new[i].outS = min(c.inS + (beat - t) * c.speed, seconds[c.source].map { max($0, c.outS) } ?? .infinity)
                if abs(new[i].outS - c.outS) >= 0.005 { moved += 1 }
            }
            t += new[i].length
        }
        if moved > 0 { edit { cuts = new } }
        return moved
    }

    func cutToTheBeat() async {
        guard let id = music?["asset_id"] as? String, let file = resolve(id) else { return }
        let beats = SoundMath.beats(await Waveform.peaks(file))
        guard !beats.isEmpty else { note = L("No beat found in this music.", "In dieser Musik wurde kein Takt gefunden."); return }
        let n = cuts(on: beats)
        note = L("\(n) cut points moved to the beat.", "\(n) Schnittstellen auf den Takt gelegt.")
    }
}
