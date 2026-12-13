import SwiftUI
import QuickLookThumbnailing

/// `deploys disk large --json`: the biggest single files under the home folder.
struct DiskLarge: Decodable {
    struct File: Decodable, Identifiable {
        let path: String; let name: String; let kb: Int; let kind: String; let group: String
        let modified: Int?; let opened: Int?
        var id: String { path }
        /// The later of last opened and last modified.
        var lastTouched: Date? { [opened, modified].compactMap { $0 }.max().map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    }
    let minMB: Int
    var files: [File]
    let cached: Bool?
    let ageSec: Int?
}

/// `deploys disk apps --json`: every app with its size, last use and what is outside its bundle.
struct DiskApps: Decodable {
    struct App: Decodable, Identifiable {
        let path: String; let name: String; let bundleId: String; let version: String; let kb: Int
        let lastUsed: Int?; let folder: String
        struct Extra: Decodable { let path: String; let kb: Int }
        var extrasKB: Int; var extras: [Extra]
        let unused: Bool; var duplicate: Bool; var duplicates: [String]
        var id: String { path }
        var lastUsedDate: Date? { lastUsed.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    }
    let unusedDays: Int
    var apps: [App]
    let cached: Bool?
    let ageSec: Int?
}

enum DiskLargeText {
    static let kinds = ["video", "image", "archive", "disk-image", "model", "app-data", "other"]
    static let groups = ["downloads", "movies", "documents", "desktop", "other"]

    static func kind(_ k: String) -> String {
        switch k {
        case "video": return L("Videos", "Videos")
        case "image": return L("Images", "Bilder")
        case "archive": return L("Archives", "Archive")
        case "disk-image": return L("Disk images and installers", "Disk-Images und Installer")
        case "model": return L("AI models", "KI-Modelle")
        case "app-data": return L("App data", "App-Daten")
        default: return L("Other", "Andere")
        }
    }
    static func kindIcon(_ k: String) -> String {
        switch k {
        case "video": return "film"
        case "image": return "photo"
        case "archive": return "archivebox"
        case "disk-image": return "externaldrive"
        case "model": return "cpu"
        case "app-data": return "gearshape.2"
        default: return "doc"
        }
    }
    static func group(_ g: String) -> String {
        switch g {
        case "downloads": return L("Downloads", "Downloads")
        case "movies": return L("Movies", "Filme")
        case "documents": return L("Documents", "Dokumente")
        case "desktop": return L("Desktop", "Schreibtisch")
        default: return L("Elsewhere", "Woanders")
        }
    }
    /// "1.2 GB" from 1 GB on, else "350 MB".
    static func size(_ kb: Int) -> String {
        DiskText.size(kb)
    }
    static func date(_ d: Date?) -> String {
        guard let d else { return L("unknown", "unbekannt") }
        let f = RelativeDateTimeFormatter(); f.locale = uiLocale; f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
    /// The folder a file lies in, from the home folder.
    static func folder(_ p: String) -> String { DiskMapText.short((p as NSString).deletingLastPathComponent) }
}

@MainActor
final class DiskLargeModel: ObservableObject {
    static let shared = DiskLargeModel()
    @Published var large: DiskLarge?
    @Published var apps: DiskApps?
    @Published var loadingFiles = false
    @Published var loadingApps = false
    @Published var filesError: String?
    @Published var filesDone: String?
    @Published var appsError: String?
    @Published var appsDone: String?

    /// Everything moved to the Trash in this run of the app: a search that started before a move and ends after it
    /// must not bring the row back.
    private var trashed: Set<String> = []
    private func isTrashed(_ p: String) -> Bool { trashed.contains { p == $0 || p.hasPrefix($0 + "/") } }

    func loadFiles(refresh: Bool) async {
        guard !loadingFiles else { return }
        loadingFiles = true; filesError = nil; defer { loadingFiles = false }
        do {
            var l = try JSONDecoder().decode(DiskLarge.self, from: try await Tool.run(["disk", "large", "--json"] + (refresh ? ["--refresh"] : []), timeout: 3600))
            l.files.removeAll { isTrashed($0.path) }
            large = l
        } catch { filesError = error.localizedDescription }
    }

