import SwiftUI

/// `deploys disk map --json`: every folder of 0.5 GB and more, with what it is, against the APFS Data volume.
struct DiskMap: Decodable {
    struct Node: Decodable, Identifiable {
        var kb: Int; let path: String; let kind: String
        /// Against the previous scan; nil when the folder was not in it.
        let deltaKB: Int?
        var id: String { path }
    }
    struct Runtime: Decodable, Identifiable { let name: String; let kb: Int; let id: String? }
    struct BigFile: Decodable, Identifiable { let kb: Int; let atime: Int; let path: String; var id: String { path } }
    struct Volume: Decodable { let name: String; let role: String; let kb: Int }
    let diskKB: Int
    let freeKB: Int
    let dataKB: Int
    let measuredKB: Int
    let restKB: Int
    let snapshots: Int
    let volumes: [Volume]
    let runtimes: [Runtime]
    var nodes: [Node]
    let bigFiles: [BigFile]
    let cached: Bool?
    let ageSec: Int?
    /// When the previous scan ran (nil: this is the first one).
    let prevTime: Int?

    /// The list without a folder and what lies in it; every listed folder above it is smaller by its size.
    static func without(_ n: Node, in nodes: [Node]) -> (nodes: [Node], removed: [Node]) {
        let inside = { (p: String) in p == n.path || p.hasPrefix(n.path + "/") }
        let left = nodes.filter { !inside($0.path) }.map { m in
            var m = m
            if n.path.hasPrefix(m.path + "/") { m.kb = max(0, m.kb - n.kb) }
            return m
        }
        return (left, nodes.filter { inside($0.path) })
    }

    /// The reverse of `without`, for "Undo". Nothing changes when a new scan has the folder again.
    static func restoring(_ n: Node, _ removed: [Node], in nodes: [Node]) -> [Node] {
        guard !nodes.contains(where: { $0.path == n.path }) else { return nodes }
        return nodes.map { m in
            var m = m
            if n.path.hasPrefix(m.path + "/") { m.kb += n.kb }
            return m
        } + removed
    }

    /// Roots and each folder's direct children (the nearest listed folder above), biggest first.
    struct Tree { var roots: [Node] = []; var children: [String: [Node]] = [:] }
    static func tree(_ nodes: [Node]) -> Tree {
        let listed = Set(nodes.map(\.path))
        var t = Tree()
        for n in nodes {
            var p = (n.path as NSString).deletingLastPathComponent
            while p.count > 1 && !listed.contains(p) { p = (p as NSString).deletingLastPathComponent }
            if p != n.path && listed.contains(p) { t.children[p, default: []].append(n) } else { t.roots.append(n) }
        }
        t.roots.sort { $0.kb > $1.kb }
        t.children = t.children.mapValues { $0.sorted { $0.kb > $1.kb } }
        return t
    }

    /// Growth worth showing: 0.1 GB and more.
    static let grewKB = 104_858

    /// The folders that grew most, without a parent whose growth is almost all in one listed child.
    var grown: [Node] {
        let g = nodes.filter { ($0.deltaKB ?? 0) >= Self.grewKB }
        return g.filter { n in
            !g.contains { c in c.path.hasPrefix(n.path + "/") && Double(c.deltaKB ?? 0) >= 0.9 * Double(n.deltaKB ?? 0) }
        }
        .sorted { ($0.deltaKB ?? 0) > ($1.deltaKB ?? 0) }
        .prefix(10).map { $0 }
    }
}

/// One thing that went to the Trash: where it was and where it is now.
struct TrashedItem { let original: URL; let trashed: URL }

