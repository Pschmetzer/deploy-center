import SwiftUI
import AppKit

/// The plan of a `deploys disk clear <id> --json` that is only listed (lib/diskjunk.sh): iPhone and iPad backups, local
/// AI models. Nothing goes from here without a click and a question.
struct DiskListPlan: Decodable {
    struct Item: Decodable, Identifiable {
        let id: String
        let kb: Int
        let name: String
        let device: String?
        let date: String?
        let model: String?
        let tool: String?
        let remove: String?
        var sizeUnknown: Bool? = nil
        var sizeText: String { sizeUnknown == true ? DiskText.unknown : DiskText.gb(kb) }
    }
    let kb: Int
    let items: [Item]
}

/// The list behind "Show …" in the disk section: backups with device and date and Android virtual devices, each moved
/// to the Trash after a question of its own; AI models with the command of their tool to remove one (copied, never run).
@MainActor
struct DiskListSheet: View {
    @ObservedObject var disk = DiskModel.shared
    let id: String
    @Binding var shown: Bool
    @State private var plan: DiskListPlan?
    @State private var error: String?
    @State private var toTrash: DiskListPlan.Item?
    @State private var working = false

    private var isBackups: Bool { id == "ios-backups" }
    private var isAVDs: Bool { id == "android-avds" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DiskText.name(id)).font(.title3.bold())
            Text(isBackups
                 ? L("A backup is often the only copy of a device's data. Delete one only when the device is backed up elsewhere (iCloud) or gone. It goes to the Trash.",
                     "Ein Backup ist oft die einzige Kopie der Daten eines Geräts. Lösche eins nur, wenn das Gerät anderswo gesichert ist (iCloud) oder nicht mehr da ist. Es kommt in den Papierkorb.")
                 : isAVDs
                 ? L("A virtual device holds the apps and data installed on it. Delete one only when you do not need them any more. It goes to the Trash.",
                     "Ein virtuelles Gerät enthält die darauf installierten Apps und Daten. Lösche eins nur, wenn du sie nicht mehr brauchst. Es kommt in den Papierkorb.")
                 : L("Deploy Center does not delete models. Remove one with the command of its tool (copied with the button), or in the app.",
                     "Deploy Center löscht keine Modelle. Entferne eins mit dem Befehl seines Tools (der Knopf kopiert ihn) oder in der App."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = error { Text(Demo.fileError(e)).foregroundStyle(Color.dangerText).font(.callout) }
            if let p = plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(p.items.sorted { $0.kb > $1.kb }) { i in row(i) }
                    }
                }
                .frame(maxHeight: 360)
                Divider()
                HStack { Text(L("Together", "Zusammen")).bold(); Spacer(); Text(DiskText.gb(p.kb)).bold().monospacedDigit() }
            } else if error == nil {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            HStack {
                Spacer()
                Button(L("Done", "Fertig")) { shown = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560)
        .task { await load() }
        .alert(isAVDs ? L("Move this virtual device to the Trash?", "Dieses virtuelle Gerät in den Papierkorb legen?")
                      : L("Move this backup to the Trash?", "Dieses Backup in den Papierkorb legen?"),
               isPresented: Binding(get: { toTrash != nil }, set: { if !$0 { toTrash = nil } }), presenting: toTrash) { i in
            Button(L("Move to the Trash (\(i.sizeText))", "In den Papierkorb (\(i.sizeText))"), role: .destructive) { Task { await trash(i) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { i in
            Text(isAVDs
                 ? L("\(Demo.file(i.name)). Its apps and data go with it. Emptying the Trash deletes it for good.",
                     "\(Demo.file(i.name)). Seine Apps und Daten gehen mit. Den Papierkorb zu leeren, löscht es endgültig.")
                 : L("\(Demo.file(i.name)). Only if this device is backed up elsewhere or not used any more. Emptying the Trash deletes it for good.",
                     "\(Demo.file(i.name)). Nur, wenn dieses Gerät anderswo gesichert ist oder nicht mehr genutzt wird. Den Papierkorb zu leeren, löscht es endgültig."))
        }
    }

    @ViewBuilder private func row(_ i: DiskListPlan.Item) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(isBackups ? (i.device.flatMap { $0.isEmpty ? nil : Demo.mask($0) } ?? L("Unknown device", "Unbekanntes Gerät")) : Demo.file(i.name))
                Text(isBackups ? [i.model ?? "", i.date.map(Self.day) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") : Demo.text(i.remove ?? "", words: [i.name]))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Text(i.sizeText).monospacedDigit()
            if isBackups || isAVDs {
                Button(L("To the Trash …", "In den Papierkorb …"), role: .destructive) { toTrash = i }
                    .controlSize(.small).disabled(working)
                    .accessibilityLabel(isAVDs ? L("Move the virtual device \(Demo.file(i.name)) to the Trash", "Virtuelles Gerät \(Demo.file(i.name)) in den Papierkorb legen")
                                               : L("Move the backup of \(Demo.file(i.name)) to the Trash", "Backup von \(Demo.file(i.name)) in den Papierkorb legen"))
            } else if let cmd = i.remove, !cmd.isEmpty {
                Button { Pasteboard.copy(cmd) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help(L("Copy", "Kopieren"))
                    .accessibilityLabel(L("Copy the command for \(Demo.file(i.name))", "Befehl für \(Demo.file(i.name)) kopieren"))
            }
        }
    }

    /// "2025-01-02T03:04:05Z" → the date in the user's format; anything else as it is.
    static func day(_ s: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: s) else { return s }
        return d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(uiLocale))
    }

    private func load() async {
        do { plan = try JSONDecoder().decode(DiskListPlan.self, from: try await Tool.run(["disk", "clear", id, "--json"], timeout: 600)) }
        catch { self.error = error.localizedDescription }
    }

    private func trash(_ i: DiskListPlan.Item) async {
        working = true; error = nil
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "clear", id, "--yes", "--only", i.id, "--json"], timeout: 1800))
            if (r.failed ?? 0) > 0 { error = L("It could not be moved to the Trash.", "Es ließ sich nicht in den Papierkorb legen.") }
        } catch { self.error = error.localizedDescription }
        working = false
        await load()
        disk.extras[id] = nil
        await disk.check(id)
    }
}
