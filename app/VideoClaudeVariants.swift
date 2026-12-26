// Deploy Center — the variants beside a cut of the video editor (VideoEditor.swift): "edit_decisions-….json" next to
// "edit_decisions.json". Each is compared with the cut on screen, opened in a window of its own, or taken over.

import SwiftUI

extension VideoProject {
    /// The cuts beside this one that carry its name and a suffix, by name.
    func variants() -> [URL] {
        let stem = url.deletingPathExtension().lastPathComponent.lowercased() + "-"
        let folder = url.deletingLastPathComponent()
        return claudeFolderNames().sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .filter { $0.lowercased().hasPrefix(stem) && ($0 as NSString).pathExtension.lowercased() == "json" }
            .map { folder.appendingPathComponent($0) }
    }
}

struct VideoVariants: View {
    @ObservedObject var p: VideoProject
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var all: [URL] = []
    @State private var chosen: URL?

    var body: some View {
        let cut = chosen.flatMap(Self.read)
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Variants beside this cut", "Varianten neben diesem Schnitt")).font(.title3.bold())
            List(all, id: \.self, selection: $chosen) { u in
                HStack {
                    Text(Demo.mask(u.lastPathComponent)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let s = VideoProject.summary(u.path) {
                        // A clip suggestion also says where in the recording it lies.
                        if u.lastPathComponent.contains("-clip-") {
                            Text(L("from ", "ab ") + Duration.seconds(s.at).formatted(.time(pattern: .minuteSecond))).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(Duration.seconds(s.length).formatted(.time(pattern: .minuteSecond))).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if let cut {
                let changes = CutDiff.changes(p.whole, cut)
                if changes.isEmpty { Text(L("The same as the cut on screen.", "Gleich wie der Schnitt auf dem Bildschirm.")).foregroundStyle(.secondary) }
                else {
                    Text(L("From your cut to this one:", "Von deinem Schnitt zu diesem:")).bold()
                    CutChangeList(changes: changes)
                }
            }
            HStack {
                Button(L("Open", "Öffnen")) { if let chosen { openWindow(id: "video", value: chosen.path) } }.disabled(cut == nil)
                    .help(L("Shows this variant in a window of its own, to play it", "Zeigt diese Variante in einem eigenen Fenster, zum Ansehen"))
                Button(L("Take over", "Übernehmen")) { if let cut { p.takeOver(cut); dismiss() } }.disabled(cut == nil)
                    .help(L("Puts it in place of your cut; ⌘Z undoes it, Save keeps it", "Setzt sie an die Stelle deines Schnitts; ⌘Z macht es rückgängig, „Sichern“ behält sie"))
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 480, height: 440)
        .onAppear { all = p.variants(); chosen = all.first }
    }

    private static func read(_ u: URL) -> [String: Any]? { (try? Data(contentsOf: u)).flatMap(CutDiff.parse) }
}