/// "Undo" for every disk list that moves to the Trash.
enum TrashUndo {
    /// Moves what it can back; `problem` names what did not go.
    static func putBack(_ items: [TrashedItem]) -> (restored: [TrashedItem], problem: String?) {
        var restored: [TrashedItem] = [], problems: [String] = []
        for i in items {
            do { try FileManager.default.moveItem(at: i.trashed, to: i.original); restored.append(i) }
            catch { problems.append(DiskMapText.short(i.original.path) + ": " + error.localizedDescription) }
        }
        return (restored, problems.isEmpty ? nil : L("Could not put it back (it may be gone from the Trash): ", "Ließ sich nicht zurücklegen (evtl. nicht mehr im Papierkorb): ") + problems.joined(separator: "\n"))
    }

    static func text(_ items: [TrashedItem]) -> String {
        L("Moved to the Trash: ", "In den Papierkorb gelegt: ")
            + (items.count == 1 ? DiskMapText.short(items[0].original.path) : L("\(items.count) items", "\(items.count) Objekte"))
    }
}

struct TrashUndoBar: View {
    let items: [TrashedItem]
    let undo: () -> Void
    let close: () -> Void
    var body: some View {
        HStack {
            Label(TrashUndo.text(items), systemImage: "trash").lineLimit(2)
            Button(L("Undo", "Rückgängig"), action: undo)
            Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.borderless)
                .help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
        }
        .font(.callout).padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
    }
}

/// A scan can take half an hour: say when it is done (Notify posts nothing while the window is in front).
enum DiskScanNotice {
    static let worthKnowing: TimeInterval = 30
    @MainActor static func finished(_ what: String, since: Date?) {
        guard let since, Date().timeIntervalSince(since) >= worthKnowing else { return }
        Notify.post(L("Scan finished", "Scan fertig"), what)
    }
}

