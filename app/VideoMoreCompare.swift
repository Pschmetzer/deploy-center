// Deploy Center — an already rendered video beside the video editor's (VideoEditor.swift) preview: both show the same
// moment and play together, so the cut can be compared with what was made of it.

import SwiftUI
import AVKit

extension VideoProject {
    /// Videos that may be renders of the cut: next to the JSON or in a renders folder there or one up, newest first.
    /// The cut's own clips are not renders of it.
    func renders() -> [URL] {
        let dir = url.deletingLastPathComponent()
        let used = Set(cuts.compactMap { resolve($0.source)?.resolvingSymlinksInPath().path })
        let all = [dir, dir.appendingPathComponent("renders"), dir.deletingLastPathComponent().appendingPathComponent("renders")].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        }
        func made(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        return all.filter { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) && !used.contains($0.resolvingSymlinksInPath().path) }
            .sorted { made($0) > made($1) }
    }

    /// Whether the second player has to jump: standing still to the picture, playing only when it drifted.
    nonisolated static func apart(_ main: Double, _ other: Double, rate: Float) -> Bool {
        !(abs(main - other) <= (rate == 0 ? 0.01 : 0.15))
    }
}

struct CompareMenu: View {
    let p: VideoProject
    var body: some View {
        Menu(L("Compare", "Vergleichen")) {
            Button(L("Newest rendered video next to the cut", "Neuestes gerendertes Video beim Schnitt")) {
                if let u = p.renders().first { p.compare = u }
                else { p.note = L("No rendered video was found next to the cut.", "Beim Schnitt liegt kein gerendertes Video.") }
            }
            Button(L("Choose a video …", "Video wählen …")) { if let u = VideoProject.pickMedia([.movie], message: L("Choose the rendered video", "Das gerenderte Video wählen")).first { p.compare = u } }
            Button(L("Close the comparison", "Vergleich schließen")) { p.compare = nil }.disabled(p.compare == nil)
        }
    }
}

/// Nothing while nothing is compared.
struct CompareSide: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        if let u = p.compare { CompareView(p: p, url: u).id(u) }
    }
}

private struct CompareView: View {
    let p: VideoProject
    let url: URL
    @State private var player: AVPlayer
    @StateObject private var clock: PlayClock

    init(p: VideoProject, url: URL) {
        self.p = p; self.url = url
        let player = AVPlayer()   // made again with every redraw: the file only comes in onAppear
        player.isMuted = true   // two sounds at once tell nothing
        _player = State(initialValue: player); _clock = StateObject(wrappedValue: PlayClock(player))
    }

    var body: some View {
        PlayerView(player: player, controls: .none)
            .overlay(alignment: .topLeading) {
                Text(L("Rendered (muted): ", "Gerendert (stumm): ") + Demo.mask(url.lastPathComponent)).font(.caption).lineLimit(1)
                    .padding(4).background(.black.opacity(0.6)).foregroundStyle(.white)
            }
            .onAppear { player.replaceCurrentItem(with: AVPlayerItem(url: url)); follow(p.clock.now) }
            .onReceive(p.clock.$now) { follow($0) }
            .onReceive(p.player.publisher(for: \.rate).receive(on: RunLoop.main)) { _ in follow(p.clock.now) }
            .onDisappear { player.pause() }
    }

    private func follow(_ t: Double) {
        let rate = p.player.rate
        if player.rate != rate { player.rate = rate }
        if VideoProject.apart(t, player.currentTime().seconds, rate: rate) { clock.scrub(to: t) }
    }
}
