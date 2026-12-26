import SwiftUI

/// `deploys clean --json`: what old git worktrees hold and what can go.
struct CleanReport: Decodable {
    struct Item: Decodable { let kind: String; let kb: Int; let repo: String; let path: String; let what: String; var sizeUnknown: Bool? = nil }
    let deleted: Bool?
    let skipped: Bool?
    let freeGB: Int
    let totalKB: Int?
    let freedKB: Int?
    let failed: Int?
    let keptRecent: Int?
    let items: [Item]

    /// What an entry is, as `deploys clean --confirmed` reads it: the same folder as a whole worktree and as
    /// its build output are two different things.
    static func key(_ i: Item) -> String { i.kind + "\t" + i.path + "\t" + i.what }
    static func confirmedList(_ items: [Item]) -> String { items.map(key).joined(separator: "\n") }
    static func same(_ a: [Item], _ b: [Item]) -> Bool { Set(a.map(key)) == Set(b.map(key)) }
}

/// Before a worktree goes: its .env files and the pointers git keeps for it are copied to a private folder, so
/// "removed by mistake" is a copy away, not a loss. Build output is not backed up (it comes back with npm install).
enum CleanBackup {
    /// The worktree items of a report, each once.
    static func worktrees(_ items: [CleanReport.Item]) -> [CleanReport.Item] {
        var seen = Set<String>()
        return items.filter { $0.kind == "worktree" && seen.insert($0.path).inserted }
    }

    /// Top-level `.env`, `.env.local`, … of a folder (not folders, not `.envrc`-style names).
    static func envFiles(in names: [String]) -> [String] {
        names.filter { $0 == ".env" || ($0.hasPrefix(".env.") && !$0.hasSuffix("/")) }.sorted()
    }

    /// A folder name for the backup of one worktree: "<repo>-<last folder>".
/// The `.env*` files of a worktree, also those of a monorepo's packages (apps/web/.env), relative to it.
    static func envFilePaths(root: String) -> [String] {
        let fm = FileManager.default
        func list(_ p: String) -> [String] { (try? fm.contentsOfDirectory(atPath: p)) ?? [] }
        var out = envFiles(in: list(root))
        for group in ["apps", "packages", "services"] {
            for pkg in list(root + "/" + group).sorted() {
                out += envFiles(in: list(root + "/" + group + "/" + pkg)).map { "\(group)/\(pkg)/\($0)" }
            }
        }
        return out
    }

    static func folderName(_ item: CleanReport.Item) -> String {
        let clean = { (s: String) in String(s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "_" }) }
        return clean((item.repo as NSString).lastPathComponent) + "-" + clean((item.path as NSString).lastPathComponent)
    }

    static var folder: URL { AppDirs.support.appendingPathComponent("clean-backup") }
    /// Copies what is worth keeping; returns the backup folder and how many worktrees were saved. Nil when nothing to save.
    static func save(_ items: [CleanReport.Item], now: Date = Date()) async -> (dir: URL, count: Int)? {
        let wts = worktrees(items)
        guard !wts.isEmpty else { return nil }
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        let root = folder.appendingPathComponent(stamp)
        var n = 0, lost = 0
        for w in wts {
            let dir = root.appendingPathComponent(folderName(w))
            let src = URL(fileURLWithPath: w.path)
            var info = "path: \(w.path)\nrepo: \(w.repo)\nbranch: \(w.what)\n"
            for (label, args) in [("head", ["rev-parse", "HEAD"]), ("gitdir", ["rev-parse", "--absolute-git-dir"])] {
                let r = await Tool.exec("/usr/bin/git", ["-C", w.path] + args, timeout: 15)
                info += "\(label): " + String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
            }
            if let d = try? Data(contentsOf: src.appendingPathComponent(".git")), let t = String(data: d, encoding: .utf8) { info += "dotgit: \(t)" }
            do { try PrivateFile.write(Data(info.utf8), to: dir.appendingPathComponent("info.txt")) }
            catch { lost += 1; Log.write("clean backup: could not write (\(error.localizedDescription))"); continue }
            for f in envFilePaths(root: w.path) {
                if let d = try? Data(contentsOf: src.appendingPathComponent(f)) {
                    do { try PrivateFile.write(d, to: dir.appendingPathComponent(f)) }
                    catch { lost += 1; Log.write("clean backup: could not write (\(error.localizedDescription))") }
                }
            }
            n += 1
        }
        if lost > 0 {
            let count = lost
            await MainActor.run {
                Notify.post(L("Backup incomplete", "Sicherung unvollständig"),
                            L("\(count) files could not be written; see the log.", "\(count) Dateien ließen sich nicht schreiben; siehe Log."), failed: true)
            }
        }
        return n > 0 ? (root, n) : nil
    }
}