enum DiskMapText {
    /// What a kind of folder is, and what can be done with it.
    static func kind(_ k: String) -> (title: String, hint: String)? {
        switch k {
        case "git": return (L("Git history", "Git-Historie"), L("Many packs can mean duplicates; git gc compacts them (keeps all history).", "Viele Packs können Dubletten sein; git gc verdichtet sie (die Historie bleibt)."))
        case "deps": return (L("Dependencies and build output", "Abhängigkeiten und Build-Reste"), L("Come back with npm install or the next build.", "Kommen mit npm install oder dem nächsten Build wieder."))
        case "worktrees": return (L("Claude worktrees", "Claude-Worktrees"), L("Finished ones go with the button; open ones stay.", "Fertige räumt der Knopf; offene bleiben."))
        case "transcripts": return (L("Claude Code transcripts", "Claude-Code-Verläufe"), L("Old ones go with the button (days set above).", "Alte räumt der Knopf (Tage oben einstellbar)."))
        case "claude-vm": return (L("Claude's virtual machine", "Virtuelle Maschine von Claude"), L("The Claude app needs it; it downloads it again if removed.", "Die Claude-App braucht sie; sie lädt sie neu, wenn sie fehlt."))
        case "claude-sessions": return (L("Folders of Claude sessions", "Ordner von Claude-Sessions"), L("Delete old sessions in the Claude app to free them.", "Alte Sessions in der Claude-App löschen, dann wird das frei."))
        case "claude-app": return (L("Claude app", "Claude-App"), "")
        case "docker": return (L("Docker disk image", "Docker-Festplatte"), L("Delete unused images above; the file shrinks after Docker restarts.", "Ungenutzte Images oben löschen; die Datei schrumpft nach einem Docker-Neustart."))
        case "caches": return (L("Caches", "Caches"), L("Can go; apps and tools rebuild them.", "Darf weg; Apps und Tools legen sie neu an."))
        case "tool-cache": return (L("Tools' folder (.cache)", "Ordner von Tools (.cache)"), L("Mostly caches, but some tools keep data here (for example databases): check each folder.", "Meist Caches, manche Tools legen hier aber Daten ab (zum Beispiel Datenbanken): jeden Ordner einzeln prüfen."))
        case "chat-media": return (L("Chat media (WhatsApp, Telegram)", "Chat-Medien (WhatsApp, Telegram)"), L("Clean up in the app: Storage settings.", "In der App aufräumen: Speicher-Einstellungen."))
        case "media-library": return (L("Media library", "Medien-Bibliothek"), L("Render and proxy files can be deleted in the app.", "Render- und Proxy-Dateien lassen sich in der App löschen."))
        case "simulators": return (L("Simulators and Xcode", "Simulatoren und Xcode"), L("Old devices and runtimes can go (see below).", "Alte Geräte und Runtimes dürfen weg (siehe unten)."))
        case "deploys-scan": return (L("Deploy Center scan mirror", "Scan-Kopien von Deploy Center"), L("Copies of repositories for the scan; they are fetched again.", "Kopien der Repos für den Scan; werden neu geholt."))
        case "models": return (L("AI models", "KI-Modelle"), L("Downloaded again when needed; check for copies. The disk section lists them with the command to remove one (Local AI models).", "Werden bei Bedarf neu geladen; auf Kopien prüfen. Der Speicher-Bereich listet sie mit dem Befehl zum Entfernen (Lokale KI-Modelle)."))
        case "ios-leftovers": return (L("iOS device support", "iOS-Gerätesupport"), L("Xcode copies it again from a device; all but the newest can go.", "Xcode kopiert ihn vom Gerät neu; alle bis auf den neuesten dürfen weg."))
        case "ios-backups": return (L("iPhone and iPad backups", "iPhone- und iPad-Backups"), L("Often the only copy: the disk section lists them by device and date.", "Oft die einzige Kopie: Der Speicher-Bereich listet sie nach Gerät und Datum."))
        case "dev-caches": return (L("Developer caches", "Entwickler-Caches"), L("Downloaded or made again by the next build.", "Kommen mit dem nächsten Build wieder."))
        case "android-avds": return (L("Android virtual devices", "Virtuelle Android-Geräte"), L("They hold app data: the disk section lists them one by one.", "Sie enthalten App-Daten: Der Speicher-Bereich listet sie einzeln."))
        case "mail-downloads": return (L("Opened Mail attachments", "Geöffnete Mail-Anhänge"), L("Copies; the mails keep the attachments.", "Kopien; die Mails behalten die Anhänge."))
        case "logs": return (L("Logs and crash reports", "Logs und Absturzberichte"), L("Old ones can go; programs write new ones.", "Alte dürfen weg; Programme schreiben neue."))
        case "apps": return (L("Apps", "Programme"), L("Uninstall apps you no longer use.", "Nicht mehr genutzte Programme deinstallieren."))
        case "system": return (L("System (not deletable)", "System (nicht löschbar)"), L("macOS manages it: mounted system images, swap.", "macOS verwaltet das: eingebundene System-Images, Swap."))
        case "system-library": return (L("System library", "System-Library"), "")
        case "temp": return (L("Temporary files", "Temporäre Dateien"), L("Old entries go with the button.", "Alte Einträge räumt der Knopf."))
        case "homebrew": return (L("Homebrew", "Homebrew"), L("brew cleanup runs with the button.", "brew cleanup läuft mit dem Knopf."))
        case "your-files": return (L("Your files", "Deine Dateien"), L("Only you decide.", "Entscheidest nur du."))
        default: return nil
        }
    }

    /// "+3.2 GB"
    static func plus(_ kb: Int) -> String { "+" + DiskText.gb(kb) }

    /// What a row of the tree can do about its folder.
    enum Action: Equatable { case clear(String), plan, trash }
    static func action(_ n: DiskMap.Node) -> Action? {
        switch n.kind {
        case "worktrees": return .clear("worktrees-idle")
        case "caches": return .clear("caches")
        case "docker": return .clear("docker")
        case "git": return .clear("git-repack")
        case "ios-leftovers": return .clear("ios-leftovers")
        case "mail-downloads": return .clear("mail-downloads")
        case "logs": return .clear("logs")
        case "dev-caches": return .clear("dev-caches")
        case "deploys-scan", "transcripts": return .plan
        case "your-files":
            // Only folders inside the standard ones (Downloads, Movies …), never those folders themselves.
            return trashable(n.path, home: NSHomeDirectory()) ? .trash : nil
        default: return nil
        }
    }

