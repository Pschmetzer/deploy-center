import SwiftUI

/// `deploys disk dupes --json`: big files under the home folder that are there more than once (same SHA-256).
struct DiskDupes: Decodable {
    struct Group: Decodable, Identifiable {
        let hash: String
        let kb: Int
        var paths: [String]
        var id: String { hash }
        /// Every copy but one.
        var wastedKB: Int { kb * max(0, paths.count - 1) }
    }
    let minMB: Int
    var groups: [Group]
    let cached: Bool?
    let ageSec: Int?
    var wastedKB: Int { groups.reduce(0) { $0 + $1.wastedKB } }
}

@MainActor
final class DiskDupesModel: ObservableObject {
    static let shared = DiskDupesModel()
    @Published var dupes: DiskDupes?
    @Published var searching = false
    @Published var error: String?

    func load(refresh: Bool) async {
        guard !searching else { return }
        searching = true; error = nil
        DiskModel.shared.started["dupes"] = Date()
        do { dupes = try JSONDecoder().decode(DiskDupes.self, from: try await Tool.run(["disk", "dupes", "--json"] + (refresh ? ["--refresh"] : []), timeout: 3600)) }
        catch { self.error = error.localizedDescription }
        if let t = DiskModel.shared.started.removeValue(forKey: "dupes") { UserDefaults.standard.set(Date().timeIntervalSince(t), forKey: "diskDuration.dupes") }
        searching = false
    }

    /// Moves one copy to the Trash (never deletes it), and drops it from the list; a group with one file left goes.
    func trash(_ path: String) async {
        error = nil
        do {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                NSWorkspace.shared.recycle([URL(fileURLWithPath: path)]) { _, err in
                    if let err { c.resume(throwing: err) } else { c.resume() }
                }
            }
        } catch {
            self.error = L("Could not move it to the Trash: ", "Ließ sich nicht in den Papierkorb legen: ") + error.localizedDescription
            return
        }
        guard var d = dupes else { return }
        d.groups = d.groups.map { g in var g = g; g.paths.removeAll { $0 == path }; return g }.filter { $0.paths.count > 1 }
        dupes = d
        DiskModel.shared.poll()
    }
}

/// "Duplicate files" in "Where is the space?": each group with its copies, Finder and Trash for every copy.
struct DiskDupesView: View {
    @ObservedObject var model = DiskDupesModel.shared
    @State private var toTrash: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L("Duplicate files", "Doppelte Dateien"), systemImage: "doc.on.doc").font(.headline)
                Spacer()
                if model.searching { ProgressView().controlSize(.small); DiskElapsed(op: "dupes", short: true) }
                Button(model.dupes == nil ? L("Find duplicates", "Dubletten suchen") : L("Search again", "Neu suchen")) {
                    Task { await model.load(refresh: model.dupes != nil) }
                }
                .disabled(model.searching)
            }
            Text(L("Files of 500 MB and more in your home folder with exactly the same content (without Library, .git and node_modules). APFS clones share their space, so moving a copy to the Trash can free less than shown.",
                   "Dateien ab 500 MB im Benutzerordner mit genau gleichem Inhalt (ohne Library, .git und node_modules). APFS-Klone teilen sich den Platz, eine Kopie in den Papierkorb zu legen kann also weniger freigeben als angezeigt."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = model.error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let d = model.dupes {
                if d.groups.isEmpty {
                    Text(L("No duplicates found.", "Keine Dubletten gefunden.")).font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(L("\(d.groups.count) groups, \(DiskText.gb(d.wastedKB)) in extra copies", "\(d.groups.count) Gruppen, \(DiskText.gb(d.wastedKB)) in zusätzlichen Kopien"))
                        .font(.callout).bold()
                    ForEach(d.groups) { g in group(g) }
                }
                if let age = d.ageSec, d.cached == true {
                    Text(L("Searched \(age / 60) min ago", "Vor \(age / 60) Min. gesucht")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .alert(L("Move this copy to the Trash?", "Diese Kopie in den Papierkorb legen?"),
               isPresented: Binding(get: { toTrash != nil }, set: { if !$0 { toTrash = nil } }), presenting: toTrash) { p in
            Button(L("Move to Trash", "In den Papierkorb"), role: .destructive) { Task { await model.trash(p) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { p in
            Text(DiskMapText.short(p) + "\n\n" + L("The other copies stay. It stays in the Trash until you empty it; check first that no app needs this very path.",
                                                    "Die anderen Kopien bleiben. Sie liegt im Papierkorb, bis du ihn leerst; vorher prüfen, dass keine App genau diesen Pfad braucht."))
        }
    }

    private func group(_ g: DiskDupes.Group) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("\(g.paths.count) copies of \(DiskText.gb(g.kb)), \(DiskText.gb(g.wastedKB)) extra", "\(g.paths.count) Kopien zu \(DiskText.gb(g.kb)), \(DiskText.gb(g.wastedKB)) zusätzlich"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(g.paths, id: \.self) { p in
                HStack {
                    Text(DiskMapText.short(p)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless)
                        .help(L("Show in Finder", "Im Finder zeigen"))
                    Button(L("Move to Trash …", "In den Papierkorb …"), role: .destructive) { toTrash = p }
                        .controlSize(.small)
                        .disabled(g.paths.count < 2)
                }
            }
        }
        .padding(.leading, 24)
    }
}
