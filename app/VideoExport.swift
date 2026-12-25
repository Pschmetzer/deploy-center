// Deploy Center — the export of the video editor (VideoEditor.swift): a video, its sound, one picture or a GIF;
// quality with the size to expect in the save panel, progress with the time left, cancel, and a notification when the app is not in front.

import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

enum VideoQuality: String, CaseIterable, Identifiable {
    case best, hevc, small
    static let key = "videoExportQuality"
    var id: String { rawValue }
    var preset: String {
        switch self {
        case .best: AVAssetExportPresetHighestQuality
        case .hevc: AVAssetExportPresetHEVCHighestQuality
        case .small: AVAssetExportPreset1280x720
        }
    }
    var name: String {
        switch self {
        case .best: L("Best, plays everywhere (H.264)", "Beste, läuft überall (H.264)")
        case .hevc: L("Best, smaller file (HEVC)", "Beste, kleinere Datei (HEVC)")
        case .small: L("Small, to send (720p)", "Klein, zum Verschicken (720p)")
        }
    }
}

/// What the Export menu can write.
enum ExportKind: CaseIterable, Identifiable {
    case video, sound, picture, gif
    var id: Self { self }
    var type: UTType {
        switch self {
        case .video: .mpeg4Movie
        case .sound: .mpeg4Audio
        case .picture: .png
        case .gif: .gif
        }
    }
    var suffix: String {
        switch self {
        case .video: "-edit.mp4"
        case .sound: "-sound.m4a"
        case .picture: "-picture.png"
        case .gif: "-edit.gif"
        }
    }
    var title: String {
        switch self {
        case .video: L("Video (MP4) …", "Video (MP4) …")
        case .sound: L("Sound only (M4A) …", "Nur Ton (M4A) …")
        case .picture: L("This picture (PNG) …", "Dieses Bild (PNG) …")
        case .gif: L("GIF …", "GIF …")
        }
    }
}

/// A GIF is small and short: it keeps every picture whole, so length costs a lot.
enum GIFPlan {
    static let side = 480.0, fps = 10.0, longest = 15.0
    /// The moments to take, in seconds from the start; nil when `length` is too long.
    static func times(_ length: Double) -> [Double]? {
        guard length > 0, length <= longest + 0.05 else { return nil }
        return (0..<max(1, Int((length * fps - 0.01).rounded(.up)))).map { Double($0) / fps }
    }
    static var tooLong: String { L("A GIF can be \(Int(longest)) s at most. Set a shorter range (I and O), or export a video.", "Ein GIF kann höchstens \(Int(longest)) s lang sein. Setze einen kürzeren Bereich (I und O) oder exportiere ein Video.") }
}

/// What an export reads: the composition, the range it is limited to, and how long that is.
struct ExportSource {
    let built: VideoProject.Built?
    let span: ClosedRange<Double>?
    let length: Double
    /// What was said when the export was asked for, on the timeline of the whole cut.
    var said: [ShownLine] = []
}

/// How an export ended. `cancelled` says nothing went wrong.
enum ExportEnd: Equatable { case done, cancelled, failed(String) }

extension VideoProject {
    /// "about 12 s left"; nil while there is too little to tell from.
    nonisolated static func timeLeft(fraction: Double, elapsed: Double) -> String? {
        guard fraction >= 0.03, fraction < 1, elapsed >= 1 else { return nil }
        let s = elapsed * (1 - fraction) / fraction
        if s < 60 { return L("about \(max(1, Int(s.rounded(.up)))) s left", "noch etwa \(max(1, Int(s.rounded(.up)))) s") }
        return L("about \(Int((s / 60).rounded(.up))) min left", "noch etwa \(Int((s / 60).rounded(.up))) min")
    }

    typealias Built = (AVComposition, AVVideoComposition?, AVAudioMix?)
    var source: ExportSource { ExportSource(built: built, span: exportSpan, length: exportLength, said: SpeechText.single(shownSubtitles)) }

