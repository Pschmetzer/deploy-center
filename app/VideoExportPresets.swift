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
