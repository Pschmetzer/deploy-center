// Deploy Center — the export of the video editor (VideoEditor.swift): the Export menu, quality with the size to expect in
// the save panel, progress with the time left, cancel, and a notification when the app is not in front. Sound, picture
// and GIF are written in VideoExportKinds.swift, the rules without AVFoundation are in VideoExportPlan.swift.

import SwiftUI
import AVFoundation
import Combine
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

    private func session(_ q: VideoQuality) -> AVAssetExportSession? {
        guard let (comp, vc, am) = built, let s = AVAssetExportSession(asset: comp, presetName: q.preset) else { return nil }
        s.videoComposition = vc; s.audioMix = am; s.outputFileType = .mp4
        limit(s)
        return s
    }

    /// Keeps a session to the range, when the export is limited to one.
    func limit(_ s: AVAssetExportSession) {
        guard range.limitsExport, let m = range.marked(total: total) else { return }
        s.timeRange = CMTimeRange(start: CMTime(seconds: m.start, preferredTimescale: 600), end: CMTime(seconds: m.end, preferredTimescale: 600))
    }

    /// What the system expects at most; a calm picture, a screen recording for one, comes out far smaller.
    func mostBytes(_ q: VideoQuality) async -> Int64? {
        guard let n = try? await session(q)?.estimatedOutputFileLengthInBytes, n > 0 else { return nil }
        return n
    }

    /// Asks where to (for a video also in which quality), then exports.
    func export(_ kind: ExportKind = .video) {
        if kind != .picture, range.exported(total: total) == nil {
            note = L("The range is behind the end of the cut. Clear it or set it again.", "Der Bereich liegt hinter dem Ende des Schnitts. Bitte löschen oder neu setzen."); return
        }
        if kind == .gif, let m = range.exported(total: total), let why = GifPlan.problem(seconds: m.end - m.start) { note = why; return }
        if kind == .sound, !hasSound { note = L("This cut has no sound.", "Dieser Schnitt hat keinen Ton."); return }
        // The picture that is on screen now, not when the panel is closed.
        let moment = clock.now
        if kind == .picture { player.pause() }
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: kind.ext) ?? .data]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = kind.fileName(url.deletingPathExtension().lastPathComponent)
        let choice = ExportChoice()
        if kind == .video {
            let options = NSHostingView(rootView: ExportOptions(project: self, choice: choice))
            options.frame.size = options.fittingSize
            p.accessoryView = options
        }
        // A sheet, not runModal: that one holds the main thread, and the size never arrives.
        Task {
            let answer = if let w = window { await p.beginSheetModal(for: w) } else { await p.begin() }
            if answer == .OK, let out = p.url { start(kind, out, choice, at: moment) }
        }
    }
    /// The files to write for what was chosen; nil when one of them must not be written.
    private func outputs(_ kind: ExportKind, _ out: URL, _ choice: ExportChoice) -> [(format: ExportFormat, file: URL)]? {
        let formats = kind == .video ? ExportFormat.allCases.filter(choice.formats.contains) : []
        let all = ExportFiles.videos(out, formats)
        // Never over a clip or the music the cut is made of: they are read while it is written.
        let used = (cuts.map(\.source) + [music?["asset_id"] as? String ?? ""]).compactMap { resolve($0)?.resolvingSymlinksInPath().path }
        if let hit = all.first(where: { used.contains($0.file.resolvingSymlinksInPath().path) })?.file {
            note = L("\(hit.lastPathComponent) is part of this cut. Pick another name.", "\(hit.lastPathComponent) gehört zu diesem Schnitt. Bitte einen anderen Namen wählen."); return nil
        }
        // The save panel asked about the chosen name only, not about the ones made from it.
        let there = all.map(\.file).filter { $0 != out && FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
        if !there.isEmpty {
            let a = NSAlert()
            a.messageText = L("Replace these files?", "Diese Dateien ersetzen?")
            a.informativeText = there.joined(separator: ", ")
            a.addButton(withTitle: L("Cancel", "Abbrechen")); a.addButton(withTitle: L("Replace", "Ersetzen"))
            guard a.runModal() == .alertSecondButtonReturn else { return nil }
        }
        return all
    }
    private func start(_ kind: ExportKind, _ out: URL, _ choice: ExportChoice, at moment: Double) {
        guard let files = outputs(kind, out, choice) else { return }
        let targets = files.map(\.file)
        guard !VideoExportQueue.shared.writes(targets) else {
            note = L("An export to this file is already waiting.", "Ein Export in diese Datei wartet bereits."); return
        }
        // A picture is there at once: it does not queue.
        if kind == .picture {
            Task { Self.report(await writePicture(to: out, at: moment), targets, to: self) }
            return
        }
        let q = choice.quality
        // A preset's quality is not the person's own choice for next time.
        if kind == .video, choice.preset == .free { UserDefaults.standard.set(q.rawValue, forKey: VideoQuality.key) }
        VideoExportQueue.shared.add(VideoExportJob(files: targets, origin: self) { copy -> ExportEnd in
            if kind == .video { return await copy.writeVideos(files, q) }
            await copy.rebuild()
            if Task.isCancelled { return .cancelled }
            return kind == .sound ? await copy.writeSound(to: out) : await copy.writeGif(to: out)
        })
    }

    /// Says how an export ended: in the editor that asked, if it is still open, and as a notification.
    static func report(_ end: ExportEnd, _ files: [URL], to p: VideoProject?) {
        let names = files.map(\.lastPathComponent).joined(separator: ", ")
        switch end {
        case .cancelled: p?.note = L("Export cancelled.", "Export abgebrochen.")
        case .done:
            p?.note = L("Exported: ", "Exportiert: ") + names
            p?.exported = files
            // Finder comes to the front only when the person is still here.
            if NSApp.isActive { NSWorkspace.shared.activateFileViewerSelecting(files) }
            else { Notify.remind(L("Export is ready", "Export ist fertig"), names, id: "video-export") }
        case .failed(let why):
            p?.note = L("Export failed: ", "Export fehlgeschlagen: ") + why
            if !NSApp.isActive || p == nil { Notify.remind(L("Video export failed", "Video-Export fehlgeschlagen"), names, id: "video-export") }
        }
    }

    /// The cut built for each of `outputs` and written one after another, with one progress over all.
    func writeVideos(_ outputs: [(format: ExportFormat, file: URL)], _ q: VideoQuality) async -> ExportEnd {
        note = ""; exported = []; progress = 0; exportStart = Date()
        defer { progress = nil }
        for (i, o) in outputs.enumerated() {
            let copy = frozen(resolution: o.format.resolution)
            await copy.rebuild()
            if Task.isCancelled { return .cancelled }
            let watch = copy.$progress.sink { [weak self] f in if let f { self?.progress = (Double(i) + f) / Double(outputs.count) } }
            defer { watch.cancel() }
            let end = await copy.write(to: o.file, q)
            if end != .done { return end }
        }
        return .done
    }

    /// Writes the current cut to `out`. The file that was there stays until the new one is whole.
    func write(to out: URL, _ q: VideoQuality) async -> ExportEnd {
        guard let s = session(q) else { return .failed(L("This Mac cannot write this quality.", "Dieser Mac kann diese Qualität nicht schreiben.")) }
        return await run(s, to: out, as: .mp4)
    }

    /// Runs an export session with its progress.
    func run(_ s: AVAssetExportSession, to out: URL, as type: AVFileType) async -> ExportEnd {
        await staged(out) { tmp in
            let watch = Task { for await state in s.states(updateInterval: 0.25) { if case .exporting(let p) = state, !Task.isCancelled { self.progress = p.fractionCompleted } } }
            defer { watch.cancel() }
            try await s.export(to: tmp, as: type)
        }
    }

    /// What every export shares: progress, the Mac kept awake, and `work` writing beside `out`, which only a whole file replaces.
    func staged(_ out: URL, _ work: (URL) async throws -> Void) async -> ExportEnd {
        note = ""; exported = []; progress = 0; exportStart = Date()
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Video export")
        defer { progress = nil; ProcessInfo.processInfo.endActivity(awake) }
        do {
            // A folder of the system's on the same disk, so the last step is a rename; it clears what a crash leaves there.
            let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: out, create: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let tmp = dir.appendingPathComponent(out.lastPathComponent)
            try Task.checkCancellation()
            try await work(tmp)
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: out.path) { _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp) }
            else { try FileManager.default.moveItem(at: tmp, to: out) }
            return .done
        } catch { return Task.isCancelled ? .cancelled : .failed([error.localizedDescription, (error as NSError).localizedFailureReason].compactMap { $0 }.joined(separator: ": ")) }
    }
}