    func loadApps(refresh: Bool) async {
        guard !loadingApps else { return }
        loadingApps = true; appsError = nil; defer { loadingApps = false }
        do {
            apps = try JSONDecoder().decode(DiskApps.self, from: try await Tool.run(["disk", "apps", "--json"] + (refresh ? ["--refresh"] : []), timeout: 1800))
            reconcile()
        } catch { appsError = error.localizedDescription }
    }

    /// Moves to the Trash, never deletes: until the Trash is emptied it can be put back. Returns the paths that moved,
    /// also when others failed (then `problem` says so).
    private func recycle(_ paths: [String]) async -> (moved: Set<String>, problem: String?) {
        let (moved, err): (Set<String>, Error?) = await withCheckedContinuation { c in
            NSWorkspace.shared.recycle(paths.map { URL(fileURLWithPath: $0) }) { urls, err in
                c.resume(returning: (Set(urls.keys.map { $0.path }), err))
            }
        }
        let problem = err.map { L("Could not move it to the Trash: ", "Ließ sich nicht in den Papierkorb legen: ") + $0.localizedDescription }
        trashed.formUnion(moved)
        if !moved.isEmpty {
            reconcile()
            DiskModel.shared.poll()
        }
        return (moved, problem)
    }

    /// Takes what is in the Trash off both lists: files, files inside moved folders, apps and their extras; an app
    /// whose other copy is gone is no longer installed twice.
    private func reconcile() {
        large?.files.removeAll { isTrashed($0.path) }
        guard var d = apps else { return }
        d.apps.removeAll { isTrashed($0.path) }
        let left = Set(d.apps.map(\.path))
        d.apps = d.apps.map { app in
            var x = app
            x.extras.removeAll { isTrashed($0.path) }
            x.extrasKB = x.extras.reduce(0) { $0 + $1.kb }
            x.duplicates.removeAll { !left.contains($0) }
            x.duplicate = !x.duplicates.isEmpty
            return x
        }
        apps = d
    }

    func trash(_ f: DiskLarge.File) async {
        filesError = nil; filesDone = nil
        let r = await recycle([f.path])
        filesError = r.problem
        guard r.moved.contains(f.path) else { return }
        filesDone = L("Moved to the Trash: ", "In den Papierkorb gelegt: ") + f.name
    }

    /// The whole app bundle goes to the Trash as it is (nothing inside it is changed).
    func trash(_ a: DiskApps.App) async {
        appsError = nil; appsDone = nil
        let r = await recycle([a.path])
        appsError = r.problem
        guard r.moved.contains(a.path) else { return }
        appsDone = L("Moved to the Trash: ", "In den Papierkorb gelegt: ") + a.name
    }

    /// Only what lies outside the bundle: its cache and old updater downloads.
    func trashExtras(_ a: DiskApps.App) async {
        appsError = nil; appsDone = nil
        let r = await recycle(a.extras.map(\.path))
        appsError = r.problem
        guard !r.moved.isEmpty, r.problem == nil else { return }
        appsDone = L("Caches of \(a.name) moved to the Trash", "Caches von \(a.name) in den Papierkorb gelegt")
    }
}

/// A file's QuickLook thumbnail (videos, images), else its Finder icon.
struct DiskFileIcon: View {
    let path: String
    let thumbnail: Bool
    @State private var image: NSImage?

    init(path: String, thumbnail: Bool = false) { self.path = path; self.thumbnail = thumbnail }

    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: path))
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: thumbnail && image != nil ? 4 : 0))
            .task(id: path) {
                guard thumbnail else { return }
                let r = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: 72, height: 72),
                                                     scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
                if let t = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { image = t.nsImage }
            }
    }
}