    static let rates: [Double] = [24, 25, 30, 50, 60]
    /// `metadata.fps`; nil is the rate of the first clip.
    var fps: Double? {
        get { ((doc["metadata"] as? [String: Any])?["fps"] as? NSNumber)?.doubleValue }
        set {
            guard newValue != fps else { return }
            edit { var m = doc["metadata"] as? [String: Any] ?? [:]; m["fps"] = newValue.map { Int($0) }; doc["metadata"] = m.isEmpty ? nil : m }
        }
    }
    /// One picture's time. `first` is the first clip's rate, 0 without a video; what is no usable rate becomes 30.
    nonisolated static func frameDuration(_ doc: [String: Any], first: Float) -> CMTime {
        let set = ((doc["metadata"] as? [String: Any])?["fps"] as? NSNumber)?.doubleValue ?? 0
        let rate = set > 0 ? set : first >= 10 ? min(Double(first), 60) : 30
        return CMTime(seconds: 1 / rate, preferredTimescale: 30_000)   // 29.97 comes out as 1001/30000
    }

    /// This cut in another frame, on its own, so the open one stays as it is.
    func copy(frame: String) -> VideoProject {
        let c = VideoProject(path: url.path)   // reads the manifests the sources may need
        c.doc = doc; c.cuts = cuts; c.musicVolume = musicVolume
        var m = c.doc["metadata"] as? [String: Any] ?? [:]; m["resolution"] = frame; c.doc["metadata"] = m
        c.overlaySizes = overlaySizes
        if let new = Self.frame(c.doc) { c.moveOverlays(from: Self.frame(doc) ?? firstClipFrame ?? overlayFrame, to: new) }
        return c
    }

    private func session(_ q: VideoQuality, _ src: ExportSource, subtitled: Bool = true) -> AVAssetExportSession? {
        guard let (comp, vc, am) = src.built, let s = AVAssetExportSession(asset: comp, presetName: q.preset) else { return nil }
        s.videoComposition = subtitled ? withSubtitles(vc, src.said) : vc; s.audioMix = am
        limit(s, src)
        return s
    }

    private func limit(_ s: AVAssetExportSession, _ src: ExportSource) {
        guard let r = src.span else { return }
        s.timeRange = CMTimeRange(start: CMTime(seconds: r.lowerBound, preferredTimescale: 600), end: CMTime(seconds: r.upperBound, preferredTimescale: 600))
    }

    /// What the system expects at most; a calm picture, a screen recording for one, comes out far smaller.
    func mostBytes(_ q: VideoQuality) async -> Int64? {
        let s = session(q, source, subtitled: false); s?.outputFileType = .mp4
        guard let n = try? await s?.estimatedOutputFileLengthInBytes, n > 0 else { return nil }
        return n
    }

