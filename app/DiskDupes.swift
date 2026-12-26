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

/// Pure rules for the duplicate list: which copy stays, folders left out, how much is really wasted.
enum DupeRules {
    enum Keep: String, CaseIterable { case newest, oldest, shortestPath }

    static func label(_ k: Keep) -> String {
        switch k {
        case .newest: return L("Keep the newest", "Neueste behalten")
        case .oldest: return L("Keep the oldest", "Älteste behalten")
        case .shortestPath: return L("Keep the shortest path", "Kürzesten Pfad behalten")
        }
    }

    /// The copies that go to the Trash under the rule: all but one. Ties keep the first path (sorted), so the answer
    /// does not change between runs. `mtimes` lacks a path -> it counts as oldest.
    static func toTrash(_ paths: [String], rule: Keep, mtimes: [String: Date]) -> [String] {
        guard paths.count > 1 else { return [] }
        let sorted = paths.sorted()
        let keep: String
        switch rule {
        case .newest: keep = sorted.max { (mtimes[$0] ?? .distantPast) < (mtimes[$1] ?? .distantPast) }!
        case .oldest: keep = sorted.min { (mtimes[$0] ?? .distantFuture) < (mtimes[$1] ?? .distantFuture) }!
        case .shortestPath:
            // The fewest folders first, then the fewest characters; what is left to the sorted order is a tie.
            func depth(_ p: String) -> Int { p.split(separator: "/").count }
            keep = sorted.min { (depth($0), $0.count) < (depth($1), $1.count) }!
        }
        return paths.filter { $0 != keep }
    }

    /// What may go to the Trash: the rule picks among the copies that are still there, and with fewer than two of
    /// them nothing goes. The list can come from a cache: a copy deleted since must not be the one that stays.
    static func toTrash(_ paths: [String], rule: Keep, mtimes: [String: Date], exists: (String) -> Bool) -> [String] {
        toTrash(paths.filter(exists), rule: rule, mtimes: mtimes)
    }

    /// One copy by hand: only while another copy of its group is still there.
    static func mayTrash(_ path: String, in groups: [DiskDupes.Group], exists: (String) -> Bool) -> Bool {
        guard let g = groups.first(where: { $0.paths.contains(path) }) else { return true }   // not a duplicate (any more): one file, the person's choice
        return g.paths.contains { $0 != path && exists($0) }
    }

    /// A regular file at the path (not a folder, not a broken link).
    nonisolated static func fileExists(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && !dir.boolValue
    }

    /// Both are there and byte for byte the same now. The search can be hours old: a copy edited since is no
    /// copy any more, and moving it to the Trash would lose the edit. Reads both files: not on the main thread.
    nonisolated static func sameContent(_ a: String, _ b: String) -> Bool {
        fileExists(a) && fileExists(b) && FileManager.default.contentsEqual(atPath: a, andPath: b)
    }

    /// "Undo": the copies are back in their groups; a group that had left the list comes back.
    static func restoring(_ paths: Set<String>, from before: [DiskDupes.Group], into now: [DiskDupes.Group]) -> [DiskDupes.Group] {
        var out = now
        for old in before where old.paths.contains(where: paths.contains) {
            if let i = out.firstIndex(where: { $0.hash == old.hash }) {
                let have = Set(out[i].paths)
                out[i].paths = old.paths.filter { have.contains($0) || paths.contains($0) }
            } else {
                out.append(old)
            }
        }
        return out
    }

    /// Drops copies under an excluded folder; a group with fewer than two copies left goes.
    static func apply(excluded: [String], to groups: [DiskDupes.Group]) -> [DiskDupes.Group] {
        guard !excluded.isEmpty else { return groups }
        return groups.compactMap { g in
            var g = g
            g.paths.removeAll { p in excluded.contains { p == $0 || p.hasPrefix($0 + "/") } }
            return g.paths.count > 1 ? g : nil
        }
    }

    /// Copies that are APFS clones of each other share their blocks: only distinct clone ids take space.
    static func distinctCopies(_ paths: [String], cloneIDs: [String: UInt64]) -> Int {
        var seen = Set<UInt64>(), n = 0
        for p in paths { if let id = cloneIDs[p] { if seen.insert(id).inserted { n += 1 } } else { n += 1 } }
        return n
    }

    /// The APFS clone id of a file (equal ids = shared blocks), nil when it cannot be read.
    nonisolated static func cloneID(_ path: String) -> UInt64? {
        var al = attrlist(); al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT); al.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID)
        var buf = [UInt8](repeating: 0, count: 32)
        guard getattrlist(path, &al, &buf, buf.count, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
        return buf.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    }

    static let thresholds = [50, 200, 500]
}

