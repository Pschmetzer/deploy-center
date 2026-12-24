import SwiftUI
import AppKit

/// The plan of a `deploys disk clear <id> --json` that is only listed (lib/diskjunk.sh): iPhone and iPad backups, local
/// AI models, DerivedData by project. Nothing goes from here without a click and a question.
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
        let path: String?
        let gone: Bool?
        var sizeUnknown: Bool? = nil
        var sizeText: String { sizeUnknown == true ? DiskText.unknown : DiskText.gb(kb) }
    }
    let kb: Int
    let items: [Item]
}

/// The list behind "Show …" in the disk section: backups with device and date and Android virtual devices, each moved
/// to the Trash after a question of its own; AI models with the command of their tool to remove one (copied, never run);
/// DerivedData by project, deleted one folder at a time or all of removed projects, each after a question.
@MainActor
struct DiskListSheet: View {
    @ObservedObject var disk = DiskModel.shared
    let id: String
    @Binding var shown: Bool
    @State private var plan: DiskListPlan?
    @State private var error: String?
    @State private var toTrash: DiskListPlan.Item?
    @State private var working = false
    @State private var askGone = false

    private var isBackups: Bool { id == "ios-backups" }
    private var isAVDs: Bool { id == "android-avds" }
    private var isDerived: Bool { id == "derived-data" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DiskText.name(id)).font(.title3.bold())
            Text(isBackups
                 ? L("A backup is often the only copy of a device's data. Delete one only when the device is backed up elsewhere (iCloud) or gone. It goes to the Trash.",
                     "Ein Backup ist oft die einzige Kopie der Daten eines Geräts. Lösche eins nur, wenn das Gerät anderswo gesichert ist (iCloud) oder nicht mehr da ist. Es kommt in den Papierkorb.")
                 : isAVDs
                 ? L("A virtual device holds the apps and data installed on it. Delete one only when you do not need them any more. It goes to the Trash.",
                     "Ein virtuelles Gerät enthält die darauf installierten Apps und Daten. Lösche eins nur, wenn du sie nicht mehr brauchst. Es kommt in den Papierkorb.")
                 : isDerived
                 ? L("What Xcode built, one folder per project. It is built again with the next build. Nothing is deleted while Xcode or a build runs.",
                     "Was Xcode gebaut hat, ein Ordner je Projekt. Beim nächsten Build entsteht es neu. Nichts wird gelöscht, solange Xcode oder ein Build läuft.")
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
                HStack { Text(p.items.contains { $0.sizeUnknown == true } ? L("Together at least", "Zusammen mindestens") : L("Together", "Zusammen")).bold(); Spacer(); Text(DiskText.gb(p.kb)).bold().monospacedDigit() }
            } else if error == nil {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            HStack {
                if isDerived, plan?.items.contains(where: { $0.gone == true }) == true {
                    Button(L("Delete those of removed projects …", "Ordner gelöschter Projekte löschen …"), role: .destructive) { askGone = true }
                        .disabled(working)
                        .alert(L("Delete the folders of all projects that are gone?", "Die Ordner aller gelöschten Projekte löschen?"), isPresented: $askGone) {
                            Button(L("Delete", "Löschen"), role: .destructive) { Task { await remove(nil) } }
                            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                        } message: {
                            Text(L("Their project files are no longer where they were built from.", "Ihre Projektdateien liegen nicht mehr dort, wo sie gebaut wurden."))
                        }
                }
                Spacer()
                Button(L("Done", "Fertig")) { shown = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560)
        .task { await load() }
        .alert(isDerived ? L("Delete this DerivedData folder?", "Diesen DerivedData-Ordner löschen?")
                      : isAVDs ? L("Move this virtual device to the Trash?", "Dieses virtuelle Gerät in den Papierkorb legen?")
                      : L("Move this backup to the Trash?", "Dieses Backup in den Papierkorb legen?"),
               isPresented: Binding(get: { toTrash != nil }, set: { if !$0 { toTrash = nil } }), presenting: toTrash) { i in
            Button(isDerived ? L("Delete (\(i.sizeText))", "Löschen (\(i.sizeText))") : L("Move to the Trash (\(i.sizeText))", "In den Papierkorb (\(i.sizeText))"), role: .destructive) { Task { await remove(i.id) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { i in
            Text(isDerived
                 ? L("\(Demo.file(i.name)). Xcode builds it again with the next build.", "\(Demo.file(i.name)). Xcode baut es beim nächsten Build neu.")
                 : isAVDs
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
                Text(isBackups ? [i.model ?? "", i.date.map(Self.day) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                     : isDerived ? Demo.file(i.path ?? "") : Demo.text(i.remove ?? "", words: [i.name]))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if i.gone == true { Text(L("The project is gone", "Projekt gibt es nicht mehr")).font(.caption.bold()) }
            }
            Spacer()
            Text(i.sizeText).monospacedDigit()
            if isDerived {
                Button(L("Delete …", "Löschen …"), role: .destructive) { toTrash = i }
                    .controlSize(.small).disabled(working)
                    .accessibilityLabel(L("Delete the DerivedData of \(Demo.file(i.name))", "DerivedData von \(Demo.file(i.name)) löschen"))
            } else if isBackups || isAVDs {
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

    /// `only` is one folder; without it (DerivedData only) every folder whose project is gone.
    private func remove(_ only: String?) async {
        working = true; error = nil
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "clear", id, "--yes"] + (only.map { ["--only", $0] } ?? []) + ["--json"], timeout: 1800))
            if (r.failed ?? 0) > 0 {
                error = isDerived ? L("It could not be deleted.", "Es ließ sich nicht löschen.") : L("It could not be moved to the Trash.", "Es ließ sich nicht in den Papierkorb legen.")
            }
        } catch { self.error = error.localizedDescription }
        working = false
        await load()
        disk.extras[id] = nil
        await disk.check(id)
    }
}