/// The report by repository, biggest first, each with its folders.
struct CleanRepo: Identifiable {
    let repo: String
    let items: [CleanReport.Item]
    var id: String { repo }
    var name: String { (repo as NSString).lastPathComponent }
    var kb: Int { items.reduce(0) { $0 + $1.kb } }
    /// A folder could not be measured (it counts 0 in `kb`): the sum is a floor.
    var partial: Bool { items.contains { $0.sizeUnknown == true } }
    /// "≥ 1.2 GB" for a sum that leaves a folder out.
    @MainActor static func total(_ kb: Int, partial: Bool) -> String { (partial ? "≥ " : "") + DiskText.gb(kb) }
    static func group(_ items: [CleanReport.Item]) -> [CleanRepo] {
        Dictionary(grouping: items, by: \.repo)
            .map { CleanRepo(repo: $0.key, items: $0.value.sorted { $0.kb > $1.kb }) }
            .sorted { $0.kb != $1.kb ? $0.kb > $1.kb : $0.repo < $1.repo }
    }
}

/// Window "Free Disk Space": a report first; nothing is deleted before the click and the confirmation.
struct DiskCleanView: View {
    @State private var report: CleanReport?
    @State private var busy = false
    @State private var error: String?
    @AppStorage("diskCleanMergedWorktrees") private var worktrees = true
    @State private var confirming = false
    @State private var done: String?
    @State private var checkedAt: Date?
    /// What the running work does now; deleting takes up to an hour and the report stays on screen.
    @State private var step = ""

    private static func gb(_ kb: Int) -> String { DiskText.gb(kb) }

    private var byRepo: [CleanRepo] { CleanRepo.group(report?.items ?? []) }

