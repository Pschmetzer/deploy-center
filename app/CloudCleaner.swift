// Deploy Center — archives finished Claude cloud sessions (claude.ai/code) on its own, once an hour, for every Claude
// account whose built-in browser the person signed in to once. Each account has its own web view with its own persistent
// cookie store (WKWebsiteDataStore per account id). Deploy Center never sees, stores or types a password or token: the
// person signs in there themselves, and the store keeps the session the way Safari would.
//
// A run loads claude.ai/code in a hidden web view and reads the sidebar. A row is archived only when ALL of these hold:
//   - its status line is exactly "Cloud · Merged/Closed" (German UI: "Gemergt/Geschlossen"), and nothing else is shown
//     (no "Running", no unread answer, no question waiting, no Remote Control or project status);
//   - Deploy Center has seen it in that state for at least 24 hours (the page shows no last-activity time, so this is
//     the idle rule); the first run therefore only records and archives nothing;
//   - `deploys desktop-sessions cloud` does not list an open pull request for it;
//   - its menu does not offer "Unpin" (pinned rows stay);
//   - the menu item clicked reads exactly "Archive"/"Archivieren". Nothing is ever deleted.
// Every archived row goes to cloud-cleaner-journal.jsonl in ~/.config/deploys. Undo: Claude's Archived list → Restore.

import SwiftUI
import AppKit
import WebKit

struct CloudCleanerJournalEntry: Codable, Identifiable, Equatable {
    var id: String { "\(at)-\(session)" }
    let at: Double
    let account: String      // account id (local file only)
    let session: String      // session_… id
    let title: String
    let action: String       // "archived" | "would-archive" (test run)
}

struct CloudCleanerState: Codable, Equatable {
    struct Account: Codable, Equatable {
        var signedIn = false
        var checkedAt: Double?
        var lastRun: Double?
        var lastError: String?
        var waiting = 0                          // eligible rows still inside their 24 h
        var seenAccount: String?                 // the account claude.ai reported when it was not this one (local file only)
        var firstSeenDone: [String: Double] = [:]
        /// Sessions the list showed as running, and when; how many ran when the account last refused another one.
        var runningNow: Int?
        var countedAt: Double?
        var limitSeen: Int?
        var refusedAt: Double?
    }
    var accounts: [String: Account] = [:]
}

/// What the page script reports for one sidebar row.
struct CloudCleanerRow: Decodable, Equatable {
    let id: String
    let title: String
    let lines: [String]
    let flags: [String]

    static let doneStatus: Set<String> = ["Cloud · Merged", "Cloud · Closed", "Cloud · Gemergt", "Cloud · Geschlossen"]
    /// Only the title and a merged/closed cloud status, and no running/unread marker anywhere in the row.
    var finished: Bool {
        lines.count == 2 && lines[0] == title && Self.doneStatus.contains(lines[1]) && flags.isEmpty
    }
    /// Running, busy or waiting for input: never archived, not even on request. An unread answer alone does not count.
    var active: Bool {
        flags.contains { !$0.localizedCaseInsensitiveContains("unread") && !$0.localizedCaseInsensitiveContains("ungelesen") }
    }
    /// Working right now; one that waits for an answer is not.
    var runs: Bool {
        flags.contains { f in f == "busy" || f.localizedCaseInsensitiveContains("running") || f.localizedCaseInsensitiveContains("läuft") }
    }
    /// Finished by the page's own status, or by GitHub: `deploys desktop-sessions cloud` says every pull request of it
    /// is merged or closed ("done"). Never one with an open pull request or one that is running or waiting.
    /// Never one whose pull requests could not be read ("unchecked"): an open one cannot be ruled out.
    func finished(cli: String?) -> Bool {
        cli != "open" && cli != "unchecked" && (finished || (cli == "done" && !active))
    }
}

@MainActor final class CloudCleaner: ObservableObject {
    static let shared = CloudCleaner()
    static let key = "cloudCleaner"                 // on by default; does nothing until an account is signed in
    static let hoursKey = "cloudCleanerMinHours"    // 24; lower only for a test (defaults write)
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var minHours: Double {
        let h = UserDefaults.standard.object(forKey: hoursKey) as? Double ?? 24
        return max(0, h)
    }

    @Published private(set) var state = CloudCleanerState()
    @Published private(set) var journal: [CloudCleanerJournalEntry] = []
    @Published private(set) var running: String?     // account id being cleaned now
    /// Per account id: finished cloud sessions (every PR merged or closed) and those without a PR, from the CLI.
    @Published private(set) var cloudDone: [String: Int] = [:]
    @Published private(set) var cloudNoPR: [String: Int] = [:]
    @Published private(set) var lastNow: String?      // what the last "archive now" did, one line
    private var task: Task<Void, Never>?
    /// When the hourly run last started (for the catch-up after a wake).
    private var lastAutoRun = Date()
    private var signIn: [String: SignInWindow] = [:]

    static var dir: URL { QuitApps.configDir }
    static var stateFile: URL { dir.appendingPathComponent("cloud-cleaner.json") }
    static var journalFile: URL { dir.appendingPathComponent("cloud-cleaner-journal.jsonl") }

    init() { load() }

