// Deploy Center — what an export of the video editor is made of, without AVFoundation so the tests can check it:
// the kinds of export, their file names and the limits of a GIF.

import Foundation

enum ExportKind: String, CaseIterable {
    case video, sound, picture, gif
    var ext: String {
        switch self {
        case .video: "mp4"
        case .sound: "m4a"
        case .picture: "png"
        case .gif: "gif"
        }
    }
    var menuName: String {
        switch self {
        case .video: L("Video (MP4) …", "Video (MP4) …")
        case .sound: L("Sound only (M4A) …", "Nur Ton (M4A) …")
        case .picture: L("Current picture (PNG) …", "Aktuelles Bild (PNG) …")
        case .gif: L("GIF …", "GIF …")
        }
    }
    /// The name the save panel suggests for a cut kept in `base`.json.
    func fileName(_ base: String) -> String { base + (self == .picture ? "-picture." : "-edit.") + ext }
}

/// A GIF is small and short: every picture is kept whole, so the file grows fast.
enum GifPlan {
    static let fps = 10.0
    /// The longer side in pixels.
    static let side = 480.0
    static let longest = 15.0

    /// Why a GIF of `seconds` is not made; nil when it is.
    static func problem(seconds: Double) -> String? {
        if seconds <= 0 { return L("There is nothing to export.", "Es gibt nichts zu exportieren.") }
        // A hair over is rounding, not length.
        guard seconds > longest + 0.05 else { return nil }
        let have = Int(seconds.rounded(.up)), most = Int(longest)
        return L("A GIF may be at most \(most) s long; this is \(have) s. Make it shorter first.",
                 "Ein GIF darf höchstens \(most) s lang sein; dies sind \(have) s. Bitte erst kürzen.")
    }
    /// The moments the pictures are taken at.
    static func times(from: Double, length: Double) -> [Double] {
        (0..<max(1, Int((length * fps).rounded()))).map { from + Double($0) / fps }
    }
}