/// The toolbar's "Export".
struct ExportMenu: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        Menu(L("Export", "Exportieren")) {
            ForEach(ExportKind.allCases, id: \.self) { kind in Button(kind.menuName) { p.export(kind) }.disabled(!p.ready) }
            Divider()
            Picker(L("Frame rate", "Bildrate"), selection: Binding(get: { p.frameRate ?? 0 }, set: { p.frameRate = $0 == 0 ? nil : $0 })) {
                Text(L("Like the first clip", "Wie der erste Clip")).tag(0.0)
                ForEach(FrameRate.choices, id: \.self) { Text(L("\(Int($0)) fps", "\(Int($0)) fps")).tag($0) }
                if let r = p.frameRate, !FrameRate.choices.contains(r) { Text(L("\(r.formatted()) fps", "\(r.formatted()) fps")).tag(r) }
            }
            Button(L("Range starts here (I)", "Bereich beginnt hier (I)")) { p.mark(start: true) }
            Button(L("Range ends here (O)", "Bereich endet hier (O)")) { p.mark(start: false) }
        }
        .disabled(p.cuts.isEmpty)
    }
}

/// The bar under the editor: the exports that run or wait, and the way to the file after one.
struct ExportBar: View {
    @ObservedObject var p: VideoProject
    var body: some View {
        ExportQueueView()
        if !p.note.isEmpty {
            HStack {
                Text(p.note).foregroundStyle(.secondary).lineLimit(2)
                if let first = p.exported.first {
                    Button(first.pathExtension.lowercased() == ExportKind.picture.ext ? L("Open", "Öffnen") : L("Play", "Abspielen")) { NSWorkspace.shared.open(first) }.buttonStyle(.link)
                    Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting(p.exported) }.buttonStyle(.link)
                    // The system's share menu: AirDrop to a phone, Mail, Messages.
                    ShareLink(items: p.exported) { Text(L("Share …", "Teilen …")) }.buttonStyle(.link)
                }
                Spacer()
            }
            .font(.callout).padding(8)
        }
    }
}
