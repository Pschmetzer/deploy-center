// Deploy Center — presets of the video editor's export for places videos go to: the frame, the quality, and how
// long the place takes. The open cut stays as it is: a copy of it is framed.

import Foundation

enum VideoPlace: CaseIterable, Identifiable {
    case reels, tiktok, shorts, youtube
    var id: Self { self }
    var name: String {
        switch self {
        case .reels: "Instagram Reels"
        case .tiktok: "TikTok"
        case .shorts: "YouTube Shorts"
        case .youtube: "YouTube"
        }
    }
    var frame: String { self == .youtube ? "1920x1080" : "1080x1920" }
    var quality: VideoQuality { .best }
    var suffix: String { "-" + name.lowercased().replacingOccurrences(of: " ", with: "-") + ".mp4" }

    /// What to know about a cut of `length` seconds; nil when it fits. Only limits that are sure: what Reels and
    /// TikTok take differs by account and changes, so nothing is said there.
    func note(_ length: Double) -> String? {
        switch self {
        case .shorts where length > 180: L("Longer than 3 min: YouTube will not treat it as a Short.", "Länger als 3 min: YouTube behandelt es nicht als Short.")
        case .youtube where length > 900: L("Longer than 15 min: YouTube takes that only from a verified account.", "Länger als 15 min: YouTube nimmt das nur von bestätigten Konten an.")
        default: nil
        }
    }
}

/// The formats a cut can be written in at one go.
enum CutShape: String, CaseIterable, Identifiable {
    case portrait, landscape, square
    var id: String { rawValue }
    var key: String { "videoExportShape." + rawValue }
    var frame: String {
        switch self {
        case .portrait: "1080x1920"
        case .landscape: "1920x1080"
        case .square: "1080x1080"
        }
    }
    var suffix: String {
        switch self {
        case .portrait: "-9x16"
        case .landscape: "-16x9"
        case .square: "-1x1"
        }
    }
    var name: String {
        switch self {
        case .portrait: L("Portrait 9:16", "Hochformat 9:16")
        case .landscape: L("Landscape 16:9", "Querformat 16:9")
        case .square: L("Square 1:1", "Quadrat 1:1")
        }
    }
    /// One file a format beside `base`; the panel asked about `base` only, so a name already there gets a number.
    static func files(_ base: URL, _ shapes: [CutShape], taken: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [(out: URL, frame: String?)] {
        let dir = base.deletingLastPathComponent(), name = base.deletingPathExtension().lastPathComponent
        return shapes.map { s in
            var u = dir.appendingPathComponent(name + s.suffix + ".mp4"), n = 2
            while taken(u) { u = dir.appendingPathComponent("\(name)\(s.suffix)-\(n).mp4"); n += 1 }
            return (u, s.frame)
        }
    }
}
