// Deploy Center — Work left behind in local checkouts and worktrees (uncommitted changes, commits on no remote),
// for example after a session was archived by mistake. The list comes from `deploys repos stranded --json`
// (lib/stranded.sh), scanned once an hour in the background. Rescuing one folder is a click and a confirmation: its
// changes go to a new branch and a draft pull request (`deploys repos rescue <folder> --yes`); the folder is not changed.

import AppKit
import SwiftUI

struct StrandedReport: Decodable, Equatable {
    struct Item: Decodable, Equatable, Identifiable {
        let path: String
        let name: String
        let repoName: String
        let branch: String
        let changed: Int
        let unpushed: Int
        let idleHours: Int
        let session: String
        let title: String
        let `class`: String
        /// Set when the folder was rescued before (`deploys repos rescue --yes`): branch, pull request, and whether it changed since.
        var rescued: Rescued? = nil
        var id: String { path }
    }
    struct Rescued: Decodable, Equatable {
        let branch: String
        let pr: String?
        let newSince: Bool?
    }
    struct Summary: Decodable, Equatable { let folders: Int; let archived: Int; let noSession: Int; let files: Int; let unpushed: Int }
    let items: [Item]
    let summary: Summary
    /// Set when the scan did not run (the Mac was overloaded): not a fresh look, so it changes no notification state.
    let skipped: String?
}

struct StrandedPlan: Decodable {
    let branch: String
    let base: String
    let visibility: String
    let files: Int
    let unpushed: Int
    let problems: [String]
    let state: String
    let note: String
    let pr: String?
}

enum StrandedText {
    static func summary(_ r: StrandedReport) -> String {
        L("Left-behind work: \(r.summary.folders) folders (\(r.summary.archived) from archived sessions)",
          "Liegengebliebene Arbeit: \(r.summary.folders) Ordner (\(r.summary.archived) aus archivierten Sitzungen)")
    }

    static func what(_ i: StrandedReport.Item) -> String {
        var p: [String] = []
        if i.changed > 0 { p.append(L(plural(i.changed, "file", "files"), plural(i.changed, "Datei", "Dateien"))) }
        if i.unpushed > 0 { p.append(L("\(i.unpushed) unpushed", "\(i.unpushed) nicht gepusht")) }
        return p.joined(separator: ", ")
    }

    /// What to tell about folders of archived sessions: one note; with several, the first three names and how many more.
    static func note(_ fresh: [StrandedReport.Item]) -> (title: String, body: String)? {
        guard let f = fresh.first else { return nil }
        if fresh.count == 1 {
            return (L("Work left in an archived session", "Arbeit in einer archivierten Sitzung liegen geblieben"),
                    L("\(Demo.mask(f.name)): \(what(f)). Rescue it as a draft pull request from the menu.",
                      "\(Demo.mask(f.name)): \(what(f)). Im Menü als Entwurfs-PR retten."))
        }
        var names = fresh.prefix(3).map { Demo.mask($0.name) }.joined(separator: ", ")
        if fresh.count > 3 { names += L(" and \(fresh.count - 3) more", " und \(fresh.count - 3) weitere") }
        return (L("Work left in \(fresh.count) archived sessions", "Arbeit in \(fresh.count) archivierten Sitzungen liegen geblieben"),
                L("\(names). Rescue them as draft pull requests from the menu.", "\(names). Im Menü als Entwurfs-PR retten."))
    }

    static func line(_ i: StrandedReport.Item) -> String {
        let tag = i.class == "archived" ? L("archived", "archiviert") : (i.class == "no-session" ? L("no session", "keine Sitzung") : L("idle", "untätig"))
        return "\(Demo.mask(i.name)) (\(Demo.mask(i.repoName))) – \(what(i)) – \(tag), \(LocalSessionsText.age(i.idleHours * 60))\(rescuedNote(i))"
    }

    /// Folders of the sessions with these titles whose work is not safe yet (not rescued, or changed since).
    static func left(_ items: [StrandedReport.Item], titles: Set<String>) -> [StrandedReport.Item] {
        items.filter { !$0.title.isEmpty && titles.contains($0.title) && ($0.rescued == nil || $0.rescued?.newSince == true) }
    }

    /// The reminder in the question before finished sessions are archived; nil when nothing is left behind.
    static func beforeArchive(_ left: [StrandedReport.Item]) -> String? {
        guard !left.isEmpty else { return nil }
        let names = left.prefix(5).map { Demo.mask($0.name) }.joined(separator: ", ")
        return L("Still holds work nobody pushed: \(names). Save it first (menu: Left-behind work).",
                 "Hier liegt noch Arbeit, die niemand gepusht hat: \(names). Vorher sichern (Menü: Liegengebliebene Arbeit).")
    }

