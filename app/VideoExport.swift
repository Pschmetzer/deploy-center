// Deploy Center — the export of the video editor (VideoEditor.swift): quality with the size to expect in the save
// panel, progress with the time left, cancel, and a notification when the app is not in front.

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

    private func session(_ q: VideoQuality, subtitled: Bool = true) -> AVAssetExportSession? {
        guard let (comp, vc, am) = built, let s = AVAssetExportSession(asset: comp, presetName: q.preset) else { return nil }
        s.videoComposition = subtitled ? withSubtitles(vc) : vc; s.audioMix = am; s.outputFileType = .mp4
        return s
    }

    /// What the system expects at most; a calm picture, a screen recording for one, comes out far smaller.
    func mostBytes(_ q: VideoQuality) async -> Int64? {
        guard let n = try? await session(q, subtitled: false)?.estimatedOutputFileLengthInBytes, n > 0 else { return nil }
        return n
    }

    /// Asks where to and in which quality, then exports.
    func export() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.mpeg4Movie]
        p.directoryURL = url.deletingLastPathComponent()
        p.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + "-edit.mp4"
        p.accessoryView = NSHostingView(rootView: ExportOptions(project: self))
        // A sheet, not runModal: that one holds the main thread, and the size never arrives.
        Task {
            let answer = if let w = window { await p.beginSheetModal(for: w) } else { await p.begin() }
            if answer == .OK, let out = p.url { start(out) }
        }
    }
    private func start(_ out: URL) {
        // Never over a clip or the music the cut is made of: they are read while it is written.
        let used = (cuts.map(\.source) + [music?["asset_id"] as? String ?? ""]).compactMap { resolve($0)?.resolvingSymlinksInPath().path }
        guard !used.contains(out.resolvingSymlinksInPath().path) else {
            note = L("\(out.lastPathComponent) is part of this cut. Pick another name.", "\(out.lastPathComponent) gehört zu diesem Schnitt. Bitte einen anderen Namen wählen."); return
        }
        let q = VideoQuality(rawValue: UserDefaults.standard.string(forKey: VideoQuality.key) ?? "") ?? .best
        exportTask = Task {
            let end = await write(to: out, q)
            exportTask = nil
            switch end {
            case .cancelled: note = L("Export cancelled.", "Export abgebrochen.")
            case .done:
                note = L("Exported: ", "Exportiert: ") + out.lastPathComponent
                exported = out
                writeSubtitleFile(beside: out)
                // Finder comes to the front only when the person is still here.
                if NSApp.isActive { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                else { Notify.remind(L("Video is ready", "Video ist fertig"), out.lastPathComponent, id: "video-export") }
            case .failed(let why):
                note = L("Export failed: ", "Export fehlgeschlagen: ") + why
                if !NSApp.isActive { Notify.remind(L("Video export failed", "Video-Export fehlgeschlagen"), out.lastPathComponent, id: "video-export") }
            }
        }
    }

    /// Writes the current cut to `out`. The file that was there stays until the new one is whole.
    func write(to out: URL, _ q: VideoQuality) async -> ExportEnd {
        guard let s = session(q) else { return .failed(L("This Mac cannot write this quality.", "Dieser Mac kann diese Qualität nicht schreiben.")) }
        note = ""; exported = nil; progress = 0; exportStart = Date()
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Video export")
        let watch = Task { for await state in s.states(updateInterval: 0.25) { if case .exporting(let p) = state, !Task.isCancelled { progress = p.fractionCompleted } } }
        defer { watch.cancel(); progress = nil; ProcessInfo.processInfo.endActivity(awake) }
        do {
            // A folder of the system's on the same disk, so the last step is a rename; it clears what a crash leaves there.
            let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: out, create: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let tmp = dir.appendingPathComponent(out.lastPathComponent)
            try await s.export(to: tmp, as: .mp4)
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath: out.path) { _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp) }
            else { try FileManager.default.moveItem(at: tmp, to: out) }
            return .done
        } catch { return Task.isCancelled ? .cancelled : .failed([error.localizedDescription, (error as NSError).localizedFailureReason].compactMap { $0 }.joined(separator: ": ")) }
    }
}

/// Quality and the size to expect, in the save panel.
private struct ExportOptions: View {
    let project: VideoProject
    @AppStorage(VideoQuality.key) private var quality = VideoQuality.best.rawValue
    @State private var most: [VideoQuality: Int64] = [:]

    var body: some View {
        HStack {
            Picker(L("Quality", "Qualität"), selection: $quality) { ForEach(VideoQuality.allCases) { Text($0.name).tag($0.rawValue) } }.fixedSize()
            Text(VideoQuality(rawValue: quality).flatMap { most[$0] }.map { L("up to ", "bis zu ") + $0.formatted(.byteCount(style: .file)) } ?? " ")
                .foregroundStyle(.secondary).monospacedDigit().frame(width: 130, alignment: .leading)
            if !project.subtitleLines.isEmpty { SubtitleFileToggle() }
        }
        .padding(12)
        .task { for q in VideoQuality.allCases { most[q] = await project.mostBytes(q) } }
    }
}

/// The bar under the editor while an export runs, and the way to the file after it.
struct ExportBar: View {
    @ObservedObject var p: VideoProject
    var body: some View {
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
                if let u = p.exported { Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([u]) }.buttonStyle(.link) }
                Spacer()
            }
            .font(.callout).padding(8)
        }
    }
}
