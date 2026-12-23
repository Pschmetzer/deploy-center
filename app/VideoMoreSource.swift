// Deploy Center — a look at a source file of the video editor (VideoEditor.swift) on its own: its own player, in and out,
// and only that part goes into the cut, at the playhead or behind the selected clip.

import SwiftUI
import AVFoundation

/// What is being looked at: `source` as the cut names it, and the clip an insert goes behind.
struct SourcePeek: Identifiable {
    let id = UUID()
    let source: String, file: URL
    var from: Double?, to: Double?
    var after: UUID?
}

extension VideoProject {
    static func halves(_ c: VideoCut, at: Double, taken: Set<String>) -> (VideoCut, VideoCut) {
        var a = c, b = VideoCut(raw: c.raw)   // a uid of its own: the list and timeline tell cuts apart by it
        a.outS = at; b.inS = at
        LookMath.parted(&a, &b)
        b.raw["id"] = freeID(a.id + "-b", taken)
        return (a, b)
    }

    /// `new` on the main track at second `t` of the timeline; a clip running then is split around it.
    static func spliced(_ cuts: [VideoCut], _ new: VideoCut, at t: Double) -> [VideoCut] {
        var out = cuts, start = 0.0
        for (i, c) in cuts.enumerated() where c.primary {
            let second = c.inS + (t - start) * c.speed
            if second - c.inS < 0.05 { out.insert(new, at: i); return out }
            if c.outS - second >= 0.05 {
                let (a, b) = halves(c, at: second, taken: Set(cuts.map(\.id) + [new.id]))
                out.replaceSubrange(i...i, with: [a, new, b])
                return out
            }
            start += c.length
        }
        out.insert(new, at: cuts.lastIndex(where: \.primary).map { $0 + 1 } ?? cuts.count)
        return out
    }

    /// Seconds `from` to `to` of a source as a clip of its own, at second `t` of the timeline, else behind `after`.
    func insertPart(_ source: String, from: Double, to: Double, at t: Double? = nil, after: UUID? = nil) {
        let stem = ((source as NSString).lastPathComponent as NSString).deletingPathExtension
        let new = VideoCut(raw: ["id": Self.freeID(stem, Set(cuts.map(\.id))), "source": source,
                                 "in_seconds": (from * 100).rounded() / 100, "out_seconds": (to * 100).rounded(.down) / 100])
        guard new.outS > new.inS else { return }
        edit { if let t { cuts = Self.spliced(cuts, new, at: t) } else { insert([new], after: after) } }
    }

    /// One video picked alone is looked at first; several, or pictures, go in whole.
    func addPicked(_ files: [URL], after: UUID?) {
        if files.count == 1, !Self.isStill(files[0]) { peek = SourcePeek(source: files[0].path, file: files[0], after: after) }
        else if !files.isEmpty { Task { await add(files, after: after) } }
    }
}

struct SourceSheet: View {
    let p: VideoProject
    let peek: SourcePeek
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer
    @StateObject private var clock: PlayClock
    @State private var range: CutRange
    @State private var length = 0.0
    @State private var unreadable = false

    init(p: VideoProject, peek: SourcePeek) {
        self.p = p; self.peek = peek
        let player = AVPlayer()   // made again with every redraw: the file only comes in the task
        _player = State(initialValue: player); _clock = StateObject(wrappedValue: PlayClock(player))
        _range = State(initialValue: CutRange(start: peek.from, end: peek.to))
    }

    var body: some View {
        let span = range.span(length) ?? (length > 0 ? 0...length : nil)
        VStack(spacing: 8) {
            Text(Demo.mask(peek.file.lastPathComponent)).bold().lineLimit(1)
            PlayerView(player: player).frame(width: 640, height: 360)
            HStack {
                Button(L("Set in (I)", "Anfang setzen (I)")) { range.mark(clock.now, start: true) }.keyboardShortcut("i", modifiers: [])
                Button(L("Set out (O)", "Ende setzen (O)")) { range.mark(clock.now, start: false) }.keyboardShortcut("o", modifiers: [])
                Spacer()
                if unreadable { Text(L("This file cannot be read.", "Diese Datei ist nicht lesbar.")).foregroundStyle(.red) }
                else if let s = span {
                    Text(TimelineMath.label(s.lowerBound, digits: 2) + " – " + TimelineMath.label(s.upperBound, digits: 2)
                         + " (" + String(format: "%.2f s", s.upperBound - s.lowerBound) + ")").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(L("Cancel", "Abbrechen"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Insert at the playhead", "Am Abspielkopf einfügen")) { insert(at: p.playhead) }
                Button(peek.after == nil ? L("Add at the end", "Am Ende anfügen") : L("Insert after the selected clip", "Hinter dem gewählten Clip einfügen")) { insert(at: nil) }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(span == nil)
        }
        .padding(16)
        .task {
            player.replaceCurrentItem(with: AVPlayerItem(url: peek.file))
            guard let d = try? await AVURLAsset(url: peek.file).load(.duration), d.seconds.isFinite, d.seconds > 0 else { unreadable = true; return }
            length = d.seconds
            clock.scrub(to: min(range.start ?? 0, length))
        }
        .onDisappear { player.pause() }
    }

    private func insert(at t: Double?) {
        guard let s = range.span(length) ?? (length > 0 ? 0...length : nil) else { return }
        p.insertPart(peek.source, from: s.lowerBound, to: s.upperBound, at: t, after: peek.after)
        dismiss()
    }
}