    /// " – rescued, open the pull request" for a folder that was rescued before; the folder itself is not changed by a rescue,
    /// so this is what tells the list it is already safe. New changes since then are said, because they are not in the branch.
    static func rescuedNote(_ i: StrandedReport.Item) -> String {
        guard let r = i.rescued else { return "" }
        let base = r.pr == nil ? L("rescued, open a pull request", "gerettet, PR öffnen") : L("rescued, pull request open", "gerettet, PR offen")
        let more = r.newSince == true ? L(", new changes since", ", seitdem Neues") : ""
        return " – \(base)\(more)"
    }

    /// The pull request of a rescue, only when it is an https address.
    static func prURL(_ i: StrandedReport.Item) -> URL? {
        guard let s = i.rescued?.pr, let u = URL(string: s), u.scheme == "https" else { return nil }
        return u
    }
}

@MainActor
final class StrandedMonitor: ObservableObject {
    static let shared = StrandedMonitor()
    @Published private(set) var report: StrandedReport?
    @Published private(set) var message: String?
    @Published private(set) var scanning = false
    @Published private(set) var scanError: String?
    /// Folders being rescued right now: the menu entry is locked and says so, a second click cannot start a parallel push.
    @Published private(set) var rescuing: Set<String> = []
    private var task: Task<Void, Never>?
    /// Archived folders already told about (not every folder: an idle one that gets archived later is news).
    private let seenKey = "strandedToldArchived"

    /// The last result at once (no git), then a full scan every hour.
    func start() {
        guard task == nil else { return }
        // The row menu's "Local folder" needs the checkouts before the menu opens.
        Task { await LocalCheckouts.shared.loadIfOld() }
        task = Task { [weak self] in
            if let r = try? await Tool.json(["repos", "stranded", "--cached", "--json"], as: StrandedReport.self, timeout: 30) { self?.report = r }
            while !Task.isCancelled {
                await self?.scan(maxAge: 50)
                await LocalCheckouts.shared.loadIfOld()
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
    }

    func scan(maxAge: Int = 0) async {
        guard !scanning else { return }
        scanning = true; defer { scanning = false }
        let r: StrandedReport
        let reuse = maxAge > 0 ? ["--max-age", String(maxAge)] : []
        do { r = try await Tool.json(["repos", "stranded", "--json"] + reuse, as: StrandedReport.self, timeout: 900) }
        catch {
            scanError = L("Could not check for left-behind work: ", "Liegengebliebene Arbeit ließ sich nicht prüfen: ")
                + LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription)
            return
        }
        scanError = nil
        if r != report { report = r }
        if r.skipped == nil { tell(r) }
    }

    /// A notification for a folder from an archived session that is new in the list; the first scan is silent.
    private func tell(_ r: StrandedReport) {
        let d = UserDefaults.standard
        let first = d.object(forKey: seenKey) == nil
        let archived = r.items.filter { $0.class == "archived" }
        let listed = Set(archived.map(\.path))
        let told = (d.stringArray(forKey: seenKey) ?? []).filter(listed.contains)
        let fresh = archived.filter { !told.contains($0.path) }
        let key = seenKey
        guard !first, d.object(forKey: "sessionNotifications") as? Bool ?? true, let note = StrandedText.note(fresh) else {
            d.set(Array(listed), forKey: key)
            return
        }
        d.set(told, forKey: key)
        // Remembered only once delivered: what quiet hours or a Focus hold back comes with a later scan.
        let paths = fresh.map(\.path)
        Notify.remind(note.title, note.body, id: "stranded-" + (paths.count == 1 ? paths[0] : "group")) { sent in
            if sent { d.set((d.stringArray(forKey: key) ?? []) + paths, forKey: key) }
        }
    }

    /// Rescue one folder: first what would happen, then the person says yes.
    func rescue(_ i: StrandedReport.Item) async {
        guard !rescuing.contains(i.path) else { return }
        rescuing.insert(i.path)
        defer { rescuing.remove(i.path) }
        let plan: StrandedPlan
        do { plan = try await Tool.json(["repos", "rescue", i.path, "--json"], as: StrandedPlan.self, timeout: 120) }
        catch { fail(error, i); return }
        let a = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        guard plan.state == "plan" else {
            a.messageText = plan.state == "refused" ? L("Not rescued", "Nicht gerettet") : L("Nothing to do", "Nichts zu tun")
            a.informativeText = ([plan.note] + plan.problems).joined(separator: "\n")
            a.runModal(); return
        }
        a.messageText = L("Rescue “\(Demo.mask(i.name))” as a draft pull request?", "„\(Demo.mask(i.name))“ als Entwurfs-PR retten?")
        var t = L("\(StrandedText.what(i)) go to the new branch \(plan.branch) on origin, with a draft pull request into \(plan.base). The folder itself is not changed. A pull request can start CI.",
                  "\(StrandedText.what(i)) kommen auf den neuen Branch \(plan.branch) auf origin, mit einer Entwurfs-PR nach \(plan.base). Der Ordner selbst bleibt unverändert. Eine PR kann CI starten.")
        if plan.visibility == "PUBLIC" { t += "\n\n" + L("This repository is PUBLIC: pushing publishes this work.", "Dieses Repository ist ÖFFENTLICH: Pushen veröffentlicht diese Arbeit.") }
        if plan.visibility == "UNKNOWN" { t += "\n\n" + L("The visibility of this repository could not be read (gh): it may be public.", "Die Sichtbarkeit dieses Repositorys ließ sich nicht lesen (gh): Es könnte öffentlich sein.") }
        a.informativeText = t
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Push and open draft PR", "Pushen und Entwurfs-PR öffnen"))
        guard a.runModal() == .alertSecondButtonReturn else { return }
        do {
            let r = try await Tool.json(["repos", "rescue", i.path, "--yes", "--json"], as: StrandedPlan.self, timeout: 300)
            message = r.note
            // A file that must not go out may have appeared while the question was open: the list is shown here too.
            if r.state == "refused" {
                let b = NSAlert()
                b.messageText = L("Not rescued", "Nicht gerettet")
                b.informativeText = ([r.note] + r.problems).joined(separator: "\n")
                b.runModal()
            }
            if let pr = r.pr, let u = URL(string: pr), u.scheme == "https" { NSWorkspace.shared.open(u) }
        } catch { fail(error, i) }
        await scan()
    }

    /// A failed plan or push is shown at once (an alert), not only as a grey line in a menu that has to be opened again.
    private func fail(_ error: Error, _ i: StrandedReport.Item) {
        let text = LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription)
        message = text
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = L("Not rescued", "Nicht gerettet")
        a.informativeText = "\(Demo.mask(i.name)): \(Demo.mask(text))"
        a.runModal()
    }
}