    /// Asks where to (and for a video in which quality), then exports; for a place, in its frame and quality.
    func export(_ kind: ExportKind = .video, for place: VideoPlace? = nil) {
        let at = playhead
        if kind == .gif, GIFPlan.times(exportLength) == nil { note = GIFPlan.tooLong; return }
        let p = NSSavePanel()
        p.allowedContentTypes = [kind.type]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + (place?.suffix ?? kind.suffix)
        if let n = place?.note(exportLength) { p.message = n }
        let options = kind == .video && place == nil, ranged = kind != .picture && span != nil
        if options || ranged {
            p.accessoryView = NSHostingView(rootView: VStack(spacing: 0) {
                if ranged { RangeNote(p: self) }
                if options { ExportOptions(project: self) }
            })
        }
        // A sheet, not runModal: that one holds the main thread, and the size never arrives.
        Task {
            let answer = if let w = window { await p.beginSheetModal(for: w) } else { await p.begin() }
            if answer == .OK, let out = p.url { start(kind, [(out, place?.frame)], at: at, place?.quality) }
        }
    }
    /// One file after another; a frame other than nil is made from a copy of the cut.
    func start(_ kind: ExportKind, _ items: [(out: URL, frame: String?)], at: Double, _ quality: VideoQuality? = nil) {
        // Never over a clip, the music or a narration the cut is made of: they are read while it is written.
        // Every file the cut names, the pictures behind people and on cards included.
        var named: [String] = []
        _ = Self.mapRefs(whole) { named.append($0); return $0 }
        let used = named.compactMap { resolve($0)?.resolvingSymlinksInPath().path }
        if let bad = items.first(where: { used.contains($0.out.resolvingSymlinksInPath().path) })?.out {
            note = L("\(bad.lastPathComponent) is part of this cut. Pick another name.", "\(bad.lastPathComponent) gehört zu diesem Schnitt. Bitte einen anderen Namen wählen."); return
        }
        let q = quality ?? VideoQuality(rawValue: UserDefaults.standard.string(forKey: VideoQuality.key) ?? "") ?? .best
        // Taken now: the cut may change while this runs.
        let src = source, jobs = items.map { (out: $0.out, copy: $0.frame.map(copy)) }
        let work: @MainActor (Bool) async -> Void = { [self] cancelled in
            var end = cancelled ? ExportEnd.cancelled : .done
            var srtFailed: [String] = []
            for (i, job) in jobs.enumerated() where end == .done {
                exportPart = (i, jobs.count)
                var s = src
                if let c = job.copy { await c.rebuild(); s = ExportSource(built: c.built, span: src.span, length: src.length, said: src.said) }
                if Task.isCancelled { end = .cancelled; break }   // a rebuild that was cancelled has built nothing
                end = switch kind {
                case .video: await write(to: job.out, q, s)
                case .sound: await writeSound(to: job.out, s)
                case .picture: await writePicture(to: job.out, at: at, s)
                case .gif: await writeGIF(to: job.out, s)
                }
                if kind == .video, end == .done { if let why = writeSubtitleFile(beside: job.out, s) { srtFailed.append(why) } }
            }
            exportTask = nil; progress = nil; exportPart = (0, 1)
            finished(end, items.map(\.out))
            if end == .done, !srtFailed.isEmpty { note += " " + srtFailed.joined(separator: " ") }
        }
        note = ""
        // One picture is done at once; everything else takes its turn.
        exportTask = kind == .picture ? Task { await work(false) } : ExportQueue.shared.add(items[0].out.lastPathComponent, work)
    }
    /// Asks for one name and which formats, then writes a file for each.
    func exportFormats() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.mpeg4Movie]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".mp4"
        p.message = L("One file for each format, with the format added to the name.", "Eine Datei je Format, mit dem Format am Namen.")
        let ranged = span != nil
        p.accessoryView = NSHostingView(rootView: VStack(spacing: 0) {
            if ranged { RangeNote(p: self) }
            ShapeOptions(project: self)
        })
        Task {
            let answer = if let w = window { await p.beginSheetModal(for: w) } else { await p.begin() }
            guard answer == .OK, let base = p.url else { return }
            let shapes = CutShape.allCases.filter { UserDefaults.standard.object(forKey: $0.key) as? Bool ?? true }
            if shapes.isEmpty { note = L("No format was chosen.", "Kein Format gewählt.") }
            else { start(.video, CutShape.files(base, shapes), at: 0) }
        }
    }

    /// The share of the whole when file `done` of `of` is at `f`.
    nonisolated static func combined(_ f: Double, done: Int, of: Int) -> Double { (Double(done) + f) / Double(max(1, of)) }
    private func report(_ f: Double) { progress = Self.combined(f, done: exportPart.done, of: exportPart.of) }

    private func finished(_ end: ExportEnd, _ all: [URL]) {
        let out = all[all.count - 1], names = all.map(\.lastPathComponent).joined(separator: ", ")
        switch end {
        case .cancelled: note = L("Export cancelled.", "Export abgebrochen.")
        case .done:
            note = L("Exported: ", "Exportiert: ") + names
            exported = all
            // Finder comes to the front only when the person is still here; an export without a window was asked for elsewhere.
            if window != nil, NSApp.isActive { NSWorkspace.shared.activateFileViewerSelecting(all) }
            else if Bundle.main.bundleIdentifier != nil { Notify.remind(L("Export is ready", "Export ist fertig"), out.lastPathComponent, id: "video-export") }
        case .failed(let why):
            note = L("Export failed: ", "Export fehlgeschlagen: ") + why
            if Bundle.main.bundleIdentifier != nil, window == nil || !NSApp.isActive { Notify.remind(L("Video export failed", "Video-Export fehlgeschlagen"), out.lastPathComponent, id: "video-export", failed: true) }
        }
    }

    private var noQuality: ExportEnd { .failed(L("This Mac cannot write this quality.", "Dieser Mac kann diese Qualität nicht schreiben.")) }
    private var noPicture: ExportEnd { .failed(L("This cut has no picture.", "Dieser Schnitt hat kein Bild.")) }

    /// Writes the current cut to `out`.
    func write(to out: URL, _ q: VideoQuality, _ src: ExportSource? = nil) async -> ExportEnd {
        guard let s = session(q, src ?? source) else { return noQuality }
        return await replacing(out) { try await self.run(s, to: $0, as: .mp4) }
    }

    func writeSound(to out: URL, _ src: ExportSource? = nil) async -> ExportEnd {
        let src = src ?? source
        guard let (comp, _, am) = src.built, !comp.tracks(withMediaType: .audio).isEmpty else { return .failed(L("This cut has no sound.", "Dieser Schnitt hat keinen Ton.")) }
        guard let s = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else { return noQuality }
        s.audioMix = am
        limit(s, src)
        return await replacing(out) { try await self.run(s, to: $0, as: .m4a) }
    }

    /// The cut's pictures, framed as the preview shows them.
    private func pictures(_ side: Double?, _ made: Built?) -> AVAssetImageGenerator? {
        guard let (comp, vc, _) = made, let vc else { return nil }
        let g = AVAssetImageGenerator(asset: comp)
        g.videoComposition = vc
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        if let side { g.maximumSize = CGSize(width: side, height: side) }
        return g
    }

    func writePicture(to out: URL, at: Double, _ src: ExportSource? = nil) async -> ExportEnd {
        let src = src ?? source
        guard let g = pictures(nil, src.built) else { return noPicture }
        // At the very end there is no picture any more.
        let second = min(max(0, at.isFinite ? at : 0), max(0, total - 0.05))
        return await replacing(out) { tmp in
            let img = try await g.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
            try Self.save([self.subtitled(img, at: second, src)], to: tmp, .png)
        }
    }

    func writeGIF(to out: URL, _ src: ExportSource? = nil) async -> ExportEnd {
        let src = src ?? source, from = src.span?.lowerBound ?? 0
        guard let g = pictures(GIFPlan.side, src.built) else { return noPicture }
        guard let times = GIFPlan.times(src.length) else { return .failed(GIFPlan.tooLong) }
        return await replacing(out) { tmp in
            var all: [CGImage] = []
            for (i, t) in times.enumerated() {
                try Task.checkCancellation()
                let img = try await g.image(at: CMTime(seconds: from + t, preferredTimescale: 600)).image
                all.append(self.subtitled(img, at: from + t, src))
                self.report(Double(i + 1) / Double(times.count))
            }
            try Self.save(all, to: tmp, .gif)
        }
    }

    private static func save(_ images: [CGImage], to u: URL, _ type: UTType) throws {
        let failed = CocoaError(.fileWriteUnknown)
        guard let d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, images.count, nil) else { throw failed }
        var frame: CFDictionary?
        if type == .gif {
            CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / GIFPlan.fps]] as CFDictionary
        }
        for i in images { CGImageDestinationAddImage(d, i, frame) }
        guard CGImageDestinationFinalize(d) else { throw failed }
    }

    private func run(_ s: AVAssetExportSession, to u: URL, as type: AVFileType) async throws {
        let watch = Task { for await state in s.states(updateInterval: 0.25) { if case .exporting(let p) = state, !Task.isCancelled { report(p.fractionCompleted) } } }
        defer { watch.cancel() }
        try await s.export(to: u, as: type)
    }

    /// Lets `make` write beside `out`; the file that was there stays until the new one is whole.
    private func replacing(_ out: URL, _ make: (URL) async throws -> Void) async -> ExportEnd {
        note = ""; report(0); if exportPart.done == 0 { exportStart = Date() }
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Video export")
        defer { if exportPart.done == exportPart.of - 1 { progress = nil }; ProcessInfo.processInfo.endActivity(awake) }
        do {
            // A folder of the system's on the same disk, so the last step is a rename; it clears what a crash leaves there.
            let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: out, create: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let tmp = dir.appendingPathComponent(out.lastPathComponent)
            try await make(tmp)
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: out.path) { _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp) }
            else { try FileManager.default.moveItem(at: tmp, to: out) }
            return .done
        } catch { return Task.isCancelled ? .cancelled : .failed([error.localizedDescription, (error as NSError).localizedFailureReason].compactMap { $0 }.joined(separator: ": ")) }
    }
}

