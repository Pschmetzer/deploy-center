// Deploy Center — templates for a new cut in the video editor (VideoEditor.swift). The clips are ordered by their names:
// those called intro, hook or start first, outro, end or cta last, the rest as Finder sorts them.

import Foundation

enum VideoTemplate: String, CaseIterable, Identifiable {
    case reel, product, explainer
    var id: String { rawValue }
    var name: String {
        switch self {
        case .reel: L("Reel (9:16, short clips)", "Reel (9:16, kurze Clips)")
        case .product: L("Product video (16:9)", "Produktvideo (16:9)")
        case .explainer: L("Explainer (16:9, whole clips)", "Erklärvideo (16:9, ganze Clips)")
        }
    }
    var resolution: String { self == .reel ? "1080x1920" : "1920x1080" }
    /// The longest a video runs (nil: whole) and how long a picture stays.
    var lengths: (video: Double?, still: Double) {
        switch self {
        case .reel: (3, 2)
        case .product: (5, 3)
        case .explainer: (nil, 5)
        }
    }

    static func ordered(_ files: [URL]) -> [URL] {
        func place(_ u: URL) -> Int {
            let words = Set(u.deletingPathExtension().lastPathComponent.lowercased().split { !$0.isLetter }.map(String.init))
            if !words.isDisjoint(with: ["intro", "hook", "start"]) { return 0 }
            return words.isDisjoint(with: ["outro", "end", "ende", "cta"]) ? 1 : 2
        }
        return files.sorted { place($0) != place($1) ? place($0) < place($1) : $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The new cut's file, from one cut per clip (`VideoProject.newCuts` of the ordered files).
    @MainActor func doc(_ cuts: [VideoCut]) -> [String: Any] {
        let wh = resolution.split(separator: "x").compactMap { Int($0) }
        let cuts = cuts.map { c -> [String: Any] in
            var c = c
            if VideoProject.isStill(URL(fileURLWithPath: c.source)) { c.outS = lengths.still }
            else if let most = lengths.video { c.outS = min(c.outS, most) }
            return c.raw
        }
        return ["version": "1.0", "render_runtime": "ffmpeg", "cuts": cuts,
                "metadata": ["resolution": resolution, "compose_target": ["width": wh[0], "height": wh[1], "fit": "cover"] as [String: Any]] as [String: Any]]
    }
}