@MainActor
final class DiskDupesModel: ObservableObject {
    static let shared = DiskDupesModel()
    @Published var dupes: DiskDupes?
    @Published var searching = false
    /// Copies are being compared and moved: no second move may start meanwhile (both could pick the other's keeper).
    @Published var moving = false
    @Published var error: String?
    /// Search threshold in MB (50, 200 or 500) and the folders left out of the list; both are remembered.
    @Published var minMB = UserDefaults.standard.integer(forKey: "diskDupesMinMB") == 0 ? 500 : UserDefaults.standard.integer(forKey: "diskDupesMinMB")
    @Published var excluded: [String] = UserDefaults.standard.stringArray(forKey: "diskDupesExcluded") ?? []
    @Published var cloneIDs: [String: UInt64] = [:]
    /// What the last move put in the Trash, and the groups as they were before it.
    struct Undo { var items: [TrashedItem]; let groups: [DiskDupes.Group] }
    @Published var undo: Undo?
    private var scan: Task<Data, Error>?
    func cancel() { scan?.cancel() }

    func undoTrash() {
        guard let u = undo else { return }
        let r = TrashUndo.putBack(u.items)
        undo = nil; error = r.problem
        if var d = dupes { d.groups = DupeRules.restoring(Set(r.restored.map(\.original.path)), from: u.groups, into: d.groups); dupes = d }
        DiskModel.shared.poll()
    }

    func setMinMB(_ v: Int) { minMB = v; UserDefaults.standard.set(v, forKey: "diskDupesMinMB"); Task { await load(refresh: true) } }
    func exclude(_ folder: String) {
        guard !excluded.contains(folder) else { return }
        excluded.append(folder); UserDefaults.standard.set(excluded, forKey: "diskDupesExcluded")
    }
    func unexclude(_ folder: String) { excluded.removeAll { $0 == folder }; UserDefaults.standard.set(excluded, forKey: "diskDupesExcluded") }
    var shown: [DiskDupes.Group] { DupeRules.apply(excluded: excluded, to: dupes?.groups ?? []) }

    private func readClones() async {
        let paths = (dupes?.groups ?? []).flatMap(\.paths)
        let ids = await Task.detached { Dictionary(paths.compactMap { p in DupeRules.cloneID(p).map { (p, $0) } }, uniquingKeysWith: { a, _ in a }) }.value
        cloneIDs = ids
    }

