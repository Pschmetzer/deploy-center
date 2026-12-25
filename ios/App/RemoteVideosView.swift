// Deploy Center for iPhone — the video cuts of the Mac: export one there, watch it here in Files (docs/REMOTE.md, `video.export`).
import SwiftUI

struct RemoteVideosView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let cuts = box.videos {
                Section {
                    if cuts.isEmpty { Text(L("No cut was opened on the Mac yet.", "Am Mac wurde noch kein Schnitt geöffnet.")).foregroundStyle(.secondary) }
                    ForEach(cuts) { c in row(c) }
                } footer: {
                    Text(L("The Mac exports the cut as it was last saved. Its Deploy Center has to be open.", "Der Mac exportiert den Schnitt, wie er zuletzt gesichert wurde. Deploy Center muss dort offen sein."))
                }
                Section {
                    Button(L("Open Files", "Dateien öffnen")) { if let u = URL(string: "shareddocuments://") { openURL(u) } }
                } footer: {
                    Text(L("The videos are in iCloud Drive, folder “Deploy Center”. A new one can take a moment to arrive.", "Die Videos liegen in iCloud Drive im Ordner „Deploy Center“. Ein neues braucht manchmal einen Moment."))
                }
            } else {
                Text(L("Switch on “files” on the Mac: Settings → iPhone. Then its latest video cuts show here.", "Schalte am Mac „files“ ein: Einstellungen → iPhone. Dann stehen hier seine letzten Videoschnitte.")).font(.callout)
            }
            if let e = box.log.entries.first(where: { $0.verb == "video.export" }) { Section(L("Last request", "Letzter Auftrag")) { RemoteRow(entry: e) } }
            if let e = box.problem { Section { Text(e).foregroundStyle(Color.errorText) } }
        }
        .navigationTitle(L("Videos", "Videos"))
        .task { while !Task.isCancelled { box.refresh(); try? await Task.sleep(for: .seconds(3)) } }
        .refreshable { box.refresh() }
    }

    private func row(_ c: RemoteVideo) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name)
                if let s = state(c) { Text(s).font(.caption).foregroundStyle(c.state == "failed" ? .red : .secondary) }
            }
            Spacer()
            if c.state == "running" { ProgressView() }
            else {
                Button(L("Export", "Exportieren")) { Task { await box.send("video.export", ["cut": c.id], title: L("Export", "Export") + " " + c.name) } }
                    .buttonStyle(.bordered).accessibilityLabel(L("Export \(c.name)", "\(c.name) exportieren"))
            }
        }
    }
    private func state(_ c: RemoteVideo) -> String? {
        let note = c.note ?? ""
        switch c.state {
        case "running": return L("The Mac exports …", "Der Mac exportiert …")
        case "done": return L("Ready: ", "Fertig: ") + note
        case "failed": return note.isEmpty ? L("Failed", "Fehlgeschlagen") : note
        default: return nil
        }
    }
}