    func start() {
        ClaudeBridge.shared.start()
        ChromeSignIn.shared.start()
        BalanceConnect.shared.start()
        LoginsOverview.shared.start()
        guard task == nil else { return }
        // The hour of sleep does not count the time the Mac slept: after the wake, an overdue run is made at once.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, CloudCleaner.on, Date().timeIntervalSince(self.lastAutoRun) >= 3300 else { return }
                self.lastAutoRun = Date()
                await self.runAll(test: false)
            }
        }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)   // let the app settle first
            while !Task.isCancelled {
                // Not while the screens are off; on battery, in Low Power Mode or under load the next run comes later (PollPace).
                if CloudCleaner.on {
                    await MainActor.run { self?.lastAutoRun = Date() }
                    if !PollPace.screensAsleep { await self?.runAll(test: false) }
                }
                try? await Task.sleep(nanoseconds: UInt64(3_600 * PollPace.now) * 1_000_000_000)
            }
        }
    }

    // MARK: accounts

    /// The Claude accounts Deploy Center knows from the desktop app (id = account UUID).
    var accounts: [DesktopSessionsSnapshot.ClaudeAccount] {
        DesktopSessionsMonitor.shared.snapshot?.claudeAccounts ?? []
    }
    func signedIn(_ id: String) -> Bool { state.accounts[id]?.signedIn ?? false }

    /// What a page of this account's browser reported: signed in to this account, to another one, or signed out (nil).
    /// The cookie store is kept either way, so a mismatch of ids can be checked without signing in again.
    func markSeen(_ id: String, account who: String?) {
        let now = Date().timeIntervalSince1970
        guard let who else { if signedIn(id) { update(id) { $0.signedIn = false; $0.checkedAt = now } }; return }
        if who.lowercased() == id.lowercased() {
            guard !signedIn(id) || state.accounts[id]?.lastError != nil else { return }
            update(id) { $0.signedIn = true; $0.checkedAt = now; $0.lastError = nil; $0.seenAccount = nil }
        } else {
            // Another account in this browser: this one is no longer signed in there.
            update(id) { $0.signedIn = false; $0.seenAccount = who; $0.checkedAt = now
                $0.lastError = L("claude.ai reports a different account there", "claude.ai meldet dort ein anderes Konto") }
        }
    }
    var archivedLastWeek: Int {
        let since = Date().timeIntervalSince1970 - 7 * 86_400
        return archiveTimes.filter { $0 >= since }.count
    }
    /// Times of every archive entry in the journal file (not only the last 500 entries, which test runs can fill).
    private var archiveTimes: [TimeInterval] = []

    static func store(_ id: String) -> WKWebsiteDataStore? {
        guard let u = UUID(uuidString: id) else { return nil }
        return WKWebsiteDataStore(forIdentifier: u)
    }

    /// Opens the account's own browser window at the claude.ai sign-in page. The person signs in there; the window
    /// closes by itself once the page reports that same account.
    func openSignIn(_ a: DesktopSessionsSnapshot.ClaudeAccount) {
        if let w = signIn[a.id] { w.window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        guard let store = Self.store(a.id) else { return }
        let w = SignInWindow(accountID: a.id, label: Demo.mask(a.label), store: store) { [weak self] result in
            guard let self else { return }
            self.signIn[a.id] = nil
            switch result {
            case .signedIn: self.markSeen(a.id, account: a.id)
            case .otherAccount(let who): self.markSeen(a.id, account: who)
            case .closed: break
            }
        }
        signIn[a.id] = w
        w.show()
    }

    /// Signs the account's built-in browser out: removes its whole cookie store.
    func signOut(_ id: String) async {
        // A run of this account stops first (it would use the store and could write signedIn again).
        stopped.insert(id); defer { stopped.remove(id) }
        while running == id { try? await Task.sleep(nanoseconds: 200_000_000) }
        // A store that a web view still uses cannot be removed: close this account's views first.
        ClaudeBrowser.shared.closeView(id)
        AppBrowser.shared.closeTabs(account: id)
        guard await Self.forget(id) else {
            update(id) { $0.lastError = L("could not sign out: the browser data was not removed. Close the Claude browser and try again",
                                          "Abmelden fehlgeschlagen: die Browserdaten wurden nicht entfernt. Claude-Browser schließen und noch einmal versuchen") }
            return
        }
        ChromeSignIn.shared.forget(id)
        update(id) { $0.signedIn = false; $0.firstSeenDone = [:]; $0.waiting = 0 }
    }
    private static func forget(_ id: String) async -> Bool {
        guard let u = UUID(uuidString: id) else { return false }
        do { try await WKWebsiteDataStore.remove(forIdentifier: u); return true } catch { return false }
    }
    private var stopped: Set<String> = []
    /// The items one by one while `goOn` holds, asked before each: a Sign out ends a loop that is under way.
    static func whileOn<T>(_ items: [T], _ goOn: @escaping () -> Bool) -> AnyIterator<T> {
        var rest = items.makeIterator()
        return AnyIterator { goOn() ? rest.next() : nil }
    }

    // MARK: runs

    /// Every signed-in account, one after the other. `test`: report only, archive nothing.
    @discardableResult
    func runAll(test: Bool) async -> [CloudCleanerJournalEntry] {
        // The whole run is reserved before the first await: a second request cannot slip in while the lists are read.
        guard !busy else { return [] }
        runAllActive = true
        defer { runAllActive = false }
        if accounts.isEmpty { await DesktopSessionsMonitor.shared.refresh() }
        let cli = await cliStates()
        lastNow = prProblem   // said also when nothing is archived; a good run clears an old message
        if cliFailed && !test { return [] }   // open pull requests could not be checked: archive nothing
        var all: [CloudCleanerJournalEntry] = []
        for a in accounts where signedIn(a.id) {
            all += await run(a.id, test: test, cli: cli)
        }
        if unreadable { lastNow = Self.partlyChecked }
        return all
    }
    /// One signed-in account only (`deploys claude cleanup --account`); nothing of any other account is touched.
    @discardableResult
    func runOne(_ id: String, test: Bool) async -> [CloudCleanerJournalEntry] {
        guard !busy, signedIn(id) else { return [] }
        runAllActive = true
        defer { runAllActive = false }
        let cli = await cliStates()
        lastNow = prProblem
        if cliFailed && !test { return [] }
        let made = await run(id, test: test, cli: cli)
        if unreadable { lastNow = Self.partlyChecked }
        return made
    }
    static var notChecked: String {
        L("Pull requests could not be checked; nothing was archived.", "Pull Requests ließen sich nicht prüfen; nichts wurde archiviert.")
    }
    static var partlyChecked: String {
        L("Pull requests not checkable (sign in with gh); those sessions were not archived.",
          "Pull Requests nicht prüfbar (gh anmelden); diese Sitzungen wurden nicht archiviert.")
    }
    /// The last lookup could not read every repository.
    private(set) var unreadable = false
    private var runAllActive = false
    /// A cleanup (all accounts, or one) is under way or reserved.
    var busy: Bool { running != nil || runAllActive }

    /// session id → "open" | "done" | "nopr" | "unchecked" from `deploys desktop-sessions cloud --json` (empty when
    /// it fails). Also refreshes the per-account counts the panel shows.
    @discardableResult
    func cliStates() async -> [String: String] {
        guard let d = try? await Tool.run(["desktop-sessions", "cloud", "--json"], timeout: 120),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["sessions"] as? [[String: Any]] else {
            cliFailed = true; prProblem = CloudCleanerText.prProblem(failed: true, unchecked: 0)
            return [:]
        }
        let unchecked = Set(o["unchecked"] as? [String] ?? [])
        cliFailed = false; prProblem = CloudCleanerText.prProblem(failed: false, unchecked: unchecked.count)
        var m: [String: String] = [:], done: [String: Int] = [:], nopr: [String: Int] = [:]
        // Sessions of repositories gh could not read: an open pull request cannot be ruled out, so they count as open.
        let bad = Set(o["unreadable"] as? [String] ?? [])
        unreadable = !bad.isEmpty
        for i in bad { m[i] = "open" }
        for x in s {
            guard let i = x["id"] as? String, let st = x["state"] as? String, !bad.contains(i) else { continue }
            m[i] = st
            if (x["gone"] as? Bool) == true || unchecked.contains(i) { continue }
            let a = (x["account"] as? String ?? "").lowercased()
            if st == "done" { done[a, default: 0] += 1 } else if st == "nopr" { nopr[a, default: 0] += 1 }
        }
        for i in unchecked { m[i] = "unchecked" }
        cloudDone = done; cloudNoPR = nopr
        return m
    }
    /// The last pull-request lookup failed (timeout, bad JSON): without it nothing is archived, as an open PR cannot be ruled out.
    private(set) var cliFailed = false
    /// Why pull requests could not be checked (all or some repos); nil when every one could.
    @Published private(set) var prProblem: String?
    func doneCount(_ id: String) -> Int { cloudDone[id.lowercased()] ?? 0 }
    func noPRCount(_ id: String) -> Int { cloudNoPR[id.lowercased()] ?? 0 }

    /// On request, after the person confirmed: archives every finished cloud session of this account now, without the
    /// 24-hour wait and even when an answer is unread. Pinned, running, waiting and open-PR sessions stay.
    func archiveNow(_ id: String) async {
        guard !busy else { return }
        running = id
        defer { running = nil }
        let cli = await cliStates()
        if cliFailed {
            lastNow = prProblem
            return
        }
        let res: (Int, Int, Int)? = await withPage(id) { page, scan in
            let due = scan.rows.filter { $0.finished(cli: cli[$0.id]) }
            var ok = 0, pinned = 0, failed = 0, entries: [CloudCleanerJournalEntry] = []
            for r in Self.whileOn(due, { !self.stopped.contains(id) }) {
                let x = await page.archive(r.id, title: r.title, allowedFlags: r.flags)
                if x == "archived" {
                    ok += 1
                    entries.append(.init(at: Date().timeIntervalSince1970, account: id, session: r.id, title: r.title, action: "archived"))
                } else if x == "pinned" { pinned += 1 } else { failed += 1 }
            }
            self.append(entries)
            self.update(id) { a in for e in entries { a.firstSeenDone[e.session] = nil }; a.lastRun = Date().timeIntervalSince1970
                a.lastError = failed > 0 ? L("\(failed) could not be archived", "\(failed) ließen sich nicht archivieren") : nil }
            return (ok, pinned, failed)
        }
        if let (ok, pinned, failed) = res {
            lastNow = L("Archived \(ok)", "\(ok) archiviert") + (pinned > 0 ? L(" · \(pinned) pinned, kept", " · \(pinned) angeheftet, behalten") : "")
                + (failed > 0 ? L(" · \(failed) failed", " · \(failed) fehlgeschlagen") : "")
        } else {
            lastNow = state.accounts[id]?.lastError ?? L("claude.ai could not be read", "claude.ai ließ sich nicht lesen")
        }
        await cliStates()
    }

    /// Loads claude.ai/code for the account and reads the sidebar; records why when it cannot. The page stays open for
    /// `body` and is closed afterwards.
    private func withPage<T>(_ id: String, _ body: (HiddenPage, HiddenPage.Scan) async -> T?) async -> T? {
        guard let store = Self.store(id) else { return nil }
        let page = HiddenPage(store: store)
        defer { page.close() }
        let now = Date().timeIntervalSince1970
        guard await page.load(URL(string: "https://claude.ai/code")!) else {
            update(id) { $0.lastError = L("claude.ai did not load", "claude.ai lud nicht"); $0.lastRun = now }; return nil
        }
        guard let scan = await page.scan() else {
            let why = page.scanError.map { " (" + String($0.prefix(120)) + ")" } ?? ""
            update(id) { $0.lastError = L("the page could not be read", "die Seite ließ sich nicht lesen") + why; $0.lastRun = now }; return nil
        }
        Self.writeScan(id, scan)
        if scan.challenge == true {
            update(id) { $0.lastError = L("claude.ai asks for a check: open the Claude browser once", "claude.ai will eine Prüfung: Claude-Browser einmal öffnen"); $0.lastRun = now }
            return nil
        }
        guard let who = scan.account else {
            // A network error or a server error is no sign-out: the account stays signed in and is tried again next time.
            if scan.transient == true {
                update(id) { $0.lastError = L("claude.ai could not be reached: trying again later", "claude.ai nicht erreichbar: nächster Versuch später"); $0.lastRun = now }; return nil
            }
            update(id) { $0.signedIn = false; $0.lastError = L("signed out: sign in once more", "abgemeldet: noch einmal anmelden"); $0.lastRun = now }; return nil
        }
        markSeen(id, account: who)
        guard who.lowercased() == id.lowercased() else { update(id) { $0.lastRun = now }; return nil }
        update(id) { $0.runningNow = scan.rows.filter(\.runs).count; $0.countedAt = now }
        return await body(page, scan)
    }

    /// The sidebar rows of one account, read only.
    func scanOnly(_ id: String) async -> HiddenPage.Scan? { await withPage(id) { _, scan in scan } }

    /// Counts the running sessions again when the last count is older than `age` seconds.
    func count(_ id: String, age: Double = 300) async {
        guard !busy, signedIn(id), Date().timeIntervalSince1970 - (state.accounts[id]?.countedAt ?? 0) > age else { return }
        running = id
        defer { running = nil }
        _ = await scanOnly(id)
    }

    /// The account refused a cloud session at `at`: what runs then is its limit.
    func refused(_ id: String, at: Double) async {
        guard at > (state.accounts[id]?.refusedAt ?? 0) else { return }
        update(id) { $0.refusedAt = at }
        await count(id, age: 0)
        if let a = state.accounts[id], let n = a.runningNow, n > 0, let t = a.countedAt, t >= at, t - at < 600 { update(id) { $0.limitSeen = n } }
    }

    /// Archives one cloud session on request (`deploys claude archive`): "archived" or why not. Pinned ones stay.
    func archiveOne(_ id: String, session: String) async -> String {
        guard !busy else { return "busy" }
        running = id
        defer { running = nil }
        let res: (answer: String, title: String)? = await withPage(id) { page, scan in
            let title = scan.rows.first { $0.id == session }?.title ?? ""
            return (await page.archive(session, title: title), title)
        }
        if let res, res.answer == "archived" {
            append([.init(at: Date().timeIntervalSince1970, account: id, session: session, title: res.title, action: "archived")])
        }
        return res?.answer ?? (state.accounts[id]?.lastError ?? "error")
    }

    /// What the last scan saw, for checking the page rules from the shell: cloud-cleaner-scan.json.
    private static func writeScan(_ id: String, _ scan: HiddenPage.Scan) {
        let o: [String: Any] = [
            "at": Int(Date().timeIntervalSince1970), "accountMatches": scan.account?.lowercased() == id.lowercased(),
            "signedIn": scan.account != nil, "challenge": scan.challenge ?? false, "rows": scan.rows.count,
            "finished": scan.rows.filter(\.finished).count,
            "notActive": scan.rows.filter { !$0.active }.count,
            "sample": scan.rows.prefix(6).map { ["lines": Array($0.lines.dropFirst()), "flags": $0.flags] as [String: Any] },
            "seenAccount": scan.account.map { $0.lowercased() == id.lowercased() ? "same" : $0 } ?? "none",
            "hints": scan.hints.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? NSNull()
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? PrivateFile.write(d, to: scanFile)
    }
    static var scanFile: URL { dir.appendingPathComponent("cloud-cleaner-scan.json") }

    @discardableResult
    func run(_ id: String, test: Bool, cli: [String: String]) async -> [CloudCleanerJournalEntry] {
        guard !stopped.contains(id) else { return [] }
        running = id
        defer { running = nil }
        let r: [CloudCleanerJournalEntry]? = await withPage(id) { page, scan in
            await self.clean(id, page: page, scan: scan, test: test, cli: cli)
        }
        return r ?? []
    }

    private func clean(_ id: String, page: HiddenPage, scan: HiddenPage.Scan, test: Bool, cli: [String: String]) async -> [CloudCleanerJournalEntry] {
        let now = Date().timeIntervalSince1970
        var acct = state.accounts[id] ?? .init()
        acct.signedIn = true; acct.checkedAt = now; acct.lastError = nil
        let finished = scan.rows.filter { $0.finished(cli: cli[$0.id]) }
        // Forget rows that are no longer finished (or gone), remember when each finished one was first seen.
        var seen: [String: Double] = [:]
        for r in finished { seen[r.id] = acct.firstSeenDone[r.id] ?? now }
        // One whose pull requests could not be read this time keeps its clock: a gh hiccup does not restart the 24 h.
        for r in scan.rows where cli[r.id] == "unchecked" { seen[r.id] = acct.firstSeenDone[r.id] }
        acct.firstSeenDone = seen
        // A test run lists every finished row as if its 24 h were over.
        let due = test ? finished : finished.filter { now - (seen[$0.id] ?? now) >= Self.minHours * 3600 }
        acct.waiting = test ? acct.waiting : finished.count - due.count
        var entries: [CloudCleanerJournalEntry] = []
        for r in due {
            if stopped.contains(id) { break }   // signing out: nothing more is archived
            if test { entries.append(.init(at: now, account: id, session: r.id, title: r.title, action: "would-archive")); continue }
            let res = await page.archive(r.id, title: r.title, allowedFlags: r.flags)
            if res == "archived" {
                entries.append(.init(at: Date().timeIntervalSince1970, account: id, session: r.id, title: r.title, action: "archived"))
                acct.firstSeenDone[r.id] = nil
            } else if res != "pinned" && res != "active" {
                acct.lastError = L("could not archive one session (\(res))", "eine Sitzung ließ sich nicht archivieren (\(res))")
            }
        }
        acct.lastRun = Date().timeIntervalSince1970
        if stopped.contains(id) { acct.signedIn = false }
        update(id) { $0 = acct }
        append(entries)
        return entries
    }

    // MARK: files

    private func update(_ id: String, _ f: (inout CloudCleanerState.Account) -> Void) {
        var a = state.accounts[id] ?? .init(); f(&a); state.accounts[id] = a
        scheduleSave()
    }
    private var saveScheduled = false
    /// Several updates of one run (every account, every step) are written once, a moment later.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.saveScheduled = false
            self?.save()
        }
    }
    private func load() {
        if let d = try? Data(contentsOf: Self.stateFile), let s = try? JSONDecoder().decode(CloudCleanerState.self, from: d) { state = s }
        if let t = try? String(contentsOf: Self.journalFile, encoding: .utf8) {
            let all = t.split(separator: "\n").compactMap { try? JSONDecoder().decode(CloudCleanerJournalEntry.self, from: Data($0.utf8)) }
            journal = Array(all.suffix(500))
            let since = Date().timeIntervalSince1970 - 7 * 86_400
            archiveTimes = all.filter { $0.action == "archived" && $0.at >= since }.map { $0.at }
        }
    }
    private func save() {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        guard let d = try? JSONEncoder().encode(state) else { return }
        do { try PrivateFile.write(d, to: Self.stateFile) }
        catch { Log.write("cloud cleaner: state not saved: \(error.localizedDescription)") }
    }
    private func append(_ e: [CloudCleanerJournalEntry]) {
        guard !e.isEmpty else { return }
        journal = Array((journal + e).suffix(500))
        archiveTimes += e.filter { $0.action == "archived" }.map { $0.at }
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let lines = e.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n") + "\n"
        do {
            if FileManager.default.fileExists(atPath: Self.journalFile.path) {
                let h = try FileHandle(forWritingTo: Self.journalFile)
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: Data(lines.utf8))
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.journalFile.path)
            } else {
                try PrivateFile.write(Data(lines.utf8), to: Self.journalFile)
            }
            // Past 512 KB the file is cut to the last 500 lines (the ones `load` shows), so reading it stays cheap.
            let size = (try? FileManager.default.attributesOfItem(atPath: Self.journalFile.path))?[.size] as? NSNumber
            if (size?.intValue ?? 0) > 512_000 {
                let kept = journal.compactMap { try? JSONEncoder().encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n") + "\n"
                try PrivateFile.write(Data(kept.utf8), to: Self.journalFile)
            }
        } catch { Log.write("cloud cleaner: journal not written: \(error.localizedDescription)") }
    }
}