/// The toolbar's Export menu.
struct ExportMenu: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        Menu(L("Export", "Exportieren")) {
            ForEach(ExportKind.allCases) { k in Button(k.title) { p.export(k) } }
            Button(L("Several formats …", "Mehrere Formate …")) { p.exportFormats() }
            LaterExportMenu(p: p)
            Menu(L("Video for", "Video für")) { ForEach(VideoPlace.allCases) { place in Button(place.name + " …") { p.export(for: place) } } }
            Divider()
            Picker(L("Frame rate", "Bildrate"), selection: Binding(get: { p.fps ?? 0 }, set: { p.fps = $0 == 0 ? nil : $0 })) {
                Text(L("Like the first clip", "Wie der erste Clip")).tag(0.0)
                ForEach(VideoProject.rates, id: \.self) { Text(verbatim: "\(Int($0)) fps").tag($0) }
                if let own = p.fps, !VideoProject.rates.contains(own) { Text(verbatim: "\(own.formatted()) fps").tag(own) }
            }.pickerStyle(.menu)
            if let s = p.span {
                Divider()
                Toggle(L("Only the range", "Nur den Bereich") + " (\(TimelineMath.label(s.lowerBound, digits: 1))–\(TimelineMath.label(s.upperBound, digits: 1)))", isOn: $p.range.only)
            }
        }
        .disabled(p.exportTask != nil || p.cuts.isEmpty || !p.ready)
    }
}