    static let standardFolders: Set<String> = ["Downloads", "Desktop", "Movies", "Pictures", "Music"]
    /// A folder inside ~/Downloads, ~/Desktop, ~/Movies, ~/Pictures or ~/Music, not one of them itself and not a
    /// folder that only starts with such a name (~/code/MusicPlayer).
    static func trashable(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        let parts = path.dropFirst(home.count + 1).split(separator: "/")
        return parts.count >= 2 && standardFolders.contains(String(parts[0]))
    }

    static func short(_ p: String, demo: Bool = Demo.on) -> String {
        if demo { return Demo.path(p, demo: true) }
        let h = NSHomeDirectory()
        return p.hasPrefix(h) ? "~" + p.dropFirst(h.count) : p
    }
}

/// "Where is the space?": the whole Mac, folder by folder, with what each one is.
@MainActor
final class DiskMapModel: ObservableObject {
    static let shared = DiskMapModel()
    @Published var map: DiskMap? {
        didSet { tree = DiskMap.tree(map?.nodes ?? []); grown = map?.grown ?? [] }
    }
    private(set) var tree = DiskMap.Tree()
    private(set) var grown: [DiskMap.Node] = []
    private var scan: Task<Data, Error>?
    func cancel() { scan?.cancel() }
    @Published var scanning = false
    @Published var error: String?

    /// Moves a folder to the Trash (never deletes it) and takes it and what lies inside it off the map.
    /// The last move to the Trash, to put it back from the banner: where it was, where it is, what left the map.
    struct Undo { let original: URL; let trashed: URL; let node: DiskMap.Node; let removed: [DiskMap.Node] }
    /// Every move since the banner was closed, oldest first.
    @Published var undo: [Undo] = []
    @Published var done: String?

    func undoRecycle() {
        guard !undo.isEmpty else { return }
        var back: [URL] = []
        for u in undo.reversed() {
            do {
                try FileManager.default.moveItem(at: u.trashed, to: u.original)
                if let nodes = map?.nodes { map?.nodes = DiskMap.restoring(u.node, u.removed, in: nodes) }
                back.append(u.original)
            } catch {
                self.error = L("Could not put it back (it may be gone from the Trash): ", "Ließ sich nicht zurücklegen (evtl. nicht mehr im Papierkorb): ") + error.localizedDescription
            }
        }
        undo = []
        if let first = back.first {
            done = L("Put back: ", "Zurückgelegt: ") + (back.count == 1 ? DiskMapText.short(first.path) : L("\(back.count) items", "\(back.count) Objekte"))
            DiskModel.shared.poll()
        }
    }

    func recycle(_ n: DiskMap.Node) async {
        error = nil; done = nil
        do {
            let moved = try await NSWorkspace.shared.recycle([URL(fileURLWithPath: n.path)])
            let cut = DiskMap.without(n, in: map?.nodes ?? [])
            map?.nodes = cut.nodes
            if let t = moved.values.first { undo.append(Undo(original: URL(fileURLWithPath: n.path), trashed: t, node: n, removed: cut.removed)) }
            else { done = L("Moved to the Trash: ", "In den Papierkorb gelegt: ") + DiskMapText.short(n.path) }
            DiskModel.shared.poll()
        } catch { self.error = L("Could not move it to the Trash: ", "Konnte nicht in den Papierkorb gelegt werden: ") + error.localizedDescription }
    }

    func load(refresh: Bool) async {
        guard !scanning else { return }
        scanning = true; error = nil
        DiskModel.shared.started["map"] = Date()
        let task = Task { try await Tool.run(["disk", "map", "--json"] + (refresh ? ["--refresh"] : []), timeout: 3600) }
        scan = task
        var ok = false
        do { map = try JSONDecoder().decode(DiskMap.self, from: try await task.value); ok = true }
        catch { if !task.isCancelled { self.error = error.localizedDescription } }
        if let t = DiskModel.shared.started.removeValue(forKey: "map"), ok {
            UserDefaults.standard.set(Date().timeIntervalSince(t), forKey: "diskDuration.map")
            DiskScanNotice.finished(L("Where is the space?", "Wo ist der Platz?"), since: t)
        }
        scanning = false
    }
}

