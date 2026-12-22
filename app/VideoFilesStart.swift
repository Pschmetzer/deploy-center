// Deploy Center — the start page of the video editor (VideoEditor.swift): new cut, open, and the cuts there are.

import SwiftUI

/// The editor without a cut: start one, open one, or go on with a recent one.
struct VideoStartView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var recent = VideoProject.recent()
    @State private var found: [String] = []
    @State private var folders = UserDefaults.standard.stringArray(forKey: VideoProject.foldersKey) ?? []
    @State private var removed = 0
    /// The files of a new cut being read.
    @StateObject private var adding = AddJob()

    private var list: [String] { _ = removed; return VideoProject.listed(recent: recent, found: found, hidden: VideoProject.hidden) }

    private func show(_ path: String) { openWindow(id: "video", value: path); dismiss() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Video Editor", "Video-Editor")).font(.title2.bold())
            HStack {
                Button(L("New cut from videos …", "Neuer Schnitt aus Videos …")) { Task { if let path = await VideoProject.create(job: adding) { show(path) } } }
                    .buttonStyle(.borderedProminent).disabled(adding.progress != nil)
                Menu(L("From a template", "Aus Vorlage")) {
                    ForEach(VideoTemplate.allCases) { t in Button(t.name + " …") { Task { if let path = await VideoProject.create(t, job: adding) { show(path) } } } }
                }
                .fixedSize().disabled(adding.progress != nil)
                .help(L("Clips are ordered by name: intro, hook or start first; outro, end or cta last", "Clips werden nach Namen geordnet: intro, hook oder start vorn; outro, end oder cta hinten"))
                VideoMakeMenu(show: show)
                Button(L("Open …", "Öffnen …")) { if let path = VideoProject.pick() { show(path) } }
                Spacer()
                folderMenu
            }
            Text(L("Recent cuts", "Zuletzt bearbeitet")).font(.headline)
            if list.isEmpty {
                Text(L("None yet. Cuts that Claude makes with OpenMontage show up here once they were opened.", "Noch keine. Schnitte, die Claude mit OpenMontage macht, stehen hier, sobald sie einmal offen waren."))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(list, id: \.self) { path in
                    Button { show(path) } label: { CutRow(path: path) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                            Button(L("Remove from the list", "Aus der Liste entfernen")) { VideoProject.forget(path); recent.removeAll { $0 == path }; removed += 1 }
                        }
                }
            }
        }
        .padding(20).frame(minWidth: 520, minHeight: 360)
        .modifier(AddProgress(job: adding))
        .onDisappear { adding.cancel() }
        .onAppear { recent = VideoProject.recent() }
        .task(id: folders) {
            let folders = folders
            found = await Task.detached { folders.flatMap { VideoProject.cuts(below: $0) } }.value
        }
    }

    private var folderMenu: some View {
        Menu(L("Folders", "Ordner")) {
            Button(L("Look in a folder …", "In einem Ordner suchen …")) {
                if let f = VideoProject.pickFolder(L("Cuts in this folder and below it show up on the start page", "Schnitte in diesem Ordner und darunter erscheinen auf der Startseite")) {
                    keep(folders.filter { $0 != f.path } + [f.path])
                }
            }
            ForEach(folders, id: \.self) { f in
                Button(L("Stop looking in ", "Nicht mehr suchen in ") + Demo.mask((f as NSString).lastPathComponent)) { keep(folders.filter { $0 != f }) }
            }
        }
        .fixedSize()
    }
    private func keep(_ new: [String]) { UserDefaults.standard.set(new, forKey: VideoProject.foldersKey); folders = new }
}

/// One cut: a picture of its first clip, its folder, length and the day it was last saved.
private struct CutRow: View {
    let path: String
    @State private var summary: VideoProject.CutSummary?
    @State private var picture: CGImage?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.secondary.opacity(0.15)
                // Demo mode shows no footage.
                if let picture, !Demo.on { Image(decorative: picture, scale: 1).resizable().scaledToFill() }
                else { Image(systemName: "film").foregroundStyle(.secondary) }
            }
            .frame(width: 80, height: 45).clipShape(RoundedRectangle(cornerRadius: 4)).accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text(Demo.mask(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent)).bold()
                Text(Demo.on ? "…" : (path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let s = summary {
                VStack(alignment: .trailing) {
                    Text(Duration.seconds(s.length).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                    if let d = s.date { Text(d.formatted(date: .abbreviated, time: .omitted)) }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .task(id: path) {
            let path = path
            summary = await Task.detached { VideoProject.summary(path) }.value
            if let s = summary, let u = s.first { picture = await VideoProject.thumbnail(u, at: s.at) }
        }
    }
}

extension VideoProject {
    static func pickFolder(_ message: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.message = message
        return p.runModal() == .OK ? p.url : nil
    }
}
