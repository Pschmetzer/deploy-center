// Deploy Center — the start page of the video editor (VideoEditor.swift): new cut, open, and the cuts there are.

import SwiftUI

/// The editor without a cut: start one, open one, or go on with a recent one.
struct VideoStartView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var recent = VideoProject.recent()

    private func show(_ path: String) { openWindow(id: "video", value: path); dismiss() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Video Editor", "Video-Editor")).font(.title2.bold())
            HStack {
                Button(L("New cut from videos …", "Neuer Schnitt aus Videos …")) { Task { if let path = await VideoProject.create() { show(path) } } }
                    .buttonStyle(.borderedProminent)
                Button(L("Open …", "Öffnen …")) { if let path = VideoProject.pick() { show(path) } }
            }
            Text(L("Recent cuts", "Zuletzt bearbeitet")).font(.headline)
            if recent.isEmpty {
                Text(L("None yet. Cuts that Claude makes with OpenMontage show up here once they were opened.", "Noch keine. Schnitte, die Claude mit OpenMontage macht, stehen hier, sobald sie einmal offen waren."))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(recent, id: \.self) { path in
                    Button { show(path) } label: { CutRow(path: path) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                            Button(L("Remove from the list", "Aus der Liste entfernen")) { VideoProject.forget(path); recent.removeAll { $0 == path } }
                        }
                }
            }
        }
        .padding(20).frame(minWidth: 520, minHeight: 360)
        .onAppear { recent = VideoProject.recent() }
    }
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
