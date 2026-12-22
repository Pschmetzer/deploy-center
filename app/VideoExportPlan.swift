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
        return L("A GIF may be at most \(most) s long; this is \(have) s. Set a shorter range first (I and O).",
                 "Ein GIF darf höchstens \(most) s lang sein; dies sind \(have) s. Bitte erst einen kürzeren Bereich setzen (I und O).")
    }
    /// The moments the pictures are taken at.
    static func times(from: Double, length: Double) -> [Double] {
        (0..<max(1, Int((length * fps).rounded()))).map { from + Double($0) / fps }
    }
}

/// The part of the cut marked with I and O, in seconds of the timeline; an end that is not set is the cut's own.
/// It limits exports and the loop. Not part of the file.
struct ExportRange: Equatable {
    var start: Double?
    var end: Double?
    var limitsExport = true
    var loops = false
    /// Shorter than this is no range.
    static let shortest = 0.1

    var isSet: Bool { start != nil || end != nil }

    /// Sets the start at `t`; an end at or before it is dropped.
    mutating func setStart(_ t: Double) {
        start = max(0, t)
        if let e = end, e - t < Self.shortest { end = nil }
    }
    mutating func setEnd(_ t: Double) {
        end = max(0, t)
        if let s = start, t - s < Self.shortest { start = nil }
    }
    /// The marked part of a cut of `total` seconds; nil when nothing is marked, or the cut got too short for it.
    func marked(total: Double) -> (start: Double, end: Double)? {
        let a = start ?? 0, b = min(end ?? total, total)
        return isSet && b - a >= Self.shortest - 0.001 ? (a, b) : nil
    }
    /// What an export takes: the marked part, or all; nil when it is to take the marked part and none is left.
    func exported(total: Double) -> (start: Double, end: Double)? {
        limitsExport && isSet ? marked(total: total) : (0, total)
    }
}

/// The frame an export is built in. `asCut` is the cut's own.
enum ExportFormat: String, CaseIterable, Identifiable {
    case asCut, portrait, landscape, square
    var id: String { rawValue }
    var resolution: String? {
        switch self {
        case .asCut: nil
        case .portrait: "1080x1920"
        case .landscape: "1920x1080"
        case .square: "1080x1080"
        }
    }
    var name: String {
        switch self {
        case .asCut: L("As the cut", "Wie der Schnitt")
        case .portrait: L("Portrait 9:16", "Hochformat 9:16")
        case .landscape: L("Landscape 16:9", "Querformat 16:9")
        case .square: L("Square 1:1", "Quadrat 1:1")
        }
    }
}

/// Where the video is meant for: its frame, its quality and how long it may be there.
enum ExportPreset: String, CaseIterable, Identifiable {
    case free, reels, tiktok, shorts, youtube, website
    var id: String { rawValue }
    var name: String {
        switch self {
        case .free: L("No preset", "Keine Vorlage")
        case .reels: L("Instagram Reels", "Instagram Reels")
        case .tiktok: L("TikTok", "TikTok")
        case .shorts: L("YouTube Shorts", "YouTube Shorts")
        case .youtube: L("YouTube", "YouTube")
        case .website: L("Website (720p)", "Website (720p)")
        }
    }
    var format: ExportFormat {
        switch self {
        case .free: .asCut
        case .reels, .tiktok, .shorts: .portrait
        case .youtube, .website: .landscape
        }
    }
    /// The 720p file, for a page that has to load quickly.
    var small: Bool { self == .website }
    /// What a cut of `seconds` runs into there; nil when it is fine.
    func warning(seconds: Double) -> String? {
        switch self {
        case .reels where seconds > 180:
            L("Over 3 minutes: Instagram may not recommend this Reel to people who do not follow you.",
              "Über 3 Minuten: Instagram empfiehlt dieses Reel Menschen, die dir nicht folgen, womöglich nicht.")
        case .tiktok where seconds > 600:
            L("Over 10 minutes: TikTok may not take it.", "Über 10 Minuten: TikTok nimmt es womöglich nicht an.")
        case .shorts where seconds > 180:
            L("Over 3 minutes it is not a Short any more.", "Über 3 Minuten ist es kein Short mehr.")
        case .youtube where seconds > 900:
            L("Over 15 minutes: YouTube takes this only from a verified account.",
              "Über 15 Minuten: YouTube nimmt das nur von einem bestätigten Konto an.")
        default: nil
        }
    }
}

enum ExportFiles {
    /// The files for `formats` beside the chosen one: one format takes the chosen name, several are told apart by it.
    static func videos(_ chosen: URL, _ formats: [ExportFormat]) -> [(format: ExportFormat, file: URL)] {
        guard formats.count > 1 else { return [(formats.first ?? .asCut, chosen)] }
        let stem = chosen.deletingPathExtension().lastPathComponent, ext = chosen.pathExtension
        return formats.map { f in
            (f, f == .asCut ? chosen : chosen.deletingLastPathComponent().appendingPathComponent("\(stem)-\(f.rawValue).\(ext)"))
        }
    }
}

/// How many pictures a second the cut has: `metadata.fps`, else that of its first video.
enum FrameRate {
    static let choices: [Double] = [24, 25, 30, 50, 60]
    static let fallback = 30.0

    static func effective(chosen: Double?, first: Double?) -> Double {
        [chosen, first].compactMap { $0 }.first { $0 >= 1 && $0 <= 120 } ?? fallback
    }
    /// How long one picture lasts, as a fraction of a second: exact for 29.97 and its kind, else the nearest whole rate.
    static func duration(_ fps: Double) -> (value: Int64, scale: Int32) {
        let whole = max(1, fps.rounded())
        if abs(fps - whole * 1000 / 1001) < 0.01 { return (1001, Int32(whole) * 1000) }
        return (1, Int32(whole))
    }
}

enum ExportQueueRules {
    /// Which of the waiting exports starts now; `forced` are those the person told to start. nil: all wait, the Mac is very busy.
    static func next(forced: [Bool], busy: Bool) -> Int? {
        if let i = forced.firstIndex(of: true) { return i }
        return busy || forced.isEmpty ? nil : 0
    }
}

enum ExportQuit {
    /// What quitting asks while `count` exports run or wait.
    static func question(_ count: Int) -> String {
        count == 1 ? L("An export is not finished yet. Quit anyway?", "Ein Export ist noch nicht fertig. Trotzdem beenden?")
                   : L("\(count) exports are not finished yet. Quit anyway?", "\(count) Exporte sind noch nicht fertig. Trotzdem beenden?")
    }
}