    /// One group by rule: every copy but the kept one goes to the Trash.
    func trashGroup(_ g: DiskDupes.Group, rule: DupeRules.Keep) async {
        guard !moving else { return }
        moving = true; defer { moving = false }
        var m: [String: Date] = [:]
        for p in g.paths { m[p] = (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
        error = nil
        // Only copies that are still there count: from a cached list the kept one may be gone already.
        let here = g.paths.filter(DupeRules.fileExists)
        let gone = g.paths.filter { !here.contains($0) }
        if !gone.isEmpty { dropFromList(gone) }
        let out = DupeRules.toTrash(here, rule: rule, mtimes: m)
        guard !out.isEmpty else {
            error = L("Nothing moved: fewer than two copies are still there. Search again for a fresh list.",
                      "Nichts verschoben: Es sind keine zwei Kopien mehr da. Neu suchen für eine frische Liste.")
            return
        }
        guard let keep = here.first(where: { !out.contains($0) }) else { return }
        var problems: [String] = [], changed: [String] = []
        beginUndo()
        for p in out {
            // The kept copy is checked before every move: it must still be there when the last other one goes.
            guard DupeRules.fileExists(keep) else {
                problems.append(L("Stopped: the copy to keep is gone (", "Abgebrochen: Die zu behaltende Kopie ist weg (") + DiskMapText.short(keep) + ")")
                break
            }
            guard await same(p, keep) else { changed.append(p); continue }
            if let e = await move(p) { problems.append(DiskMapText.short(p) + ": " + e) }
        }
        if undo?.items.isEmpty == true { undo = nil }
        var notes = problems.isEmpty ? [] : [L("Could not move to the Trash:", "Ließ sich nicht in den Papierkorb legen:")] + problems
        if !changed.isEmpty {
            dropFromList(changed)
            notes += [L("Not moved, no longer the same as the kept copy (search again for a fresh list):",
                        "Nicht verschoben, nicht mehr gleich wie die behaltene Kopie (neu suchen für eine frische Liste):")] + changed.map { DiskMapText.short($0) }
        }
        if !notes.isEmpty { error = notes.joined(separator: "\n") }
    }

    private func same(_ a: String, _ b: String) async -> Bool {
        await Task.detached { DupeRules.sameContent(a, b) }.value
    }

    /// One Undo for several moves (groups or single copies): the first snapshot stays, later moves are added to it,
    /// so a later move does not take away the Undo of an earlier one.
    private func beginUndo() {
        if undo == nil { undo = Undo(items: [], groups: dupes?.groups ?? []) }
    }

    /// Copies that are gone from disk leave the list; a group with one copy left goes.
    private func dropFromList(_ paths: [String]) {
        guard var d = dupes else { return }
        d.groups = d.groups.map { g in var g = g; g.paths.removeAll(where: paths.contains); return g }.filter { $0.paths.count > 1 }
        dupes = d
    }

    func load(refresh: Bool) async {
        guard !searching else { return }
        searching = true; error = nil
        DiskModel.shared.started["dupes"] = Date()
        let args = ["disk", "dupes", "--min-mb", String(minMB), "--json"] + (refresh ? ["--refresh"] : [])
        let task = Task { try await Tool.run(args, timeout: 3600) }
        scan = task
        var ok = false
        do { dupes = try JSONDecoder().decode(DiskDupes.self, from: try await task.value); ok = true }
        catch { if !task.isCancelled { self.error = error.localizedDescription } }
        await readClones()
        if let t = DiskModel.shared.started.removeValue(forKey: "dupes"), ok {
            UserDefaults.standard.set(Date().timeIntervalSince(t), forKey: "diskDuration.dupes")
            DiskScanNotice.finished(L("Duplicate files", "Doppelte Dateien"), since: t)
        }
        searching = false
    }

    /// Moves one copy to the Trash (never deletes it), and drops it from the list; a group with one file left goes.
    func trash(_ path: String) async {
        guard !moving else { return }
        moving = true; defer { moving = false }
        error = nil
        // The last copy that is still there stays: the others may be gone since the (cached) search.
        guard DupeRules.mayTrash(path, in: dupes?.groups ?? [], exists: DupeRules.fileExists) else {
            if let g = dupes?.groups.first(where: { $0.paths.contains(path) }) { dropFromList(g.paths.filter { !DupeRules.fileExists($0) }) }
            error = L("Not moved: it is the last copy that is still there.", "Nicht verschoben: Das ist die letzte Kopie, die noch da ist.")
            return
        }
        if let g = dupes?.groups.first(where: { $0.paths.contains(path) }) {
            let others = g.paths.filter { $0 != path }
            let twin = await Task.detached { others.contains { DupeRules.sameContent(path, $0) } }.value
            guard twin else {
                dropFromList([path])
                error = L("Not moved: no other copy has the same content any more. Search again for a fresh list.",
                          "Nicht verschoben: Keine andere Kopie hat noch denselben Inhalt. Neu suchen für eine frische Liste.")
                return
            }
        }
        beginUndo()
        if let e = await move(path) { error = L("Could not move it to the Trash: ", "Ließ sich nicht in den Papierkorb legen: ") + e }
        if undo?.items.isEmpty == true { undo = nil }
    }

    /// Nil when it is in the Trash, else why not.
    private func move(_ path: String) async -> String? {
        do {
            let url = URL(fileURLWithPath: path)
            let moved = try await NSWorkspace.shared.recycle([url])
            if let t = moved.values.first { undo?.items.append(TrashedItem(original: url, trashed: t)) }
        } catch { return error.localizedDescription }
        guard var d = dupes else { return nil }
        d.groups = d.groups.map { g in var g = g; g.paths.removeAll { $0 == path }; return g }.filter { $0.paths.count > 1 }
        dupes = d
        DiskModel.shared.poll()
        return nil
    }
}

/// "Duplicate files" in "Where is the space?": each group with its copies, Finder and Trash for every copy.
struct DiskDupesView: View {
    @ObservedObject var model = DiskDupesModel.shared
    @State private var toTrash: String?
    @State private var byRule: (group: DiskDupes.Group, rule: DupeRules.Keep)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L("Duplicate files", "Doppelte Dateien"), systemImage: "doc.on.doc").font(.headline)
                Spacer()
                if model.searching {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); DiskElapsed(op: "dupes", short: true)
                    Button(L("Cancel", "Abbrechen")) { model.cancel() }.controlSize(.small)
                }
                Button(model.dupes == nil ? L("Find duplicates", "Dubletten suchen") : L("Search again", "Neu suchen")) {
                    Task { await model.load(refresh: model.dupes != nil) }
                }
                .disabled(model.searching)
            }
            if model.moving { ProgressView(L("Comparing and moving …", "Vergleicht und verschiebt …")).controlSize(.small) }
            HStack {
                Picker(L("From", "Ab"), selection: Binding(get: { model.minMB }, set: { model.setMinMB($0) })) {
                    ForEach(DupeRules.thresholds, id: \.self) { Text("\($0) MB").tag($0) }
                }.pickerStyle(.menu).fixedSize().disabled(model.searching)
                ForEach(model.excluded, id: \.self) { f in
                    Button { model.unexclude(f) } label: { Label(DiskMapText.short(f), systemImage: "xmark.circle") }
                        .buttonStyle(.borderless).font(.caption).help(L("Include this folder again", "Diesen Ordner wieder einbeziehen"))
                }
            }
            Text(L("Files above the chosen size in your home folder with exactly the same content (without Library, .git, node_modules, apps, media libraries and virtual machines). APFS clones share their space, so moving a copy to the Trash can free less than shown.",
                   "Dateien ab der gewählten Größe im Benutzerordner mit genau gleichem Inhalt (ohne Library, .git, node_modules, Apps, Mediatheken und virtuelle Maschinen). APFS-Klone teilen sich den Platz, eine Kopie in den Papierkorb zu legen kann also weniger freigeben als angezeigt."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = model.error { Text(Demo.fileError(e)).foregroundStyle(Color.dangerText).font(.callout) }
            if let u = model.undo { TrashUndoBar(items: u.items, undo: { model.undoTrash() }, close: { model.undo = nil }) }
            if let d = model.dupes {
                if model.shown.isEmpty {
                    Text(L("No duplicates found.", "Keine Dubletten gefunden.")).font(.callout).foregroundStyle(.secondary)
                } else {
                    let wasted = model.shown.reduce(0) { $0 + $1.kb * max(0, DupeRules.distinctCopies($1.paths, cloneIDs: model.cloneIDs) - 1) }
                    Text(L("\(model.shown.count) groups, \(DiskText.gb(wasted)) in extra copies", "\(model.shown.count) Gruppen, \(DiskText.gb(wasted)) in zusätzlichen Kopien"))
                        .font(.callout).bold()
                    ForEach(model.shown) { g in group(g) }
                }
                if let age = d.ageSec, d.cached == true {
                    Text(L("Searched \(age / 60) min ago", "Vor \(age / 60) Min. gesucht")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .alert(byRule.map { DupeRules.label($0.rule) + L(": move the others to the Trash?", ": die übrigen in den Papierkorb?") } ?? "",
               isPresented: Binding(get: { byRule != nil }, set: { if !$0 { byRule = nil } })) {
            Button(L("Move to Trash", "In den Papierkorb"), role: .destructive) { if let b = byRule { Task { await model.trashGroup(b.group, rule: b.rule) } } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("\((byRule?.group.paths.count ?? 1) - 1) copies go to the Trash; you can put them back from there.", "\((byRule?.group.paths.count ?? 1) - 1) Kopien gehen in den Papierkorb; von dort holst du sie zurück."))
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
            let real = DupeRules.distinctCopies(g.paths, cloneIDs: model.cloneIDs)
            HStack {
                Text(L("\(g.paths.count) copies of \(DiskText.gb(g.kb)), \(DiskText.gb(g.kb * max(0, real - 1))) extra", "\(g.paths.count) Kopien zu \(DiskText.gb(g.kb)), \(DiskText.gb(g.kb * max(0, real - 1))) zusätzlich")
                     + (real < g.paths.count ? L(" (APFS clones share space)", " (APFS-Klone teilen Platz)") : ""))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu(L("Keep one …", "Eine behalten …")) {
                    ForEach(DupeRules.Keep.allCases, id: \.self) { r in Button(DupeRules.label(r)) { byRule = (g, r) } }
                }.controlSize(.small).fixedSize().disabled(model.moving)
            }
            ForEach(g.paths, id: \.self) { p in
                HStack {
                    Text(DiskMapText.short(p)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless)
                        .help(L("Show in Finder", "Im Finder zeigen"))
                        .accessibilityLabel(L("Show \(Demo.file((p as NSString).lastPathComponent)) in Finder", "\(Demo.file((p as NSString).lastPathComponent)) im Finder zeigen"))
                    Button { model.exclude((p as NSString).deletingLastPathComponent) } label: { Image(systemName: "eye.slash") }
                        .buttonStyle(.borderless).help(L("Leave this folder out of the list", "Diesen Ordner aus der Liste ausschließen"))
                        .accessibilityLabel(L("Leave the folder of \(Demo.file((p as NSString).lastPathComponent)) out of the list", "Ordner von \(Demo.file((p as NSString).lastPathComponent)) aus der Liste ausschließen"))
                    Button(L("Move to Trash …", "In den Papierkorb …"), role: .destructive) { toTrash = p }
                        .controlSize(.small)
                        .disabled(g.paths.count < 2 || model.moving)
                        .accessibilityLabel(L("Move \(DiskMapText.short(p)) to the Trash", "\(DiskMapText.short(p)) in den Papierkorb legen"))
                }
            }
        }
        .padding(.leading, 24)
    }
}