/// A bar for a size against the biggest one shown.
struct DiskSizeBar: View {
    let kb: Int; let maxKB: Int
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule().fill(Color.accentColor.opacity(0.75))
                    .frame(width: max(3, g.size.width * CGFloat(kb) / CGFloat(max(maxKB, 1))))
            }
        }
        .frame(height: 5)
    }
}

/// "Large files & apps": the biggest files and every app, each with its picture, so you can decide what goes.
/// Nothing goes without a click and a question; everything goes to the Trash, never deleted for good.
struct DiskLargeSection: View {
    enum Tab: Hashable { case files, apps }
    @ObservedObject var model = DiskLargeModel.shared
    @State private var tab = Tab.files
    @State private var kind = ""
    @State private var group = ""
    @State private var onlyFlagged = false
    @State private var fileToTrash: DiskLarge.File?
    @State private var appToTrash: DiskApps.App?
    @State private var extrasToTrash: DiskApps.App?

    private var files: [DiskLarge.File] {
        (model.large?.files ?? []).filter { (kind.isEmpty || $0.kind == kind) && (group.isEmpty || $0.group == group) }
    }
    private var apps: [DiskApps.App] {
        (model.apps?.apps ?? []).filter { !onlyFlagged || $0.unused || $0.duplicate }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Large files & apps", "Große Dateien & Apps")).font(.title2.bold())
                Spacer()
                if model.loadingFiles || model.loadingApps { ProgressView().controlSize(.small) }
                Button(L("Search again", "Neu durchsuchen")) {
                    Task { if tab == .files { await model.loadFiles(refresh: true) } else { await model.loadApps(refresh: true) } }
                }
                .disabled(tab == .files ? model.loadingFiles : model.loadingApps)
            }
            Text(L("Your biggest files and your apps, so you can decide yourself what goes. Nothing is deleted: a click moves it to the Trash after a question, and until you empty the Trash you can put it back.",
                   "Deine größten Dateien und deine Apps, damit du selbst entscheidest, was weg kann. Gelöscht wird nichts: Ein Klick legt es nach einer Rückfrage in den Papierkorb, bis zum Leeren lässt es sich zurücklegen."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $tab) {
                Text(L("Large files", "Große Dateien")).tag(Tab.files)
                Text(L("Apps", "Apps")).tag(Tab.apps)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)
            if let e = tab == .files ? model.filesError : model.appsError { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let d = tab == .files ? model.filesDone : model.appsDone { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            switch tab {
            case .files: filesTab
            case .apps: appsTab
            }
        }
        .task { if model.large == nil { await model.loadFiles(refresh: false) } }
        .onChange(of: tab) { _, t in if t == .apps && model.apps == nil { Task { await model.loadApps(refresh: false) } } }
        .alert(L("Move this file to the Trash?", "Diese Datei in den Papierkorb legen?"),
               isPresented: Binding(get: { fileToTrash != nil }, set: { if !$0 { fileToTrash = nil } }), presenting: fileToTrash) { f in
            Button(L("Move to Trash", "In den Papierkorb"), role: .destructive) { Task { await model.trash(f) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { f in
            Text(L("“\(f.name)” (\(DiskLargeText.size(f.kb))) in \(DiskLargeText.folder(f.path)) goes to the Trash. The space comes back when you empty the Trash; until then you can put it back.",
                   "„\(f.name)“ (\(DiskLargeText.size(f.kb))) in \(DiskLargeText.folder(f.path)) kommt in den Papierkorb. Der Platz wird frei, wenn du den Papierkorb leerst; bis dahin lässt sie sich zurücklegen.")
                 + (f.kind == "app-data" ? "\n\n" + L("This file belongs to an app: check first that the app does not need it.", "Diese Datei gehört zu einer App: vorher prüfen, dass die App sie nicht braucht.") : ""))
        }
        .alert(L("Move this app to the Trash?", "Diese App in den Papierkorb legen?"),
               isPresented: Binding(get: { appToTrash != nil }, set: { if !$0 { appToTrash = nil } }), presenting: appToTrash) { a in
            Button(L("Move to Trash", "In den Papierkorb"), role: .destructive) { Task { await model.trash(a) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { a in
            Text(L("“\(a.name)” (\(DiskLargeText.size(a.kb))) in \(DiskMapText.short(a.path)) goes to the Trash as it is. Quit it first. Its settings stay; you can put it back until you empty the Trash.",
                   "„\(a.name)“ (\(DiskLargeText.size(a.kb))) in \(DiskMapText.short(a.path)) kommt unverändert in den Papierkorb. Vorher beenden. Ihre Einstellungen bleiben; bis zum Leeren des Papierkorbs lässt sie sich zurücklegen."))
        }
        .alert(L("Move the caches to the Trash?", "Die Caches in den Papierkorb legen?"),
               isPresented: Binding(get: { extrasToTrash != nil }, set: { if !$0 { extrasToTrash = nil } }), presenting: extrasToTrash) { a in
            Button(L("Move to Trash", "In den Papierkorb"), role: .destructive) { Task { await model.trashExtras(a) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { a in
            Text(L("\(DiskLargeText.size(a.extrasKB)) of \(a.name) outside the app: its cache and old update downloads. The app itself is not touched and builds its cache again.",
                   "\(DiskLargeText.size(a.extrasKB)) von \(a.name) außerhalb der App: ihr Cache und alte Update-Downloads. Die App selbst bleibt unberührt und legt den Cache neu an.")
                 + "\n\n" + a.extras.map { DiskMapText.short($0.path) }.joined(separator: "\n"))
        }
    }

    // MARK: Large files

    @ViewBuilder private var filesTab: some View {
        if let l = model.large {
            let shown = files
            let maxKB = shown.map(\.kb).max() ?? 1
            HStack(spacing: 12) {
                Picker(L("Kind", "Art"), selection: $kind) {
                    Text(L("All kinds", "Alle Arten")).tag("")
                    ForEach(DiskLargeText.kinds, id: \.self) { k in Label(DiskLargeText.kind(k), systemImage: DiskLargeText.kindIcon(k)).tag(k) }
                }
                .frame(maxWidth: 260)
                Picker(L("Folder", "Ordner"), selection: $group) {
                    Text(L("All folders", "Alle Ordner")).tag("")
                    ForEach(DiskLargeText.groups, id: \.self) { g in Text(DiskLargeText.group(g)).tag(g) }
                }
                .frame(maxWidth: 220)
                Spacer()
            }
            HStack {
                Text(L("\(shown.count) files of \(l.minMB) MB and more", "\(shown.count) Dateien ab \(l.minMB) MB")).font(.headline)
                Spacer()
                Text(DiskLargeText.size(shown.reduce(0) { $0 + $1.kb })).font(.headline).monospacedDigit()
            }
            if shown.isEmpty {
                Text(L("No large files here.", "Hier keine großen Dateien.")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { f in
                        fileRow(f, maxKB: maxKB)
                        Divider()
                    }
                }
            }
            if let age = l.ageSec, l.cached == true {
                Text(L("Searched \(age / 60) min ago", "Vor \(age / 60) Min. durchsucht")).font(.caption).foregroundStyle(.secondary)
            }
        } else if model.loadingFiles {
            ProgressView(L("Looking for large files … (can take some minutes)", "Suche große Dateien … (kann einige Minuten dauern)"))
        }
    }

    private func fileRow(_ f: DiskLarge.File, maxKB: Int) -> some View {
        HStack(spacing: 10) {
            DiskFileIcon(path: f.path, thumbnail: f.kind == "video" || f.kind == "image")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(f.name).lineLimit(1).truncationMode(.middle).font(.body.weight(.medium))
                    Text(DiskLargeText.kind(f.kind)).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                Text(DiskLargeText.folder(f.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                DiskSizeBar(kb: f.kb, maxKB: maxKB)
            }
            VStack(alignment: .trailing, spacing: 3) {
                Text(DiskLargeText.size(f.kb)).monospacedDigit().bold()
                Text(DiskLargeText.date(f.lastTouched)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 110, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(L("Show in Finder", "Im Finder zeigen"))
                .accessibilityLabel(L("Show \(f.name) in Finder", "\(f.name) im Finder zeigen"))
            Button { fileToTrash = f } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(Color.dangerText).help(L("Move to Trash …", "In den Papierkorb …"))
                .accessibilityLabel(L("Move \(f.name) to the Trash", "\(f.name) in den Papierkorb legen"))
        }
        .padding(.vertical, 6)
    }

    // MARK: Apps

    @ViewBuilder private var appsTab: some View {
        if let d = model.apps {
            let shown = apps
            let maxKB = shown.map(\.kb).max() ?? 1
            HStack {
                Toggle(L("Only unused or installed twice", "Nur ungenutzte oder doppelte"), isOn: $onlyFlagged)
                Spacer()
            }
            HStack {
                Text(shown.count == 1 ? L("1 app", "1 App") : L("\(shown.count) apps", "\(shown.count) Apps")).font(.headline)
                Spacer()
                Text(DiskLargeText.size(shown.reduce(0) { $0 + $1.kb })).font(.headline).monospacedDigit()
            }
            if shown.isEmpty {
                Text(L("No apps to show.", "Keine Apps anzuzeigen.")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { a in
                        appRow(a, maxKB: maxKB, days: d.unusedDays)
                        Divider()
                    }
                }
            }
            Text(L("An app goes to the Trash as a whole; nothing inside it is changed, so its signature stays intact. “Caches” are only files outside the app that it builds again.",
                   "Eine App kommt als Ganzes in den Papierkorb; in ihr wird nichts geändert, ihre Signatur bleibt also gültig. „Caches“ sind nur Dateien außerhalb der App, die sie neu anlegt."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let age = d.ageSec, d.cached == true {
                Text(L("Looked \(age / 60) min ago", "Vor \(age / 60) Min. nachgesehen")).font(.caption).foregroundStyle(.secondary)
            }
        } else if model.loadingApps {
            ProgressView(L("Measuring the apps …", "Apps werden vermessen …"))
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.15)))
    }

    private func appRow(_ a: DiskApps.App, maxKB: Int, days: Int) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(a.name).lineLimit(1).font(.body.weight(.medium))
                    if !a.version.isEmpty { Text(a.version).font(.caption).foregroundStyle(.secondary) }
                    if a.unused { badge(L("unused \(days) days", "\(days) Tage ungenutzt"), .orange) }
                    if a.duplicate { badge(L("installed twice", "doppelt installiert"), .purple) }
                }
                Text(DiskMapText.short(a.path)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                DiskSizeBar(kb: a.kb, maxKB: maxKB)
            }
            VStack(alignment: .trailing, spacing: 3) {
                Text(DiskLargeText.size(a.kb)).monospacedDigit().bold()
                Text(a.lastUsedDate == nil ? L("last use unknown", "Nutzung unbekannt") : DiskLargeText.date(a.lastUsedDate))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 120, alignment: .trailing)
            if a.extrasKB > 0 {
                Button(L("Caches \(DiskLargeText.size(a.extrasKB)) …", "Caches \(DiskLargeText.size(a.extrasKB)) …")) { extrasToTrash = a }
                    .controlSize(.small)
                    .help(L("Its cache and old update downloads outside the app", "Ihr Cache und alte Update-Downloads außerhalb der App"))
                    .accessibilityLabel(L("Move the caches of \(a.name) to the Trash", "Caches von \(a.name) in den Papierkorb legen"))
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.path)]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(L("Show in Finder", "Im Finder zeigen"))
                .accessibilityLabel(L("Show \(a.name) in Finder", "\(a.name) im Finder zeigen"))
            Button { appToTrash = a } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(Color.dangerText).help(L("Move to Trash …", "In den Papierkorb …"))
                .accessibilityLabel(L("Move \(a.name) to the Trash", "\(a.name) in den Papierkorb legen"))
        }
        .padding(.vertical, 6)
    }
}