/// I and O also serve to loop a part: the save panel says when only that part goes into the file.
private struct RangeNote: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        if let s = p.span {
            VStack(spacing: 4) {
                Text(p.range.only ? L("Only the range \(TimelineMath.label(s.lowerBound, digits: 1))–\(TimelineMath.label(s.upperBound, digits: 1)) is exported.",
                                     "Nur der Bereich \(TimelineMath.label(s.lowerBound, digits: 1))–\(TimelineMath.label(s.upperBound, digits: 1)) wird exportiert.")
                                  : L("The whole video is exported.", "Das ganze Video wird exportiert."))
                Toggle(L("Whole video", "Ganzes Video"), isOn: Binding(get: { !p.range.only }, set: { p.range.only = !$0 }))
            }
            .font(.callout).padding(.top, 8)
        }
    }
}

/// Quality and the size to expect, in the save panel.
private struct ExportOptions: View {
    let project: VideoProject
    /// The size is of the cut as it is framed now; with other frames it says nothing.
    var sized = true
    @AppStorage(VideoQuality.key) private var quality = VideoQuality.best.rawValue
    @State private var most: [VideoQuality: Int64] = [:]

    var body: some View {
        HStack {
            Picker(L("Quality", "Qualität"), selection: $quality) { ForEach(VideoQuality.allCases) { Text($0.name).tag($0.rawValue) } }.fixedSize()
            if sized { Text(VideoQuality(rawValue: quality).flatMap { most[$0] }.map { L("up to ", "bis zu ") + $0.formatted(.byteCount(style: .file)) } ?? " ")
                .foregroundStyle(.secondary).monospacedDigit().frame(width: 130, alignment: .leading) }
            if !project.subtitleLines.isEmpty { SubtitleFileToggle() }
        }
        .padding(12)
        .task { if sized { for q in VideoQuality.allCases { most[q] = await project.mostBytes(q) } } }
    }
}

/// Which formats, and the quality, in the save panel.
private struct ShapeOptions: View {
    let project: VideoProject
    var body: some View {
        VStack {
            HStack { ForEach(CutShape.allCases) { ShapeToggle(shape: $0) } }
            ExportOptions(project: project, sized: false)
        }
        .padding(.top, 8)
    }
}
private struct ShapeToggle: View {
    let shape: CutShape
    @AppStorage private var on: Bool
    init(shape: CutShape) { self.shape = shape; _on = AppStorage(wrappedValue: true, shape.key) }
    var body: some View { Toggle(shape.name, isOn: $on) }
}

/// The bar under the editor while an export runs, and the way to the file after it.
struct ExportBar: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        ExportQueueList(ownRuns: p.progress != nil)
        ScheduledExportList()
        if let f = p.progress {
            HStack {
                ProgressView(value: min(1, max(0, f))).accessibilityLabel(L("Export", "Export"))
                Text([f.formatted(.percent.precision(.fractionLength(0))), VideoProject.timeLeft(fraction: f, elapsed: Date().timeIntervalSince(p.exportStart))].compactMap { $0 }.joined(separator: " · "))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
                Button(L("Cancel export", "Export abbrechen")) { p.exportTask?.cancel() }
            }
            .font(.callout).padding(8)
        } else if !p.note.isEmpty {
            HStack {
                Text(p.note).foregroundStyle(.secondary)
                if let u = p.exported.last {
                    Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting(p.exported) }.buttonStyle(.link)
                    Button(L("Play", "Abspielen")) { NSWorkspace.shared.open(u) }.buttonStyle(.link)
                    ShareLink(items: p.exported) { Text(L("Share", "Teilen")) }.buttonStyle(.link)
                }
                Spacer()
            }
            .font(.callout).padding(8)
        }
    }
}