    var body: some View {
        // Lazy: a section starts its scan when it comes into view, not all of them when the window opens.
        ScrollView { LazyVStack(alignment: .leading, spacing: 12) {
            DiskSpaceSection()
            Divider()
            DiskMapSection()
            Divider()
            DiskIdleSection()
            Divider()
            DiskLargeSection()
            Divider()
            Text(L("Old worktrees", "Alte Worktrees")).font(.title3.bold())
                .onAppear { if report == nil && !busy { Task { await load() } } }
            Text(L("Build output (node_modules, .next, dist …) in git worktrees unchanged for 2 days, and worktrees whose work is merged into main and that have no changes. Code with changes is never touched; branches stay.",
                   "Build-Reste (node_modules, .next, dist …) in Git-Worktrees, die 2 Tage nicht geändert wurden, und Worktrees, deren Arbeit in main ist und die keine Änderungen haben. Code mit Änderungen bleibt immer, Branches bleiben."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(L("Also remove merged worktrees", "Auch gemergte Worktrees entfernen"), isOn: $worktrees)
                .disabled(busy)
                .onChange(of: worktrees) { _, _ in Task { await load() } }
            if let e = error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let d = done { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText) }
            if let r = report {
                HStack {
                    Text(L("Can go: ", "Kann weg: ") + CleanRepo.total(r.totalKB ?? 0, partial: r.items.contains { $0.sizeUnknown == true })).font(.headline)
                    Spacer()
                    Text(L("\(r.freeGB) GB free", "\(r.freeGB) GB frei")).foregroundStyle(.secondary)
                }
                if byRepo.isEmpty {
                    Text(L("No old worktrees to clean up. Turn on \"Also remove merged worktrees\" to include merged ones, or look at the caches above.",
                           "Keine alten Worktrees zum Aufräumen. Schalte „Auch gemergte Worktrees entfernen“ ein, um gemergte einzuschließen, oder sieh dir die Caches oben an."))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    ForEach(byRepo) { row in
                        DisclosureGroup {
                            ForEach(Array(row.items.enumerated()), id: \.offset) { _, i in
                                HStack {
                                    Text(DiskMapText.short(i.path)).font(.callout).lineLimit(1).truncationMode(.middle).help(Demo.text(i.what))
                                    Spacer()
                                    Text(i.sizeUnknown == true ? DiskText.unknown : Self.gb(i.kb)).monospacedDigit()
                                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: i.path)]) } label: { Image(systemName: "magnifyingglass") }
                                        .buttonStyle(.borderless).help(L("Show in Finder", "Im Finder zeigen"))
                                        .accessibilityLabel(L("Show \(Demo.file((i.path as NSString).lastPathComponent)) in Finder", "\(Demo.file((i.path as NSString).lastPathComponent)) im Finder zeigen"))
                                }
                            }
                        } label: {
                            HStack { Text(Demo.mask(row.name)); Spacer(); Text("\(row.items.count)").foregroundStyle(.secondary); Text(CleanRepo.total(row.kb, partial: row.partial)).monospacedDigit().frame(width: 80, alignment: .trailing) }
                        }
                    }
                }
                if let k = r.keptRecent, k > 0 {
                    Text(L("\(k) worktrees changed recently and are left alone.", "\(k) Worktrees wurden kürzlich geändert und bleiben.")).font(.caption).foregroundStyle(.secondary)
                }
            } else if busy {
                ProgressView(L("Looking …", "Wird geprüft …"))
            }
            HStack {
                Button(L("Check again", "Neu prüfen")) { Task { await load() } }.disabled(busy)
                if busy && report != nil { ProgressView().controlSize(.small); Text(step).font(.callout).foregroundStyle(.secondary) }
                if FileManager.default.fileExists(atPath: CleanBackup.folder.path) {
                    // The saved .env copies hold secrets: kept until the person says so.
                    Button(L("Move .env backups to the Trash", ".env-Sicherungen in den Papierkorb")) {
                        do { try FileManager.default.trashItem(at: CleanBackup.folder, resultingItemURL: nil); done = L("The backups are in the Trash.", "Die Sicherungen sind im Papierkorb.") }
                        catch { self.error = error.localizedDescription }
                    }.disabled(busy)
                }
                Spacer()
                Button(L("Delete …", "Löschen …")) { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || (report?.items.isEmpty ?? true))
            }
        }
        .padding(20) }
        .frame(minWidth: 520, minHeight: 640)
        .alert(L("Delete for good?", "Endgültig löschen?"), isPresented: $confirming) {
            Button(L("Delete", "Löschen"), role: .destructive) { Task { await clean() } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            let when = checkedAt.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(uiLocale)) } ?? "?"
            Text(L("Report from \(when): \(Self.gb(report?.totalKB ?? 0)) in \(report?.items.count ?? 0) folders. It is checked again before anything goes; \(CleanBackup.worktrees(report?.items ?? []).count) worktrees get their .env files saved first. Build output comes back with npm install; removed worktrees keep their branch.",
                   "Bericht von \(when): \(Self.gb(report?.totalKB ?? 0)) in \(report?.items.count ?? 0) Ordnern. Er wird vor dem Löschen neu geprüft; \(CleanBackup.worktrees(report?.items ?? []).count) Worktrees bekommen vorher ihre .env-Dateien gesichert. Build-Reste kommen mit npm install zurück, entfernte Worktrees behalten ihren Branch."))
        }
    }

    private func args(_ extra: [String]) -> [String] { ["clean", "--json"] + (worktrees ? ["--worktrees"] : []) + extra }

    private func load() async {
        busy = true; error = nil; defer { busy = false }
        step = L("Checking again …", "Prüfe neu …")
        do { report = try JSONDecoder().decode(CleanReport.self, from: try await Tool.run(args([]), timeout: 1800)); checkedAt = Date() }
        catch { report = nil; self.error = "\(error.localizedDescription)" }
    }

    private func clean() async {
        busy = true; error = nil; defer { busy = false }
        step = L("Checking again …", "Prüfe neu …")
        var failure: String?
        do {
            // Look again first: what was confirmed must still be what goes (a worktree may have got changes since).
            let fresh = try JSONDecoder().decode(CleanReport.self, from: try await Tool.run(args([]), timeout: 1800))
            if !CleanReport.same(fresh.items, report?.items ?? []) {
                report = fresh; checkedAt = Date()
                self.error = L("The list changed since you looked. Check it and press Delete again.", "Die Liste hat sich seit deinem Blick geändert. Prüfe sie und drücke noch einmal Löschen.")
                return
            }
            step = L("Saving .env files …", "Sichere .env …")
            let saved = await CleanBackup.save(fresh.items)
            // A worktree whose .env files could not be saved is not deleted.
            if (saved?.count ?? 0) < CleanBackup.worktrees(fresh.items).count {
                self.error = L("Nothing was deleted: the .env backup failed (disk full?).", "Nichts wurde gelöscht: Die .env-Sicherung ist fehlgeschlagen (Platte voll?).")
                return
            }
            step = L("Deleting …", "Lösche …")
            let r = try await PartialReport.run(CleanReport.self, args(["--yes", "--confirmed"]),
                                                  stdin: CleanReport.confirmedList(fresh.items), timeout: 3600)
            // Counts in "freed this month" and marks the history chart, like the cleanups of the disk panel.
            if let freed = r.freedKB, freed > 0 {
                CleanupLog.record(id: "worktrees", kb: freed)
                let disk = DiskModel.shared
                disk.cleanups.append(Date())
                UserDefaults.standard.set(disk.cleanups.map(\.timeIntervalSince1970), forKey: "diskCleanups")
            }
            done = L("Freed \(Self.gb(r.freedKB ?? 0))", "\(Self.gb(r.freedKB ?? 0)) freigegeben") + ((r.failed ?? 0) > 0 ? L(", \(r.failed!) not removed", ", \(r.failed!) nicht entfernt") : "")
                + (saved.map { L(". .env files of \($0.count) worktrees saved in Application Support/clean-backup.", ". .env-Dateien von \($0.count) Worktrees gesichert in Application Support/clean-backup.") } ?? "")
        } catch { failure = "\(error.localizedDescription)" }
        busy = false
        await load()
        // Set after the new look: load() starts with a clean slate and would drop it at once.
        error = Self.errorToShow(deleting: failure, looking: error)
    }

    /// Why deleting failed stays on screen; else what the look afterwards said.
    nonisolated static func errorToShow(deleting: String?, looking: String?) -> String? { deleting ?? looking }
}

/// Deploy menu → "Free Disk Space …".
struct DiskCleanCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("Free Disk Space …", "Speicher freigeben …")) { openWindow(id: "clean"); NSApp.activate(ignoringOtherApps: true) }
        }
    }
}