// MARK: - web views

/// A visible window with the account's own browser, at the claude.ai sign-in page.
@MainActor final class SignInWindow: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    enum Result { case signedIn, otherAccount(String), closed }
    let window: NSWindow
    private let web: WKWebView
    private let accountID: String
    private let done: (Result) -> Void
    private var poll: Task<Void, Never>?
    private var finished = false

    init(accountID: String, label: String, store: WKWebsiteDataStore, done: @escaping (Result) -> Void) {
        self.accountID = accountID; self.done = done
        let c = WKWebViewConfiguration(); c.websiteDataStore = store
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 720), configuration: c)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 720), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = L("Sign in to claude.ai: ", "Bei claude.ai anmelden: ") + label
        window.isReleasedWhenClosed = false
        // Google blocks its sign-in in a built-in browser: said above the page, with the way that works.
        let note = NSTextField(wrappingLabelWithString: L("Google sign-in often does not work in this window. Choose “Continue with email”: Claude sends a link or code to your inbox.",
                                                          "Die Google-Anmeldung funktioniert in diesem Fenster oft nicht. „Mit E-Mail fortfahren“ wählen: Claude schickt einen Link oder Code per E-Mail."))
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        note.setContentCompressionResistancePriority(.required, for: .vertical)
        web.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView(views: [note, web])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 0, right: 8)
        window.contentView = stack
        NSLayoutConstraint.activate([
            note.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16),
            web.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16),
        ])
        window.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    func show() {
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        web.load(URLRequest(url: URL(string: "https://claude.ai/login")!))
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                if let who = await HiddenPage.account(in: self.web) {
                    self.finish(who.lowercased() == self.accountID.lowercased() ? .signedIn : .otherAccount(who))
                    return
                }
            }
        }
    }

    private func finish(_ r: Result) {
        guard !finished else { return }
        finished = true; poll?.cancel()
        window.delegate = nil; window.orderOut(nil)
        done(r)
    }
    func windowWillClose(_ notification: Notification) { finish(.closed) }

    // Sign-in pop-ups (e.g. a provider window) open in the same view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url { webView.load(URLRequest(url: u)) }
        return nil
    }
}