struct DiskMapSection: View {
    @ObservedObject var model = DiskMapModel.shared
    @ObservedObject var disk = DiskModel.shared
    @State private var toClear: String?
    @State private var pickingCaches = false
    @State private var toTrash: DiskMap.Node?
    @State private var confirmingPlan = false
    @State private var expanded: Set<String> = []
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Where is the space?", "Wo ist der Platz?")).font(.title2.bold())
                Spacer()
                if model.scanning {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); DiskElapsed(op: "map")
                    Button(L("Cancel", "Abbrechen")) { model.cancel() }.controlSize(.small)
                }
                Button(model.map == nil ? L("Search the Mac", "Mac durchsuchen") : L("Search again", "Neu durchsuchen")) { Task { await model.load(refresh: true) } }
                    .disabled(model.scanning)
            }
            Text(L("Every folder of 0.5 GB and more on this Mac, with what it is. Runs in the background at the lowest priority (often 15–30 minutes).",
                   "Jeder Ordner ab 0,5 GB auf diesem Mac, mit Erklärung. Läuft im Hintergrund mit niedrigster Priorität (oft 15–30 Minuten)."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = model.error { Text(Demo.fileError(e)).foregroundStyle(Color.dangerText).font(.callout) }
            if disk.messageAtMap, let e = disk.error { Text(Demo.fileError(e)).foregroundStyle(Color.dangerText).font(.callout) }
            if disk.messageAtMap, let d = disk.done { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText) }
            if let d = model.done { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText) }
            if !model.undo.isEmpty {
                TrashUndoBar(items: model.undo.map { TrashedItem(original: $0.original, trashed: $0.trashed) }, undo: { model.undoRecycle() }, close: { model.undo = [] })
            }
            if let m = model.map { content(m) }
            DiskDupesView()
        }
        .onAppear { if model.map == nil { Task { await model.load(refresh: false) } } }
        .sheet(isPresented: $confirmingPlan) { DiskFreeConfirm(shown: $confirmingPlan) }
        .sheet(isPresented: $pickingCaches) { DiskCachesSheet(shown: $pickingCaches, atMap: true) }
        .alert(toClear.map(DiskText.clearTitle) ?? "",
               isPresented: Binding(get: { toClear != nil }, set: { if !$0 { toClear = nil } }), presenting: toClear) { id in
            Button(DiskText.keepsFiles.contains(id) ? L("Compact", "Verdichten") : L("Delete", "Löschen"),
                   role: DiskText.keepsFiles.contains(id) ? nil : .destructive) { Task { await disk.clear(id, atMap: true) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { id in Text(DiskText.clearWhat(id)) }
        .alert(L("Move to the Trash?", "In den Papierkorb legen?"),
               isPresented: Binding(get: { toTrash != nil }, set: { if !$0 { toTrash = nil } }), presenting: toTrash) { n in
            Button(L("Move to the Trash", "In den Papierkorb legen"), role: .destructive) { Task { await model.recycle(n) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { n in
            Text(L("“\(DiskMapText.short(n.path))” (\(DiskText.gb(n.kb))) goes to the Trash. Nothing is deleted: the space comes back only when you empty the Trash, and until then you can put it back.",
                   "„\(DiskMapText.short(n.path))“ (\(DiskText.gb(n.kb))) kommt in den Papierkorb. Gelöscht wird nichts: Der Platz wird erst frei, wenn du den Papierkorb leerst, bis dahin lässt es sich zurücklegen."))
        }
    }

    @ViewBuilder private func content(_ m: DiskMap) -> some View {
        // The volume against what was measured: the rest is explained, not hidden.
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Data volume in use", "Belegt auf dem Daten-Volume")); Spacer(); Text(DiskText.gb(m.dataKB)).monospacedDigit().bold()
            }
            HStack {
                Text(L("Found in folders", "In Ordnern gefunden")); Spacer(); Text(DiskText.gb(m.measuredKB)).monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Not in readable folders", "Nicht in lesbaren Ordnern"))
                    Text(L("macOS update snapshots (\(m.snapshots)), files of other users that cannot be read, APFS clones counted twice, system data. Installing the pending macOS update frees its snapshot.",
                           "macOS-Update-Snapshots (\(m.snapshots)), nicht lesbare Dateien anderer Benutzer, doppelt gezählte APFS-Klone, Systemdaten. Das anstehende macOS-Update installieren gibt seinen Snapshot frei."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("≈ " + DiskText.gb(m.restKB)).monospacedDigit()
            }
            if let age = m.ageSec, m.cached == true {
                Text(L("Searched \(age / 60) min ago", "Vor \(age / 60) Min. durchsucht")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))

        // The tree: the roots, then each folder's biggest children on a click.
        let top = m.nodes.first?.kb ?? 1
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.tree.roots) { n in tree(n, top, 0) }
        }

        if let pt = m.prevTime, !model.grown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Grew since the last scan", "Gewachsen seit dem letzten Scan"), systemImage: "arrow.up.right").font(.headline)
                Text(L("Compared with the scan of ", "Verglichen mit dem Scan von ") + Date(timeIntervalSince1970: TimeInterval(pt)).formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(uiLocale)))
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 24)
                ForEach(model.grown) { n in
                    HStack {
                        Text(DiskMapText.short(n.path)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(DiskMapText.plus(n.deltaKB ?? 0)).monospacedDigit().foregroundStyle(Color.warningText)
                        Text(DiskText.gb(n.kb)).monospacedDigit().frame(width: 70, alignment: .trailing)
                        reveal(n.path)
                    }
                    .padding(.leading, 24)
                }
            }
        }

        if !m.runtimes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Simulator runtimes", "Simulator-Runtimes"), systemImage: "iphone").font(.headline)
                ForEach(m.runtimes) { r in
                    HStack { Text(r.name); Spacer(); Text(DiskText.gb(r.kb)).monospacedDigit() }.padding(.leading, 24)
                }
                Text(L("All but the newest per platform go with \"Older simulator runtimes\" above.", "Alle bis auf die neueste je Plattform räumt „Ältere Simulator-Runtimes“ oben."))
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 24)
            }
        }
        if !m.bigFiles.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Files of 2 GB and more", "Dateien ab 2 GB"), systemImage: "doc").font(.headline)
                ForEach(showAll ? m.bigFiles : Array(m.bigFiles.prefix(10))) { f in
                    HStack {
                        Text(DiskMapText.short(f.path)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if f.atime > 0 {
                            Text(L("used ", "genutzt ") + Date(timeIntervalSince1970: TimeInterval(f.atime)).formatted(.relative(presentation: .named).locale(uiLocale)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(DiskText.gb(f.kb)).monospacedDigit()
                        reveal(f.path)
                    }
                    .padding(.leading, 24)
                }
                if m.bigFiles.count > 10 {
                    Button(showAll ? L("Fewer", "Weniger") : L("All \(m.bigFiles.count)", "Alle \(m.bigFiles.count)")) { showAll.toggle() }
                        .buttonStyle(.link).padding(.leading, 24)
                }
            }
        }
    }

    private func reveal(_ path: String) -> some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: { Image(systemName: "magnifyingglass") }
            .buttonStyle(.borderless)
            .help(L("Show in Finder", "Im Finder zeigen"))
            .accessibilityLabel(L("Show \(Demo.file((path as NSString).lastPathComponent)) in Finder", "\(Demo.file((path as NSString).lastPathComponent)) im Finder zeigen"))
    }

    /// The cleanup that fits the folder's kind: a `disk clear` category, the plan of the button, or the Trash.
    @ViewBuilder private func actionButton(_ n: DiskMap.Node) -> some View {
        switch DiskMapText.action(n) {
        case .clear(let id)?:
            if disk.clearing == id {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")).frame(width: 130, alignment: .trailing)
            } else {
                Button(L("Clean up …", "Aufräumen …")) { if id == "caches" { pickingCaches = true } else { toClear = id } }
                    .controlSize(.small).frame(width: 130, alignment: .trailing)
                    .disabled(disk.clearing != nil || disk.freeing)
                    .accessibilityLabel(L("Clean up \(DiskMapText.short(n.path))", "\(DiskMapText.short(n.path)) aufräumen"))
                    .help(DiskText.clearWhat(id))
            }
        case .plan?:
            Button(L("Free space …", "Platz freigeben …")) { Task { if await disk.prepare(atMap: true) { confirmingPlan = true } } }
                .controlSize(.small).frame(width: 130, alignment: .trailing)
                .disabled(disk.freeBlocked)
                .help(L("Shows what the button frees, old ones of these included, and asks first.", "Zeigt, was der Knopf freigibt, alte davon eingeschlossen, und fragt vorher."))
        case .trash?:
            Button(L("Move to the Trash …", "In den Papierkorb …")) { toTrash = n }
                .controlSize(.small).frame(width: 130, alignment: .trailing)
                .accessibilityLabel(L("Move \(DiskMapText.short(n.path)) to the Trash", "\(DiskMapText.short(n.path)) in den Papierkorb legen"))
        case nil:
            Color.clear.frame(width: 130, height: 1)
        }
    }

    private func tree(_ n: DiskMap.Node, _ top: Int, _ depth: Int) -> AnyView {
        let kids = model.tree.children[n.path] ?? []
        let open = expanded.contains(n.path)
        let info = DiskMapText.kind(n.kind)
        return AnyView(VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    if open { expanded.remove(n.path) } else { expanded.insert(n.path) }
                } label: {
                    Image(systemName: kids.isEmpty ? "circle.fill" : (open ? "chevron.down" : "chevron.right"))
                        .font(kids.isEmpty ? .system(size: 4) : .caption).frame(width: 14)
                }
                .buttonStyle(.plain).disabled(kids.isEmpty)
                .accessibilityLabel(open ? L("Collapse folder \(Demo.file((n.path as NSString).lastPathComponent))", "Ordner \(Demo.file((n.path as NSString).lastPathComponent)) zuklappen")
                                    : L("Expand folder \(Demo.file((n.path as NSString).lastPathComponent))", "Ordner \(Demo.file((n.path as NSString).lastPathComponent)) aufklappen"))
                .accessibilityValue(open ? L("expanded", "aufgeklappt") : L("collapsed", "zugeklappt"))
                .accessibilityHidden(kids.isEmpty)
                VStack(alignment: .leading, spacing: 1) {
                    Text(depth == 0 ? DiskMapText.short(n.path) : Demo.file((n.path as NSString).lastPathComponent)).lineLimit(1).truncationMode(.middle)
                    if let i = info {
                        Text(i.hint.isEmpty ? i.title : i.title + " · " + i.hint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                // A bar for the size, against the biggest folder.
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.5))
                        .frame(width: max(2, g.size.width * CGFloat(n.kb) / CGFloat(max(top, 1))))
                }
                .frame(width: 80, height: 6)
                if let d = n.deltaKB, d >= DiskMap.grewKB {
                    Text(DiskMapText.plus(d)).font(.caption).monospacedDigit().foregroundStyle(Color.warningText)
                        .help(L("Grew since the last scan", "Gewachsen seit dem letzten Scan"))
                }
                Text(DiskText.gb(n.kb)).monospacedDigit().frame(width: 70, alignment: .trailing)
                reveal(n.path)
                actionButton(n)
            }
            .padding(.leading, CGFloat(depth) * 18)
            if open { ForEach(kids) { k in tree(k, top, depth + 1) } }
        })
    }
}