struct StrandedMenuSection: View {
    @ObservedObject var mon = StrandedMonitor.shared

    var body: some View {
        if let r = mon.report, r.summary.folders > 0 {
            Menu(StrandedText.summary(r)) {
                Text(L("Uncommitted changes or commits on no remote, oldest first within each group.",
                       "Nicht committete Änderungen oder Commits auf keinem Remote, je Gruppe die ältesten zuerst."))
                Divider()
                ForEach(r.items.prefix(20)) { i in
                    Menu(StrandedText.line(i)) {
                        if let u = StrandedText.prURL(i) {
                            Button(L("Open the pull request", "Pull Request öffnen")) { NSWorkspace.shared.open(u) }
                        }
                        Button(mon.rescuing.contains(i.path) ? L("Rescuing …", "Rette …") : i.rescued == nil ? L("Rescue as a draft pull request …", "Als Entwurfs-PR retten …") : (i.rescued?.newSince == true ? L("Rescue the new changes …", "Neues retten …") : L("Rescue again …", "Erneut retten …"))) { Task { await mon.rescue(i) } }
                            .disabled(mon.rescuing.contains(i.path))
                        Button(L("Let Claude finish it", "Von Claude fertigstellen lassen")) { ClaudeOpen.open(prompt: ClaudeOpen.finishPrompt(i)) }
                        Button(L("Open in Terminal", "Im Terminal öffnen")) { ClaudeOpen.openInTerminal(i.path) }
                        Button(L("Show in Finder", "Im Finder zeigen")) { ClaudeOpen.showInFinder(i.path) }
                    }
                }
                if r.items.count > 20 {
                    Text(L("\(r.items.count - 20) more: deploys repos stranded", "\(r.items.count - 20) weitere: deploys repos stranded")).font(.caption)
                }
                Divider()
                Button(mon.scanning ? L("Checking …", "Prüfe …") : L("Check now", "Jetzt prüfen")) { Task { await mon.scan() } }.disabled(mon.scanning)
                Text(L("Asks first. Nothing is pushed without your click.", "Fragt vorher. Ohne deinen Klick wird nichts gepusht.")).font(.caption)
            }
            if let m = mon.message { Text(Demo.mask(m)).font(.caption).foregroundStyle(.secondary) }
        }
        if let e = mon.scanError { Text(Demo.mask(e)).font(.caption).foregroundStyle(.secondary) }
    }
}
