// Deploy Center — what the editor window of the video editor (VideoEditor.swift) offers around the cut's files.

import AVFoundation
import SwiftUI

/// The sheets behind "Files".
enum VideoFilesSheet: String, Identifiable {
    case versions, unused
    var id: String { rawValue }
}

struct VideoFilesSheetView: View {
    let p: VideoProject
    let sheet: VideoFilesSheet
    let selected: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch sheet {
            case .versions: VideoVersions(p: p) { dismiss() }
            case .unused: VideoUnused(p: p, selected: selected)
            }
            HStack { Spacer(); Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16).frame(width: 460, height: 400)
    }
}

/// What lies in the cut's folder and is not in the cut.
private struct VideoUnused: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    @State private var all: [URL]?

    var body: some View {
        Text(L("Unused clips in this folder", "Ungenutzte Clips in diesem Ordner")).font(.title3.bold())
        if let all, !all.isEmpty {
            List(all, id: \.self) { u in
                HStack {
                    UnusedClipPicture(url: u)
                    Text(Demo.mask(u.lastPathComponent)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(L("Add", "Hinzufügen")) { Task { await p.add([u], after: selected); read() } }
                }
            }
        } else {
            Text(all == nil ? L("Looking …", "Suche …") : L("Every video and picture here is in the cut.", "Alle Videos und Bilder hier sind im Schnitt.")).foregroundStyle(.secondary)
            Spacer()
        }
        Color.clear.frame(height: 0).onAppear { read() }
    }

    private func read() {
        nonisolated(unsafe) let cut = p.whole
        let url = p.url
        Task { all = await Task.detached { VideoProject.unused(cut, at: url) }.value }
    }
}

/// A small picture and the length: camera files are all called much the same. No picture in demo mode.
private struct UnusedClipPicture: View {
    let url: URL
    @State private var picture: CGImage?
    @State private var length: Double?

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.15)
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() }
            }
            .frame(width: 56, height: 36).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
            Text(length.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
        }
        .task(id: url) {
            if !Demo.on { picture = await VideoProject.thumbnail(url, at: 0) }
            if !VideoProject.isStill(url), let d = try? await AVURLAsset(url: url).load(.duration), d.seconds.isFinite { length = d.seconds }
        }
    }
}

/// The states earlier saves replaced.
private struct VideoVersions: View {
    let p: VideoProject
    let done: () -> Void
    /// One state, read once in the background: its length and what the save that replaced it changed.
    struct Entry: Identifiable {
        let url: URL, replaced: Date?, length: Double?, changes: [CutChange]
        var id: URL { url }
    }
    @State private var all: [Entry] = []
    @State private var loaded = false

    var body: some View {
        Text(L("Earlier versions", "Frühere Stände")).font(.title3.bold())
        if !loaded {
            ProgressView().controlSize(.small)
        } else if all.isEmpty {
            Text(L("None yet. Every save keeps the state before it, at most 50.", "Noch keine. Jedes Sichern behält den Stand davor, höchstens 50.")).foregroundStyle(.secondary)
            Spacer()
        } else {
            List(all) { e in
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        Text(e.replaced.map { L("replaced ", "ersetzt am ") + uiDate($0, time: .standard) } ?? e.url.lastPathComponent)
                        if let n = e.length { Text(Duration.seconds(n).formatted(.time(pattern: .minuteSecond))).font(.caption).foregroundStyle(.secondary) }
                        if e.changes.isEmpty {
                            Text(L("Nothing changed in the cut itself", "Am Schnitt selbst nichts geändert")).font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(e.changes.prefix(3).enumerated()), id: \.offset) { _, c in Text(Demo.mask(c.line)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            if e.changes.count > 3 { Text(L("… and \(e.changes.count - 3) more", "… und \(e.changes.count - 3) weitere")).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    Spacer()
                    Button(L("Take back", "Zurückholen")) { if let o = VideoProject.read(e.url) { p.adopt(o); done() } }
                        .help(L("Shows this state; ⌘Z undoes it, Save keeps it", "Zeigt diesen Stand; ⌘Z macht es rückgängig, „Sichern“ behält ihn"))
                }
            }
        }
        Color.clear.frame(height: 0).task {
            let url = p.url
            all = await Task.detached { Self.load(url) }.value
            loaded = true
        }
    }

    /// Newest first. Each state is compared with the one that replaced it (the file itself for the newest).
    nonisolated static func load(_ url: URL) -> [Entry] {
        let urls = VideoProject.versions(of: url)
        let docs = urls.map { VideoProject.read($0) }
        let current = VideoProject.read(url)
        return urls.enumerated().map { i, u in
            let successor = i == 0 ? current : docs[i - 1]
            let changes = docs[i].flatMap { was in successor.map { CutDiff.changes(was, $0) } } ?? []
            let s = VideoProject.summary(u.path)
            return Entry(url: u, replaced: s?.date, length: s?.length, changes: changes)
        }
    }
}

extension VideoProject {
    func findMissing() {
        guard let folder = Self.pickFolder(L("Choose a folder that has the missing files", "Einen Ordner mit den fehlenden Dateien wählen")) else { return }
        Task {
            let found = await Task.detached { VideoProject.files(below: folder) }.value
            let n = relink(to: found)
            note = n == 0 ? L("Nothing with the same name is in that folder.", "In dem Ordner liegt nichts mit gleichem Namen.") : L("Linked again: \(n)", "Neu verknüpft: \(n)")
        }
    }
}

extension VideoProject {
    /// Copies the cut as it is now, with its files, into one folder.
    func collect() {
        guard let parent = Self.pickFolder(L("Where to put the collected copy", "Wohin die gesammelte Kopie soll")) else { return }
        let to = Self.freePlace(url.deletingLastPathComponent().lastPathComponent + " " + L("collected", "gesammelt"), in: parent)
        // The dictionary is not touched on this side again.
        nonisolated(unsafe) let cut = whole
        note = L("Copying …", "Kopiere …")
        Task {
            do {
                let from = url
                let missing = try await Task.detached { try VideoProject.collect(cut, at: from, into: to) }.value
                note = missing.isEmpty ? L("Collected.", "Gesammelt.") : L("Collected, but not found: ", "Gesammelt, aber nicht gefunden: ") + missing.map { Demo.mask(($0 as NSString).lastPathComponent) }.joined(separator: ", ")
                NSWorkspace.shared.activateFileViewerSelecting([to])
            } catch { note = error.localizedDescription }
        }
    }
}

/// "Files" in the editor's toolbar.
struct VideoFilesMenu: View {
    @ObservedObject var p: VideoProject
    @Binding var sheet: VideoFilesSheet?

    var body: some View {
        Menu(L("Files", "Dateien")) {
            Button(L("Reload", "Neu laden")) { p.reload() }
            Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
            Divider()
            Button(L("Find missing files …", "Fehlende Dateien suchen …")) { p.findMissing() }.disabled(p.missing.isEmpty)
            Button(L("Earlier versions …", "Frühere Stände …")) { sheet = .versions }
            Button(L("Unused clips …", "Ungenutzte Clips …")) { sheet = .unused }.disabled(!p.readable)
            Button(L("Collect into a folder …", "In einen Ordner sammeln …")) { p.collect() }.disabled(!p.readable)
            Button(L("Export FCPXML …", "FCPXML exportieren …")) { p.exportFCPXML() }.disabled(p.cuts.isEmpty)
        }
    }
}