/// A page (claude.ai/code unless told otherwise) in a web view far off screen (a web view in no window is throttled and draws nothing).
@MainActor final class HiddenPage: NSObject, WKNavigationDelegate {
    struct Scan: Decodable { let account: String?; let rows: [CloudCleanerRow]; let challenge: Bool?; let hints: String?; let transient: Bool? }
    let web: WKWebView
    private let window: NSWindow
    private var done: CheckedContinuation<Bool, Never>?
    /// The 40-second limit of `load`; cancelled by `close()` so the page does not outlive its use.
    private var timeout: Task<Void, Never>?
    /// Why the last `scan` returned nil.
    private(set) var scanError: String?

    /// The only host the page may go to; nil: any https address (a service that renews its sign-in on another host).
    private let host: String?

    init(store: WKWebsiteDataStore, host: String? = "claude.ai", agent: String? = nil) {
        self.host = host
        let c = WKWebViewConfiguration(); c.websiteDataStore = store
        if let agent { c.applicationNameForUserAgent = agent }
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: c)
        window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1280, height: 900), styleMask: .borderless,
                          backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderBack(nil)
        web.navigationDelegate = self
    }
    func close() { timeout?.cancel(); timeout = nil; finish(false); web.stopLoading(); window.orderOut(nil) }

    func load(_ url: URL) async -> Bool {
        await withCheckedContinuation { cont in
            done = cont
            web.load(URLRequest(url: url, timeoutInterval: 30))
            timeout?.cancel()
            timeout = Task { [weak self] in try? await Task.sleep(nanoseconds: 40_000_000_000); if !Task.isCancelled { self?.finish(false) } }
        }
    }
    private func finish(_ ok: Bool) { done?.resume(returning: ok); done = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    // Stay on the host.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame ?? true else { return .allow }
        guard let host else { return action.request.url?.scheme == "https" ? .allow : .cancel }
        return action.request.url?.host == host ? .allow : .cancel
    }

    /// The account the page is signed in to (its UUID), nil when signed out. Reads only that one field.
    static func account(in web: WKWebView) async -> String? {
        let js = "try { const r = await fetch('/api/account', {credentials: 'include'}); if (!r.ok) return null; const j = await r.json(); return typeof j.uuid === 'string' ? j.uuid : null } catch (e) { return null }"
        return (try? await web.callAsyncJavaScript(js, contentWorld: .page)) as? String
    }

    /// Waits for the sidebar, scrolls it to the end so every row is drawn, and reports the rows.
    func scan() async -> Scan? {
        let js = #"""
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        // A Cloudflare or "verify you are human" page: report it, never answer it.
        if (/just a moment|einen moment|verify you are human|bestätigen sie, dass sie ein mensch sind/i.test(document.title + ' ' + (document.body ? document.body.innerText.slice(0, 400) : ''))
            || document.querySelector('#challenge-form, iframe[src*="challenges.cloudflare.com"]')) return JSON.stringify({account: null, rows: [], challenge: true});
        let account = null, transient = false;
        try { const r = await fetch('/api/account', {credentials: 'include'}); if (r.ok) { const j = await r.json(); account = typeof j.uuid === 'string' ? j.uuid : null } else if (r.status !== 401 && r.status !== 403) transient = true } catch (e) { transient = true }
        if (!account) return JSON.stringify({account: null, rows: [], transient});
        const rowLinks = () => [...document.querySelectorAll('li a[href^="/code/session_"]')];
        for (let i = 0; i < 40 && rowLinks().length === 0; i++) await sleep(500);
        await sleep(1500);
        // Scroll the list's own scroll box to the end until no new rows appear.
        let last = -1;
        for (let i = 0; i < 30; i++) {
          const links = rowLinks(); if (links.length === last) break; last = links.length;
          let box = links.length ? links[links.length - 1].parentElement : null;
          while (box && box !== document.body && !(box.scrollHeight > box.clientHeight + 4 && /(auto|scroll)/.test(getComputedStyle(box).overflowY))) box = box.parentElement;
          if (box) box.scrollTop = box.scrollHeight;
          await sleep(700);
        }
        const flagWords = /(läuft|running|ungelesen|unread|wartet|waiting|needs|braucht|eingabe|input|frage|question)/i;
        const rows = rowLinks().map(a => {
          const li = a.closest('li');
          const id = (a.getAttribute('href').match(/session_[A-Za-z0-9]+/) || [''])[0];
          const lines = li.innerText.split('\n').map(s => s.trim()).filter(Boolean);
          const title = (a.innerText.split('\n').map(s => s.trim()).filter(Boolean)[0]) || '';
          const flags = [...li.querySelectorAll('[aria-label],[title],[aria-busy="true"],[data-unread],[data-running]')]
            .map(e => e.getAttribute('aria-busy') === 'true' ? 'busy' : (e.hasAttribute('data-unread') ? 'unread' : (e.hasAttribute('data-running') ? 'running' : (e.getAttribute('aria-label') || e.getAttribute('title') || ''))))
            .filter(t => t && !/^(weitere optionen|more options)/i.test(t) && (t === 'busy' || t === 'unread' || t === 'running' || flagWords.test(t)));
          return {id, title, lines, flags};
        }).filter(r => r.id);
        // No rows: what the page has instead, so the rules can be fixed from cloud-cleaner-scan.json.
        let hints = null;
        if (rows.length === 0) {
          const any = [...document.querySelectorAll('a[href*="/code/session_"]')];
          const chain = []; let e = any[0] || null;
          for (let i = 0; e && i < 7; i++, e = e.parentElement) chain.push(e.tagName.toLowerCase() + (e.getAttribute('role') ? '[role=' + e.getAttribute('role') + ']' : ''));
          const box = any[0] ? (any[0].closest('li,[role=listitem],[role=option],div') || any[0]) : null;
          hints = JSON.stringify({links: any.length, chain, href: any[0] ? any[0].getAttribute('href').replace(/session_[A-Za-z0-9]+/, 'session_…') : null,
            buttons: box ? [...box.querySelectorAll('button[aria-label]')].map(b => b.getAttribute('aria-label').slice(0, 40)) : [],
            lines: box ? box.innerText.split('\n').map(s => s.trim()).filter(Boolean).slice(1, 4) : [], title: document.title.slice(0, 60)});
        }
        return JSON.stringify({account, rows, hints});
        """#
        scanError = nil
        do {
            guard let s = try await web.callAsyncJavaScript(js, contentWorld: .page) as? String else {
                scanError = L("the page script gave no answer", "das Seitenskript gab keine Antwort"); return nil
            }
            return try JSONDecoder().decode(Scan.self, from: Data(s.utf8))
        } catch {
            scanError = error.localizedDescription
            return nil
        }
    }

    /// Archives one row through its own menu: "archived", or why not ("pinned", "norow", "nomenu", "noitem", "stuck").
    /// `allowedFlags`: the markers the row had at the scan; a new one ("active") stops the click. nil: no recheck.
    func archive(_ id: String, title: String, allowedFlags: [String]? = nil) async -> String {
        let js = #"""
        const sleep = ms => new Promise(r => setTimeout(r, ms));
        const esc = () => { const k = {key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true}; (document.activeElement || document.body).dispatchEvent(new KeyboardEvent('keydown', k)); document.dispatchEvent(new KeyboardEvent('keydown', k)); };
        const first = el => (el.innerText.split('\n').map(s => s.trim()).filter(Boolean)[0]) || '';
        const link = document.querySelector('li a[href="/code/' + id + '"]');
        if (!link) return 'norow';
        const li = link.closest('li');
        // The row may have started running or received an answer since the scan: any marker the scan did not see stops it.
        if (allowed !== null) {
          const flagWords = /(läuft|running|ungelesen|unread|wartet|waiting|needs|braucht|eingabe|input|frage|question)/i;
          const now = [...li.querySelectorAll('[aria-label],[title],[aria-busy="true"],[data-unread],[data-running]')]
            .map(e => e.getAttribute('aria-busy') === 'true' ? 'busy' : (e.hasAttribute('data-unread') ? 'unread' : (e.hasAttribute('data-running') ? 'running' : (e.getAttribute('aria-label') || e.getAttribute('title') || ''))))
            .filter(t => t && !/^(weitere optionen|more options)/i.test(t) && (t === 'busy' || t === 'unread' || t === 'running' || flagWords.test(t)));
          if (now.some(t => !allowed.includes(t))) return 'active';
        }
        const btn = [...li.querySelectorAll('button[aria-label]')].find(b => /^(weitere optionen für|more options for)/i.test(b.getAttribute('aria-label')));
        if (!btn) return 'nomenu';
        const before = new Set(document.querySelectorAll('[role=menu]'));
        btn.click();
        let menu = null;
        for (let i = 0; i < 20 && !menu; i++) { await sleep(150); menu = [...document.querySelectorAll('[role=menu]')].find(m => !before.has(m)) || null; }
        if (!menu) { esc(); return 'nomenu'; }
        const items = [...menu.querySelectorAll('[role=menuitem]')];
        if (items.some(m => /^(loslösen|unpin)$/i.test(first(m)))) { esc(); return 'pinned'; }
        const item = items.find(m => first(m) === 'Archivieren' || first(m) === 'Archive');
        if (!item) { esc(); return 'noitem'; }
        item.click();
        for (let i = 0; i < 40; i++) { await sleep(250); if (!document.querySelector('li a[href="/code/' + id + '"]')) return 'archived'; }
        return 'stuck';
        """#
        guard id.range(of: "^session_[A-Za-z0-9]+$", options: .regularExpression) != nil else { return "badid" }
        return (try? await web.callAsyncJavaScript(js, arguments: ["id": id, "title": title, "allowed": allowedFlags.map { $0 as Any } ?? NSNull()], contentWorld: .page)) as? String ?? "error"
    }
}

// MARK: - panel

/// In the Claude accounts panel: per account the built-in browser's sign-in, and what the cleaner did.
struct CloudCleanerSection: View {
    @ObservedObject var cleaner = CloudCleaner.shared
    @ObservedObject var mon = DesktopSessionsMonitor.shared
    @AppStorage(CloudCleaner.key) private var on = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Cloud sessions: archive automatically", "Cloud-Sitzungen automatisch archivieren")).font(.headline)
                Spacer()
                Toggle("", isOn: $on).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .accessibilityLabel(L("Cloud sessions: archive automatically", "Cloud-Sitzungen automatisch archivieren"))
            }
            Text(L("\(cleaner.archivedLastWeek) cloud sessions archived (7 days)", "\(cleaner.archivedLastWeek) Cloud-Sitzungen archiviert (7 Tage)"))
                .font(.subheadline)
            ForEach(cleaner.accounts) { a in
                let s = cleaner.state.accounts[a.id]
                HStack(spacing: 6) {
                    Image(systemName: cleaner.signedIn(a.id) ? "checkmark.circle.fill" : "person.crop.circle.badge.questionmark")
                        .foregroundStyle(cleaner.signedIn(a.id) ? Color.good : Color.secondary)
                    Text(Demo.mask(a.label)).lineLimit(1)
                    Spacer(minLength: 8)
                    if cleaner.running == a.id { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                    Text(CloudCleanerText.status(s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    let n = cleaner.doneCount(a.id)
                    if n > 0 {
                        Text(L("\(n) finished", "\(n) fertig")).font(.caption.weight(.semibold)).monospacedDigit()
                            .help(L("Cloud sessions of this account whose pull requests are all merged or closed (\(cleaner.noPRCount(a.id)) more have no PR and are left alone).",
                                    "Cloud-Sitzungen dieses Kontos, deren PRs alle gemergt oder geschlossen sind (\(cleaner.noPRCount(a.id)) weitere ohne PR bleiben unberührt)."))
                    }
                    if cleaner.signedIn(a.id) && n > 0 {
                        Button(L("Archive \(n) now …", "\(n) jetzt archivieren …")) { confirmNow(a, n) }
                            .buttonStyle(.link).font(.caption).disabled(cleaner.running != nil)
                    }
                    if cleaner.signedIn(a.id) {
                        Button(L("Sign out", "Abmelden")) { Task { await cleaner.signOut(a.id) } }.buttonStyle(.link).font(.caption)
                    } else {
                        Button(L("Sign in to claude.ai", "Bei claude.ai anmelden")) { cleaner.openSignIn(a) }
                            .buttonStyle(.link).font(.caption)
                            .help(L("Opens Deploy Center's own browser for this account. Sign in once; it stays signed in. Google sign-in does not work in built-in browsers: use “Continue with email”.",
                                    "Öffnet den eigenen Browser von Deploy Center für dieses Konto. Einmal anmelden, die Anmeldung bleibt. Google-Anmeldung geht in eingebauten Browsern nicht: „Mit E-Mail fortfahren“ wählen."))
                    }
                }
            }
            HStack {
                Button(L("Open Claude browser", "Claude-Browser öffnen")) { ClaudeBrowser.shared.open() }
                Group {
                    Button(L("Clean up now", "Jetzt aufräumen")) { Task { await cleaner.runAll(test: false) } }
                    Button(L("Test run (archives nothing)", "Testlauf (archiviert nichts)")) { Task { await cleaner.runAll(test: true) } }
                }
                .disabled(cleaner.running != nil || !cleaner.accounts.contains { cleaner.signedIn($0.id) })
            }
            .controlSize(.small)
            if let p = cleaner.prProblem { Text(p).font(.caption).foregroundStyle(Color.warningText) }
            if let t = cleaner.lastNow, t != cleaner.prProblem { Text(t).font(.caption) }
            if FileManager.default.fileExists(atPath: CloudCleaner.scanFile.path) {
                Button(L("Show what the last scan saw", "Zeigen, was der letzte Lauf sah")) {
                    NSWorkspace.shared.activateFileViewerSelecting([CloudCleaner.scanFile])
                }
                .buttonStyle(.link).font(.caption)
                .help(L("cloud-cleaner-scan.json: helps when sessions are not found (another language, a new page layout).",
                        "cloud-cleaner-scan.json: hilft, wenn Sitzungen nicht gefunden werden (andere Sprache, neues Seitenlayout)."))
            }
            let waiting = cleaner.accounts.filter { !cleaner.signedIn($0.id) }.map { cleaner.doneCount($0.id) }.reduce(0, +)
            if waiting > 0 {
                Text(L("\(waiting) finished cloud sessions wait on accounts whose Deploy Center browser is not signed in. Sign in once per account (“Continue with email”); after that they are archived.",
                       "\(waiting) fertige Cloud-Sitzungen warten auf Konten, deren Deploy-Center-Browser nicht angemeldet ist. Je Konto einmal anmelden („Mit E-Mail fortfahren“); danach werden sie archiviert."))
                    .font(.caption).foregroundStyle(.orange)
            }
            if let last = cleaner.journal.last {
                Text(CloudCleanerText.entry(last)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            // The last test run as a list: every title it would have archived (the journal keeps them; nothing was archived).
            let wouldArchive = CloudCleanerText.lastTestRun(cleaner.journal)
            if !wouldArchive.isEmpty {
                DisclosureGroup(L("Last test run: would archive \(wouldArchive.count)", "Letzter Testlauf: würde \(wouldArchive.count) archivieren")) {
                    ForEach(wouldArchive) { e in
                        Text(Demo.mask(e.title)).font(.caption).lineLimit(1).truncationMode(.middle)
                    }
                }
                .font(.caption)
            }
            Text(L("Hourly: only cloud sessions whose PR is merged or closed, not running, not pinned, nothing unread, unchanged for 24 h. Never deleted. Undo: Claude's Archived list → Restore.",
                   "Stündlich: nur Cloud-Sitzungen mit gemergtem oder geschlossenem PR, die nicht laufen, nicht angeheftet sind, nichts Ungelesenes haben und 24 h unverändert sind. Nie gelöscht. Rückgängig: Archiv-Liste in Claude → Wiederherstellen."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { await cleaner.cliStates() }
    }

    private func confirmNow(_ a: DesktopSessionsSnapshot.ClaudeAccount, _ n: Int) {
        let title = L("Archive \(n) finished cloud sessions of \(Demo.mask(a.label))?", "\(n) fertige Cloud-Sitzungen von \(Demo.mask(a.label)) archivieren?")
        let text = L("Now, without the 24-hour wait, also when an answer is unread. Only sessions whose pull requests are all merged or closed; pinned, running or waiting ones and those with an open PR stay. Never deleted. Undo: Claude's Archived list → Restore.",
                              "Jetzt, ohne 24-Stunden-Wartezeit, auch mit ungelesener Antwort. Nur Sitzungen, deren PRs alle gemergt oder geschlossen sind; angeheftete, laufende, wartende und solche mit offenem PR bleiben. Nie gelöscht. Rückgängig: Archiv-Liste in Claude → Wiederherstellen.")
        guard SafeAlert.confirm(title, text, action: L("Archive", "Archivieren"), cancel: L("Not now", "Jetzt nicht")) else { return }
        Task { await cleaner.archiveNow(a.id) }
    }
}

enum CloudCleanerText {
    /// The entries of the newest test run (every account is read within a few minutes), in the order they were found.
    static func lastTestRun(_ journal: [CloudCleanerJournalEntry]) -> [CloudCleanerJournalEntry] {
        guard let at = journal.last(where: { $0.action == "would-archive" })?.at else { return [] }
        return journal.filter { $0.action == "would-archive" && $0.at >= at - 600 }
    }
    /// What the panel and `deploys claude cleanup` say when pull requests could not be checked; nil when all could.
    static func prProblem(failed: Bool, unchecked: Int) -> String? {
        if failed { return L("Pull requests can't be checked (sign in with gh): nothing is archived.", "Pull Requests nicht prüfbar (gh anmelden): nichts wird archiviert.") }
        guard unchecked > 0 else { return nil }
        return unchecked == 1 ? L("Pull requests can't be checked (sign in with gh): 1 session stays.", "Pull Requests nicht prüfbar (gh anmelden): 1 Sitzung bleibt.")
            : L("Pull requests can't be checked (sign in with gh): \(unchecked) sessions stay.", "Pull Requests nicht prüfbar (gh anmelden): \(unchecked) Sitzungen bleiben.")
    }
    static func status(_ s: CloudCleanerState.Account?) -> String {
        guard let s, s.signedIn else { return s?.lastError ?? L("not signed in", "nicht angemeldet") }
        if let e = s.lastError { return e }
        guard let r = s.lastRun else { return L("signed in · first run within the hour", "angemeldet · erster Lauf innerhalb einer Stunde") }
        let ago = RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: r), relativeTo: Date())
        return L("last run \(ago)", "letzter Lauf \(ago)") + (s.waiting > 0 ? L(" · \(s.waiting) waiting for 24 h", " · \(s.waiting) warten auf 24 h") : "")
    }
    static func entry(_ e: CloudCleanerJournalEntry) -> String {
        let t = DateFormatter.localizedString(from: Date(timeIntervalSince1970: e.at), dateStyle: .short, timeStyle: .short)
        return (e.action == "archived" ? L("Archived: ", "Archiviert: ") : L("Test run, would archive: ", "Testlauf, würde archivieren: "))
            + Demo.mask(e.title) + " · " + t
    }
}
