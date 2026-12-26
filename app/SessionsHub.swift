// Deploy Center — "All sessions": one window for every Claude Code session. On the left the sessions of this Mac and in
// the cloud, on the right the conversation or the form for a new one (project, place, account, model, effort, voice).
// Local sessions run through the CLI: `claude agents --json` lists them, `claude --bg` starts one, `--bg --resume` goes on.
// The CLI signs in by itself with the account's own folder; no token is read here.

import SwiftUI
import AppKit
import AVFoundation
import Speech

struct HubSession: Identifiable, Equatable {
    enum Status: Int { case asks, working, idle }
    let id: String
    var name: String
    var folder: String
    var status: Status
    /// A background session of the CLI: its short id. Others run in the Claude app, an editor or a terminal.
    var job: String?
    /// The saved account ("default" is the CLI's own login); for a cloud session the account's id.
    var account: String
    var cloudURL: URL?
    var prs = 0
    var started: Double = 0
    var isCloud: Bool { cloudURL != nil }
    var project: String { folder.isEmpty ? "" : DesktopSessionsText.project(folder) }
}

/// What the form asks for; everything `claude` gets is built from it.
struct HubDraft: Equatable {
    enum Place: String, CaseIterable { case local, worktree, cloud }
    static let models = ["", "fable", "opus", "sonnet", "haiku"]
    static let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    static let modes = ["auto", "acceptEdits", "plan", "manual"]
    var text = ""
    var folder = ""
    var place = Place.local
    /// Empty: the signed-in account with the most weekly quota left.
    var account = ""
    var model = ""
    var effort = ""
    var mode = "auto"

    var prompt: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The arguments of a local start. The text comes after `--`, so one that starts with a dash is no option.
    var arguments: [String] {
        var a = ["--bg", "--permission-mode", Self.modes.contains(mode) ? mode : "manual"]
        if Self.models.contains(model), !model.isEmpty { a += ["--model", model] }
        if Self.efforts.contains(effort), !effort.isEmpty { a += ["--effort", effort] }
        if place == .worktree { a.append("--worktree") }
        return a + ["--", prompt]
    }
}

enum HubText {
    struct Agent: Decodable {
        let id: String?, sessionId: String?, name: String?, cwd: String?, kind: String?, status: String?, state: String?
        let startedAt: Double?
    }
    struct Snapshot: Decodable {
        struct Cloud: Decodable { let sessions: [Row]?; let checkedAt: Double? }
        struct Row: Decodable { let id: String; let title: String?; let account: String?; let url: String?; let state: String?; let gone: Bool?; let prs: [PR]? }
        struct PR: Decodable {}
        struct Account: Decodable { let sessions: [App]? }
        struct App: Decodable { let title: String; let openUrl: String? }
        let cloud: Cloud?
        let accounts: [Account]?
    }

    static func local(_ data: Data, account: String) -> [HubSession]? {
        guard let list = try? JSONDecoder().decode([Agent].self, from: data) else { return nil }
        return list.compactMap { a in
            guard let id = a.sessionId else { return nil }
            let state = a.state ?? a.status ?? ""
            let asks = a.status == "waiting" || ["blocked", "needs_input", "waiting"].contains(state)
            let folder = a.cwd ?? ""
            return HubSession(id: id, name: a.name ?? URL(fileURLWithPath: folder).lastPathComponent, folder: folder,
                              status: asks ? .asks : (a.status == "busy" || state == "working" ? .working : .idle),
                              job: a.kind == "background" ? a.id : nil, account: account, started: a.startedAt ?? 0)
        }
    }

    static func cloud(_ s: Snapshot) -> [HubSession] {
        (s.cloud?.sessions ?? []).compactMap { r in
            guard r.gone != true, let u = r.url.flatMap(URL.init(string:)), u.scheme == "https", u.host == "claude.ai" else { return nil }
            return HubSession(id: r.id, name: r.title ?? r.id, folder: "", status: .idle, job: nil, account: r.account ?? "", cloudURL: u, prs: r.prs?.count ?? 0)
        }
    }

    /// The sessions Deploy Center handed out itself (`deploys dispatch status`), on every account.
    struct Handed: Decodable {
        struct Row: Decodable { let repo: String, session: String; let account: String?; let at: Double; let tasks: Int; let out: Bool }
        let sessions: [Row]?
    }
    static func handed(_ h: Handed) -> [HubSession] {
        (h.sessions ?? []).compactMap { r in
            // A routine names its session cse_…; the page is the same as session_….
            guard let u = URL(string: r.session.replacingOccurrences(of: "/cse_", with: "/session_")), u.scheme == "https", u.host == "claude.ai" else { return nil }
            let what = r.tasks == 1 ? L("1 task", "1 Aufgabe") : L("\(r.tasks) tasks", "\(r.tasks) Aufgaben")
            return HubSession(id: u.lastPathComponent, name: "\(r.repo.split(separator: "/").last.map(String.init) ?? r.repo) · \(what)", folder: "",
                              status: r.out ? .working : .idle, job: nil, account: r.account ?? "", cloudURL: u, started: r.at)
        }
    }

    /// Those that ask first, then the working ones; the newest on top.
    static func sorted(_ l: [HubSession], search: String = "") -> [HubSession] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return l.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.project.localizedCaseInsensitiveContains(q) }
            .enumerated().sorted { a, b in
                if a.element.status != b.element.status { return a.element.status.rawValue < b.element.status.rawValue }
                if a.element.started != b.element.started { return a.element.started > b.element.started }
                return a.offset < b.offset
            }.map(\.element)
    }

    /// Marked: what was at work and now rests, except the one on screen. An empty first list (app start) keeps the marks.
    static func unread(old: [HubSession], new: [HubSession], marked: Set<String>, open: String?) -> Set<String> {
        let worked = Set(old.filter { $0.status == .working }.map(\.id))
        var out = marked.union(new.filter { $0.status == .idle && worked.contains($0.id) }.map(\.id))
        if let open { out.remove(open) }
        return old.isEmpty ? out : out.intersection(new.map(\.id))
    }

    /// "owner/name" of a GitHub remote.
    static func repo(remote: String) -> String? {
        guard let r = remote.range(of: "github\\.com[:/]", options: .regularExpression) else { return nil }
        var s = String(remote[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix(".git") { s.removeLast(4) }
        return NewCloudSession.validRepo(s) ? s : nil
    }

    struct Best: Decodable {
        struct Account: Decodable { let name: String; let ready: Bool?; let freePct: Double? }
        let accounts: [Account]?
    }

    /// The accounts in the order to try: a full one comes last, the rest keep their order.
    static func order(_ names: [String], full: Set<String>) -> [String] { names.filter { !full.contains($0) } + names.filter(full.contains) }

    /// Full: as many run as when it last refused one; without a count, for half an hour after the refusal.
    static func full(running: Int?, limit: Int?, refusedAt: Double?, now: Double) -> Bool {
        if let running, let limit { return running >= limit }
        return refusedAt.map { now - $0 < 1800 } ?? false
    }

    /// The account did not take the session, so another one may. After anything else (a timeout) it could already run.
    static func refused(_ output: String) -> Bool {
        output.range(of: "not trusted|not logged in|/login|token has been revoked|limit reached|hit your .*limit", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A message to this session would go to `control send` (only a resting background job is resumed instead), and
    /// the session does not report in there. Nil `reporting`: not read, so nothing is locked.
    static func silent(_ s: HubSession, reporting: Set<String>?) -> Bool {
        guard let reporting, s.job == nil || s.status != .idle else { return false }
        return !reporting.contains(s.id)
    }

    /// How old the cloud list is.
    static func stand(_ at: Date?) -> String {
        at.map { L("Cloud as of \(uiTimeOrDay($0))", "Cloud: Stand \(uiTimeOrDay($0))") } ?? L("Cloud: not read yet", "Cloud: noch nicht gelesen")
    }

    /// Whether the session list is read again. Every read starts `claude` once per account: every 10 seconds while a
    /// session works, every 30 while all rest, stretched by PollPace.
    static func readAgain(last: Date?, working: Bool, factor: Int, now: Date) -> Bool {
        last.map { now.timeIntervalSince($0) >= Double((working ? 10 : 30) * factor) } ?? true
    }

    static func load(running: Int?, limit: Int?) -> String {
        guard let running else { return L("running: not counted", "laufend: nicht gezählt") }
        return limit.map { L("\(running) of about \($0) running", "\(running) von etwa \($0) laufen") } ?? L("\(running) running", "\(running) laufen")
    }

    static func place(_ p: HubDraft.Place) -> String {
        switch p {
        case .local: return L("Local", "Lokal")
        case .worktree: return L("Local, own worktree", "Lokal, eigener Worktree")
        case .cloud: return "Cloud"
        }
    }
    static func model(_ m: String) -> String { m.isEmpty ? L("Default model", "Standardmodell") : m.capitalized }
    static func effort(_ e: String) -> String {
        switch e {
        case "low": return L("Low", "Niedrig")
        case "medium": return L("Medium", "Mittel")
        case "high": return L("High", "Hoch")
        case "xhigh": return L("Very high", "Sehr hoch")
        case "max": return L("Maximum", "Maximal")
        default: return L("Default effort", "Standardaufwand")
        }
    }
    static func mode(_ m: String) -> String {
        switch m {
        case "auto": return L("Auto", "Automatisch")
        case "acceptEdits": return L("Accept edits", "Änderungen annehmen")
        case "plan": return L("Plan only", "Nur planen")
        default: return L("Ask first", "Vorher fragen")
        }
    }
}

@MainActor final class SessionsHub: ObservableObject {
    static let shared = SessionsHub()
    @Published private(set) var local: [HubSession] = []
    @Published private(set) var cloud: [HubSession] = []
    /// When the CLI last read the cloud sessions (its cache), why the last read failed, and whether one runs.
    @Published private(set) var cloudAt: Date?
    @Published private(set) var cloudError: String?
    @Published private(set) var cloudBusy = false
    /// The sessions `deploys control list` knows: only they can be sent a message while they run. Nil until read.
    @Published private(set) var reporting: Set<String>?
    @Published private(set) var profiles: [String] = ["default"]
    /// The weekly quota of every saved account, for the foot of the sidebar.
    @Published private(set) var quota: [StarterAccount] = []
    @Published private(set) var loaded = false
    @Published private(set) var busy = false
    /// The line under a text field, per field as in `HubDrafts`: what happened to one session is not said under another.
    @Published var notes: [String: String] = [:]
    /// Sessions that finished an answer nobody has looked at yet; kept across a restart.
    @Published private(set) var unread = Set(UserDefaults.standard.stringArray(forKey: "hubUnread") ?? []) {
        didSet { if unread != oldValue { UserDefaults.standard.set(unread.sorted(), forKey: "hubUnread") } }
    }
    /// The session the window shows: reading it clears its mark.
    var open: String? { didSet { if let open { unread.remove(open) } } }
    /// Links of the Claude app's own sessions, by title.
    private var appLinks: [String: URL] = [:]

    /// The CLI with the account's folder. Variables of a session this app was started from must not reach the new one.
    private static func claude(_ args: [String], account: String, cwd: String? = nil, timeout: Double = 60) async -> (ok: Bool, data: Data) {
        var env = ["-u", "CLAUDECODE", "-u", "CLAUDE_CODE_ENTRYPOINT", "-u", "CLAUDE_CODE_SESSION_ID", "-u", "CLAUDE_CONFIG_DIR", "PATH=" + Tool.searchPath]
        if let f = NewCloudSession.folder(account) { env.append("CLAUDE_CONFIG_DIR=" + f) }
        let r = await Tool.exec("/usr/bin/env", env + ["claude"] + args, cwd: cwd.map { URL(fileURLWithPath: $0) },
                                mergeStderr: args.first != "agents", timeout: timeout)
        return (r.status == 0, r.out)
    }

    /// False: the accounts could not be read, the list is the one from before.
    @discardableResult func loadProfiles() async -> Bool {
        guard let all = try? await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60) else { return false }
        let on = all.filter { $0.loggedIn == true }.map(\.name)
        if !on.isEmpty { profiles = on }
        return true
    }

    /// When `working()` last read the accounts.
    private var accountsReadAt = Date.distantPast

    /// Whether a session of a signed-in account works on this Mac right now (KeepAwake.swift): true as soon as one does,
    /// nil when none does but not every list could be read.
    func working() async -> Bool? {
        if Date().timeIntervalSince(accountsReadAt) > 600, await loadProfiles() { accountsReadAt = Date() }
        var unread = accountsReadAt == .distantPast
        for p in profiles {
            let r = await Self.claude(["agents", "--json", "--all"], account: p)
            guard r.ok, let list = HubText.local(r.data, account: p) else { unread = true; continue }
            if list.contains(where: { $0.status == .working }) { return true }
        }
        return unread ? nil : false
    }

    func refreshLocal() async {
        var out: [HubSession] = [], failed = false
        for p in profiles {
            let r = await Self.claude(["agents", "--json", "--all"], account: p)
            if let l = HubText.local(r.data, account: p) { out += l } else { failed = true; out += local.filter { $0.account == p } }
        }
        unread = HubText.unread(old: local, new: out, marked: unread, open: open)
        if out != local { local = out }
        if failed, !loaded { notes[""] = L("The session list could not be read. Is Claude Code installed?", "Die Sitzungsliste ließ sich nicht lesen. Ist Claude Code installiert?") }
        loaded = true
    }

    /// The cloud list of `desktop-sessions`. The CLI answers from its cache, which it renews by itself every 15 minutes;
    /// `renew` (the button) has it read the sessions and their pull requests again first.
    func refreshCloud(renew: Bool = false) async {
        guard !cloudBusy else { return }
        cloudBusy = true; defer { cloudBusy = false }
        do {
            if renew { _ = try await Tool.run(["desktop-sessions", "cloud", "refresh"], timeout: 300) }
            let s = try await Tool.json(["desktop-sessions", "--json"], as: HubText.Snapshot.self, timeout: 120)
            let handed = (try? await Tool.json(["dispatch", "status", "--json"], as: HubText.Handed.self, timeout: 60)).map(HubText.handed) ?? []
            let known = Set(handed.map(\.id))
            cloud = handed + HubText.cloud(s).filter { !known.contains($0.id) }
            cloudAt = s.cloud?.checkedAt.map { Date(timeIntervalSince1970: $0) }
            appLinks = Dictionary((s.accounts ?? []).flatMap { $0.sessions ?? [] }.compactMap { a in
                a.openUrl.flatMap(URL.init(string:)).flatMap { $0.scheme == "claude" ? (a.title, $0) : nil }
            }, uniquingKeysWith: { a, _ in a })
            cloudError = nil
        } catch { cloudError = LogTools.maskSecrets(error.localizedDescription) }
    }

    func refreshReporting() async {
        struct Row: Decodable { let session: String }
        guard let rows = try? await Tool.json(["control", "list", "--json"], as: [Row].self, timeout: 30, background: true) else { return }
        let ids = Set(rows.map(\.session))
        if ids != reporting { reporting = ids }
    }

    func appLink(_ s: HubSession) -> URL? { s.job == nil ? appLinks[s.name] : nil }

    /// The accounts to try. Chosen: that one. Automatic: all that are ready, the most weekly quota left first
    /// (`deploys best-account`). How many cloud sessions an account may still open only shows when it refuses one.
    private func candidates(_ account: String) async -> [String] {
        guard account.isEmpty else { return [account] }
        let b = try? await Tool.json(["best-account", "--json"], as: HubText.Best.self, timeout: 60)
        let ready = (b?.accounts ?? []).filter { $0.ready == true }.map(\.name)
        return HubText.order(ready.isEmpty ? [profiles.first ?? "default"] : ready, full: Set(accounts.filter(\.full).map(\.name)))
    }

    struct AccountLoad: Identifiable, Equatable {
        let name: String
        /// The account's id on claude.ai; nil when the CLI folder does not say it.
        let account: String?
        let freePct: Double?
        let running: Int?, limit: Int?
        let signedIn: Bool, full: Bool
        var id: String { name }
    }
    @Published private(set) var accounts: [AccountLoad] = []

    /// Only the id is read from the CLI's settings file.
    private nonisolated static func accountID(_ profile: String) -> String? {
        let f = NewCloudSession.folder(profile).map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        guard let d = try? Data(contentsOf: f.appendingPathComponent(".claude.json")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return (o["oauthAccount"] as? [String: Any])?["accountUuid"] as? String
    }

    /// Weekly quota, running cloud sessions and the limit of every saved account. Running ones are counted in the
    /// session list of claude.ai, for accounts signed in in the Claude browser.
    func refreshAccounts() async {
        if let q = try? await Tool.json(["dispatch", "accounts", "--json"], as: [StarterAccount].self, timeout: 60), q != quota { quota = q }
        let best = try? await Tool.json(["best-account", "--json"], as: HubText.Best.self, timeout: 60)
        let free = Dictionary((best?.accounts ?? []).map { ($0.name, $0.freePct) }, uniquingKeysWith: { a, _ in a })
        let refusals = NewCloudSession.refusals((try? String(contentsOf: NewCloudSession.fullLog, encoding: .utf8)) ?? "")
        let cleaner = CloudCleaner.shared, names = profiles
        let ids = await Task.detached { Dictionary(names.map { ($0, Self.accountID($0)) }, uniquingKeysWith: { a, _ in a }) }.value
        var out: [AccountLoad] = []
        for p in names {
            let id = ids[p] ?? nil, refused = refusals[NewCloudSession.folder(p) ?? ""]
            if let id {
                if let refused { await cleaner.refused(id, at: refused) }
                await cleaner.count(id)
            }
            let on = id.map { cleaner.signedIn($0) } ?? false, a = on ? id.flatMap { cleaner.state.accounts[$0] } : nil
            out.append(.init(name: p, account: id, freePct: free[p] ?? nil, running: a?.runningNow, limit: a?.limitSeen, signedIn: on,
                             full: HubText.full(running: a?.runningNow, limit: a?.limitSeen, refusedAt: refused, now: Date().timeIntervalSince1970)))
        }
        if out != accounts { accounts = out }
    }

    /// Starts a session; true when it runs (local) or Terminal took over (cloud).
    func start(_ d: HubDraft) async -> Bool {
        guard !busy, !d.prompt.isEmpty else { return false }
        busy = true; defer { busy = false }
        notes[""] = nil
        var d = d
        let accounts = await candidates(d.account)
        d.account = accounts[0]
        if d.place == .cloud {
            let r = await Tool.exec("/usr/bin/git", ["-C", d.folder, "remote", "get-url", "origin"], timeout: 15)
            guard let repo = HubText.repo(remote: String(decoding: r.out, as: UTF8.self)) else {
                notes[""] = L("This folder has no GitHub repo, and the cloud needs one.", "Dieser Ordner hat kein GitHub-Repo, und die Cloud braucht eins."); return false
            }
            do { try NewCloudSession.launch(repo: repo, accounts: accounts, prompt: d.prompt) } catch { notes[""] = error.localizedDescription; return false }
            notes[""] = L("The cloud session starts in Terminal, account \(Demo.mask(d.account)). This list only holds cloud sessions the Claude app started; find this one on claude.ai.",
                     "Die Cloud-Sitzung startet im Terminal, Konto \(Demo.mask(d.account)). Diese Liste zeigt nur Cloud-Sitzungen, die die Claude-App gestartet hat; diese findest du auf claude.ai.")
            return true
        }
        for a in accounts {
            d.account = a
            let r = await Self.claude(d.arguments, account: a, cwd: d.folder)
            if r.ok { notes[""] = nil; await refreshLocal(); return true }
            // The reason of the first account stays: it is the best one, and the one to repair.
            if notes[""] == nil { notes[""] = Demo.mask(a) + ": " + Self.failure(r.data) }
            guard HubText.refused(String(decoding: r.data, as: UTF8.self)) else { return false }
        }
        return false
    }

    /// To a background session that rests: stopped first, since `--resume` of a running one makes a copy. Any other gets
    /// the message at its next step; a resting one takes none until someone types there.
    func send(_ text: String, to s: HubSession) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty, !s.isCloud else { return false }
        busy = true; defer { busy = false }
        notes[s.id] = nil
        if let job = s.job, s.status == .idle {
            _ = await Self.claude(["stop", job], account: s.account)
            let r = await Self.claude(["--bg", "--resume", s.id, "--", text], account: s.account, cwd: s.folder)
            guard r.ok else { notes[s.id] = Self.failure(r.data); return false }
            await refreshLocal()
            return true
        }
        do {
            _ = try await Tool.run(["control", "send", s.id, "--stdin"], stdin: text, timeout: 30)
            notes[s.id] = s.status == .working ? L("Sent; the session reads it at its next step.", "Gesendet; die Sitzung liest es bei ihrem nächsten Schritt.")
                                        : L("Queued. ", "Vorgemerkt. ") + SessionControlText.waitingNote
            return true
        } catch { notes[s.id] = error.localizedDescription; return false }
    }

    func stop(_ s: HubSession) async {
        guard let job = s.job else { return }
        let r = await Self.claude(["stop", job], account: s.account)
        if !r.ok { notes[s.id] = Self.failure(r.data) }
        await refreshLocal()
    }

    /// Questions of a session (permissions, trusting a folder) are answered by the person, in Terminal.
    func attach(_ s: HubSession) {
        guard let job = s.job else { return }
        terminal("claude attach " + ChatGPTHandover.quoted(job), account: s.account, folder: s.folder, note: s.id)
    }
    func openFolder(_ d: HubDraft) { Task { terminal("claude", account: await candidates(d.account)[0], folder: d.folder, note: "") } }

    private func terminal(_ command: String, account: String, folder: String, note key: String) {
        let q = ChatGPTHandover.quoted
        let env = NewCloudSession.folder(account).map { "export CLAUDE_CONFIG_DIR=" + q($0) } ?? "unset CLAUDE_CONFIG_DIR"
        do { try NewCloudSession.openTerminal("#!/bin/zsh -l\n\(env)\ncd \(q(folder)) || exit 1\nexec \(command)\n") } catch { notes[key] = error.localizedDescription }
    }

    private static func failure(_ d: Data) -> String {
        let t = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? L("Claude did not answer.", "Claude hat nicht geantwortet.") : Tool.shorten(t, max: 400)
    }
}

/// Whether anybody can see the window this view sits in: not minimized, hidden or fully covered.
final class WindowSight: NSView {
    var seen: Bool { window?.occlusionState.contains(.visible) ?? false }
}
struct WindowSightProbe: NSViewRepresentable {
    let view: WindowSight
    func makeNSView(context: Context) -> WindowSight { view }
    func updateNSView(_ nsView: WindowSight, context: Context) {}
}

/// What was typed and not sent yet, per field: "" for a new session, the session's id, or a chat of the Agents window
/// ("agent-new", "agent-<thread>", "chat-<session>"). A view goes as soon as another one is picked; the text must not.
@MainActor final class HubDrafts: ObservableObject {
    static let shared = HubDrafts()
    @Published private(set) var texts: [String: String] = [:]
    func text(_ key: String) -> Binding<String> {
        Binding(get: { self.texts[key] ?? "" }, set: { self.texts[key] = $0 })
    }
    /// After `text` was sent: empties its field, unless something else was typed meanwhile.
    func sent(_ text: String, from key: String) { if texts[key] == text { texts[key] = nil } }
}

/// Speech to text while you talk. The microphone runs only between the two clicks.
@MainActor final class Dictation: ObservableObject {
    @Published private(set) var listening = false
    @Published var note: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var asking = false
    var locale = Locale(identifier: L("en-US", "de-DE"))
    /// Counts the recordings: the last words of an earlier one, or of a sent text, come late and are dropped.
    private var turn = 0

    func toggle(_ onText: @escaping (String) -> Void) {
        if listening { stop(); return }
        guard !asking else { return }
        asking = true
        Task { defer { asking = false }; await start(onText) }
    }

    func start(_ onText: @escaping (String) -> Void) async {
        note = nil
        let mic = await AVCaptureDevice.requestAccess(for: .audio), speech = await SpeechRecognition.allowed()
        guard mic, speech else {
            note = L("Allow microphone and speech recognition for Deploy Center in System Settings → Privacy & Security.",
                     "Erlaube Deploy Center Mikrofon und Spracherkennung: Systemeinstellungen → Datenschutz & Sicherheit."); return
        }
        guard let rec = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), rec.isAvailable else {
            note = L("Speech recognition is not available right now.", "Die Spracherkennung ist gerade nicht verfügbar."); return
        }
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            note = L("No microphone found.", "Kein Mikrofon gefunden."); return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true; r.addsPunctuation = true
        r.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        Self.tap(input, format, r)
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); note = error.localizedDescription; return }
        request = r; listening = true
        turn += 1; let mine = turn
        task = rec.recognitionTask(with: r) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, done = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.turn == mine else { return }
                if let text, !text.isEmpty { onText(text) }
                if done { self.stop() }
            }
        }
    }

    /// Outside the main actor: the sound comes on a thread of its own.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ r: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in r.append(buffer) }
    }

    func stop() {
        guard listening else { return }
        listening = false
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); request = nil; task = nil
    }

    /// Stops and drops what is still being recognized.
    func cancel() { turn += 1; stop() }
}

struct SessionsHubView: View {
    enum Pick: Hashable { case chat(UUID?), starter, new, session(String) }
    @ObservedObject private var hub = SessionsHub.shared
    @State private var pick: Pick? = .chat(DeployChatStore.shared.threads.first?.id)
    @ObservedObject private var chats = DeployChatStore.shared
    @State private var search = ""
    @State private var allCloud = false
    @AppStorage("hubCloudOpen") private var cloudOpen = true
    @State private var unreadOnly = false
    @ObservedObject private var shelf = HubShelfStore.shared
    @State private var showArchive = false
    /// The deleted chat whose Undo line was closed; a later delete shows the line again.
    @State private var undoClosed: UUID?
    @State private var naming: HubNaming?
    @State private var newName = ""
    @State private var sight = WindowSight()

    var body: some View {
        NavigationSplitView {
            List(selection: $pick) {
                Label { Text(L("New chat", "Neuer Chat")) } icon: { Image(systemName: "plus.circle.fill").foregroundStyle(ChatLook.accent) }.tag(Pick.chat(nil))
                Label(L("Hand out tasks", "Aufgaben verteilen"), systemImage: "square.stack.3d.up").tag(Pick.starter)
                Label(L("New session", "Neue Sitzung"), systemImage: "terminal").tag(Pick.new)
                Button { ask(.newFolder(nil, nil)) } label: { Label(L("New folder", "Neuer Ordner"), systemImage: "folder.badge.plus") }.buttonStyle(.plain)
                if unreadOnly || !hub.unread.isEmpty {
                    Toggle(L("Unread only", "Nur ungelesene"), isOn: $unreadOnly).toggleStyle(.checkbox).font(.caption)
                }
                let all = entries, placed = Dictionary(grouping: all) { shelf.shelf.place($0.id, asks: $0.asks) == .list ? 0 : 1 }
                let free = placed[0] ?? [], kept = placed[1] ?? []
                rows(L("Pinned", "Angeheftet"), kept.filter { shelf.shelf.place($0.id, asks: $0.asks) == .pinned })
                if !shelf.shelf.folders.isEmpty {
                    Section(L("Folders", "Ordner")) {
                        ForEach(shelf.shelf.folders) { f in folder(f, kept.filter { shelf.shelf.place($0.id, asks: $0.asks) == .folder(f.id) }) }
                    }
                }
                rows(L("Recents", "Zuletzt"), free.filter { if case .chat = $0.what { return true }; return false })
                let sessions = free.compactMap { e -> HubSession? in if case .session(let s) = e.what { return s }; return nil }
                let local = sessions.filter { !$0.isCloud }
                section(L("Needs you", "Braucht dich"), local.filter { $0.status == .asks })
                section(L("Working", "Arbeitet"), local.filter { $0.status == .working })
                section(L("Resting", "Ruht"), local.filter { $0.status == .idle })
                let cloud = sessions.filter(\.isCloud)
                let out = cloud.filter { $0.status != .idle }, rest = cloud.filter { $0.status == .idle }
                if !out.isEmpty {
                    Section(L("Cloud, at work (\(out.count))", "Cloud, arbeitet (\(out.count))"), isExpanded: $cloudOpen) {
                        ForEach(out) { row(HubEntry(what: .session($0))) }
                    }
                }
                if !rest.isEmpty {
                    Button(allCloud ? L("Hide finished", "Fertige ausblenden") : L("Show \(rest.count) finished", "\(rest.count) fertige zeigen")) { allCloud.toggle() }.buttonStyle(.link)
                }
                if allCloud { section(L("Cloud, finished", "Cloud, fertig"), rest) }
                let archive = kept.filter { shelf.shelf.place($0.id, asks: $0.asks) == .archive }
                if !archive.isEmpty {
                    Button(showArchive ? L("Hide archive", "Archiv ausblenden") : L("Archive (\(archive.count))", "Archiv (\(archive.count))")) { showArchive.toggle() }.buttonStyle(.link)
                }
                if showArchive { rows(L("Archive", "Archiv"), archive) }
            }
            .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { n in
                TextField(L("Name", "Name"), text: $newName)
                Button("OK") { n.apply(newName, to: &shelf.shelf) }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
            .searchable(text: $search, placement: .sidebar, prompt: L("Search", "Suchen"))
            .navigationSplitViewColumnWidth(min: 240, ideal: 270)
            .scrollContentBackground(.hidden).background(ChatLook.sidebar)
            .background { Button("") { pick = .chat(nil) }.keyboardShortcut("n").opacity(0).accessibilityHidden(true) }
            .safeAreaInset(edge: .bottom) { VStack(spacing: 0) { undoLine; cloudStand } }
            .overlay { if !hub.loaded { ProgressView() } }
        } detail: {
            if case .session(let id)? = pick {
                if let s = known.first(where: { $0.id == id }) { HubConversation(s: s).id(id) }
                else { Text(L("The session has ended.", "Die Sitzung ist beendet.")).foregroundStyle(.secondary) }
            } else if case .chat(let id)? = pick {
                DeployChatView(id: id) { pick = .chat($0) }.id(id)
            } else if pick == .starter {
                SessionStarterView()
            } else {
                HubComposer { started in if let started { pick = .session(started) } }
            }
        }
        .frame(minWidth: 860, minHeight: 540)
        .onChange(of: pick) { _, new in if case .session(let id)? = new { hub.open = id } else { hub.open = nil } }
        .onDisappear { hub.open = nil }
        .background(WindowSightProbe(view: sight))
        .task {
            async let cloud: Void = hub.refreshCloud()
            await hub.refreshLocal()
            await hub.loadProfiles()
            await cloud
            var listRead: Date?, accountsRead: Date?, cloudRead = Date()
            while !Task.isCancelled {
                // Nothing is read for a window nobody can see; a short beat, so it is fresh soon after it shows again.
                if !PollPace.screensAsleep, sight.seen {
                    let factor = PollPace.now
                    if HubText.readAgain(last: listRead, working: hub.local.contains { $0.status == .working }, factor: factor, now: Date()) {
                        listRead = Date()
                        await hub.refreshLocal()
                        if case .session(_)? = pick { await hub.refreshReporting() }
                    }
                    // On its own task: it may take two minutes, and the local list goes on.
                    if Date().timeIntervalSince(cloudRead) >= Double(120 * factor) {
                        cloudRead = Date()
                        Task { await hub.refreshCloud() }
                    }
                    if accountsRead.map({ Date().timeIntervalSince($0) >= Double(60 * factor) }) ?? true {
                        accountsRead = Date()
                        await hub.refreshAccounts()
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    @ViewBuilder private var undoLine: some View {
        if let gone = chats.trash.items.last, gone.thread.id != undoClosed {
            HStack {
                Text(L("Deleted: \(Demo.mask(gone.mark?.name ?? gone.thread.title))", "Gelöscht: \(Demo.mask(gone.mark?.name ?? gone.thread.title))")).font(.caption).lineLimit(1)
                Spacer(minLength: 4)
                Button(L("Undo", "Rückgängig")) {
                    guard let back = chats.undoDelete() else { return }
                    shelf.shelf.marks[HubEntry.key(back.thread.id)] = back.mark
                    pick = .chat(back.thread.id)
                }.controlSize(.small)
                Button { undoClosed = gone.thread.id } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
            }
            .padding(.horizontal, 10).padding(.vertical, 6).background(ChatLook.sidebar)
        }
    }

    private var cloudStand: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(HubText.stand(hub.cloudAt)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if hub.cloudBusy { ProgressView().controlSize(.small) }
                else { Button(L("Reload", "Neu laden")) { Task { await hub.refreshCloud(renew: true) } }.controlSize(.small) }
            }
            if let e = hub.cloudError {
                Text(L("The cloud list could not be read: \(e)", "Die Cloud-Liste ließ sich nicht lesen: \(e)"))
                    .font(.caption).foregroundStyle(.orange).lineLimit(3).help(e)
            }
            if !hub.quota.isEmpty { Divider().padding(.vertical, 2); HubQuota(accounts: hub.quota) }
        }
        .padding(10).background(ChatLook.sidebar)
    }

    /// The sessions of the lists and the kept ones the cloud list no longer has.
    private var known: [HubSession] {
        let l = hub.local + hub.cloud
        return l + shelf.shelf.missing(from: Set(l.map(\.id)))
    }

    /// Everything the sidebar can show, searched by the name it shows.
    private var entries: [HubEntry] {
        // The cloud list carries no answer state, so it has no unread marks.
        let sessions = known.filter { !unreadOnly || hub.unread.contains($0.id) }
            .map { s in var s = s; s.name = shelf.shelf.marks[s.id]?.name ?? s.name; return s }
        let q = search.trimmingCharacters(in: .whitespaces)
        let threads = unreadOnly ? [] : chats.threads.filter { q.isEmpty || (shelf.shelf.marks[HubEntry.key($0.id)]?.name ?? $0.title).localizedCaseInsensitiveContains(q) }
        return threads.map { HubEntry(what: .chat($0)) } + HubText.sorted(sessions, search: search).map { HubEntry(what: .session($0)) }
    }

    private func ask(_ n: HubNaming) {
        switch n {
        case .folder(let id): newName = shelf.shelf.folders.first { $0.id == id }?.name ?? ""
        case .entry(let key, _): newName = shelf.shelf.marks[key]?.name ?? entries.first { $0.id == key }?.title ?? ""
        case .newFolder: newName = ""
        }
        naming = n
    }

    private func row(_ e: HubEntry) -> some View {
        HubEntryRow(entry: e, unread: hub.unread.contains(e.id), ask: ask) { id in
            if pick == .chat(id) { pick = .chat(nil) }
            chats.delete(id, mark: shelf.shelf.marks[HubEntry.key(id)]); shelf.shelf.marks[HubEntry.key(id)] = nil
        }
    }
    @ViewBuilder private func rows(_ title: String, _ l: [HubEntry]) -> some View {
        if !l.isEmpty { Section(title) { ForEach(l) { row($0) } } }
    }
    private func section(_ title: String, _ l: [HubSession]) -> some View { rows(title, l.map { HubEntry(what: .session($0)) }) }

    private func folder(_ f: HubShelf.Folder, _ l: [HubEntry]) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { f.open || !search.isEmpty }, set: { v in
            if let i = shelf.shelf.folders.firstIndex(where: { $0.id == f.id }) { shelf.shelf.folders[i].open = v }
        })) {
            ForEach(l) { row($0) }
            if l.isEmpty { Text(L("Drag chats and sessions here", "Zieh Chats und Sitzungen hierher")).font(.caption).foregroundStyle(.secondary) }
        } label: {
            HStack {
                Label(Demo.mask(f.name), systemImage: "folder").lineLimit(1)
                Spacer(minLength: 4)
                if !l.isEmpty { Text("\(l.count)").font(.caption).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { keys, _ in
                let have = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let mine = keys.compactMap { have[$0] }
                for e in mine { shelf.shelf.change(e.id, saved: e.saved) { $0.folder = f.id; $0.pinned = false; $0.archived = false } }
                return !mine.isEmpty
            }
            .contextMenu {
                Button(L("Rename…", "Umbenennen…")) { ask(.folder(f.id)) }
                Button(L("Remove folder (its content stays)", "Ordner entfernen (Inhalt bleibt)")) { shelf.shelf.removeFolder(f.id) }
            }
        }
    }
}

struct HubRow: View {
    let s: HubSession
    var unread = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: s.isCloud ? "cloud" : (s.job == nil ? "macwindow" : "terminal")).foregroundStyle(.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(Demo.mask(s.name)).fontWeight(unread ? .bold : .regular).lineLimit(1)
                if !s.project.isEmpty, !s.isCloud { Text(Demo.mask(s.project)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if s.prs > 0 { Label("\(s.prs)", systemImage: "arrow.triangle.pull").font(.caption).foregroundStyle(.secondary) }
            if unread, s.status == .idle {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityLabel(L("Unread", "Ungelesen"))
            }
            if !s.isCloud, s.status != .idle {
                Circle().fill(s.status == .asks ? Color.orange : Color.blue).frame(width: 7, height: 7)
                    .accessibilityLabel(s.status == .asks ? L("Needs you", "Braucht dich") : L("Working", "Arbeitet"))
            }
        }
    }
}

struct HubConversation: View {
    let s: HubSession
    @ObservedObject private var hub = SessionsHub.shared
    @State private var messages: [AgentMessage] = []
    @State private var seen: String?
    @ObservedObject private var drafts = HubDrafts.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(Demo.mask(s.isCloud ? "Cloud" : s.project)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let u = s.cloudURL { Button(L("Open", "Öffnen")) { NSWorkspace.shared.open(u) } }
                if let u = hub.appLink(s) { Button(L("Open in the Claude app", "In der Claude-App öffnen")) { NSWorkspace.shared.open(u) } }
                if s.job != nil {
                    Button(L("Open in Terminal", "Im Terminal öffnen")) { hub.attach(s) }
                    if s.status == .working { Button(L("Stop", "Stopp")) { Task { await hub.stop(s) } } }
                }
            }
            .padding(10)
            Divider()
            if s.isCloud {
                CloudSessionView(s: s).id(s.id)
            } else {
                ChatList(messages: messages, waiting: s.status == .working, withdraw: { Task { await SessionControlStore.shared.unsend(s.id, folder: s.project); await reload() } })
                let silent = HubText.silent(s, reporting: hub.reporting)
                if s.status == .asks {
                    Text(L("The session asks something. Answer it in its own window.", "Die Sitzung fragt etwas. Antworte in ihrem eigenen Fenster."))
                        .font(.caption).foregroundStyle(.orange).padding(6)
                }
                if silent {
                    Text(L("This session does not report in. Turn on the option session_control in the Claude Code plugin deploy-center; then you can write to it here.",
                           "Diese Sitzung meldet sich nicht. Schalte im Claude-Code-Plugin deploy-center die Option session_control ein; dann kannst du ihr hier schreiben."))
                        .font(.caption).foregroundStyle(.orange).padding(6)
                    DisclosureGroup(L("How to turn it on", "So schaltest du es ein")) { SessionControlSetup() }.font(.caption).padding(.horizontal, 10)
                    if s.job != nil { Button(L("Open in Terminal", "Im Terminal öffnen")) { hub.attach(s) }.controlSize(.small) }
                } else if s.job == nil, s.status == .idle {
                    Text(L("This session rests in another program; it reads a message only once it goes on there.",
                           "Diese Sitzung ruht in einem anderen Programm; eine Nachricht liest sie erst, wenn sie dort weiterläuft."))
                        .font(.caption).foregroundStyle(.secondary).padding(6)
                }
                HubInput(key: s.id, text: drafts.text(s.id), prompt: L("Message", "Nachricht")) {
                    let t = drafts.texts[s.id] ?? ""
                    Task { if await hub.send(t, to: s) { drafts.sent(t, from: s.id) }; await reload() }
                }
                .frame(maxWidth: ChatLook.width).padding(.horizontal, 24).padding(.vertical, 14)
                .disabled(silent)
            }
        }
        .background(ChatLook.page).navigationTitle(Demo.mask(s.name))
        .task {
            guard !s.isCloud else { return }
            Task { await hub.refreshReporting() }   // on its own: the messages do not wait for it
            while !Task.isCancelled { await reload(); try? await Task.sleep(nanoseconds: 3_000_000_000) }
        }
    }

    private func reload() async {
        let id = s.id, cwd = s.folder, root = NewCloudSession.folder(s.account), before = seen
        // Read again only when the transcript or the mailbox changed: a long one is many megabytes.
        let now = await Task.detached { (Transcript.file(session: id, cwd: cwd, config: root).flatMap { Transcript.signature($0) } ?? "-") + " " + ChatMail.signature(id) }.value
        guard now != before else { return }
        seen = now
        let r = await Task.detached { (rows: Transcript.file(session: id, cwd: cwd, config: root).map { Transcript.messages($0, limit: 100) } ?? [], box: ChatMail.read(id)) }.value
        let m = ChatMail.add(r.box, to: r.rows, session: id)
        if m != messages { messages = m }
    }
}

/// The text field with files, voice and send; the same for a chat, a new session and an answer.
/// Return sends, ⇧Return starts a new line.
struct HubInput: View {
    /// Whose field this is: only its own note shows.
    let key: String
    @Binding var text: String
    let prompt: String
    /// Sits left of the microphone: the model of a chat.
    var accessory: AnyView? = nil
    /// While set, the button stops the running answer instead of sending.
    var stop: (() -> Void)? = nil
    /// What ⌘V reads; a test brings its own, so it never touches what the person copied.
    var board = NSPasteboard.general
    var send: () -> Void
    @ObservedObject private var hub = SessionsHub.shared
    @StateObject private var voice = Dictation()
    @FocusState private var focused: Bool
    @State private var dropping = false
    @State private var pasteKey: Any?

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 12) {
                let images = ChatImages.split(text).paths
                if !images.isEmpty {
                    ChatThumbs(paths: images) { p in
                        let now = ChatImages.split(text)
                        text = ChatImages.join(now.paths.filter { $0 != p }, now.text); ChatImages.drop(p)
                    }
                }
                TextField(prompt, text: Binding(get: { ChatImages.split(text).text }, set: { text = ChatImages.join(ChatImages.split(text).paths, $0) }), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 15)).lineLimit(1...12)
                    .focused($focused).padding(.horizontal, 4)
                    .onSubmit { submit() }
                    .onKeyPress(keys: [.return], phases: .down) { k in
                        guard k.modifiers.contains(.shift), let field = NSApp.currentEvent?.window?.firstResponder as? NSTextView else { return .ignored }
                        field.insertNewlineIgnoringFieldEditor(nil); return .handled
                    }
                HStack(spacing: 12) {
                    Button { addFiles() } label: { Image(systemName: "plus").font(.system(size: 16)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                        .help(L("Add files", "Dateien anhängen")).accessibilityLabel(L("Add files", "Dateien anhängen"))
                    Spacer()
                    accessory
                    Button { talk() } label: { Image(systemName: voice.listening ? "mic.fill" : "mic").font(.system(size: 15)).foregroundStyle(voice.listening ? Color.red : Color.secondary) }
                        .help(L("Speak instead of typing", "Sprechen statt tippen"))
                        .accessibilityLabel(voice.listening ? L("Stop dictation", "Diktat beenden") : L("Dictate", "Diktieren"))
                    if let stop {
                        Button(action: stop) { round("stop.fill", on: true) }.keyboardShortcut(.cancelAction)
                            .help(L("Stop (Esc)", "Stoppen (Esc)")).accessibilityLabel(L("Stop", "Stoppen"))
                    } else if hub.busy { ProgressView().controlSize(.small) } else {
                        Button { submit() } label: { round("arrow.up", on: !empty) }.keyboardShortcut(.return, modifiers: .command)
                            .help(L("Send (↩)", "Senden (↩)")).accessibilityLabel(L("Send", "Senden")).disabled(empty)
                    }
                }.buttonStyle(.plain)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20).fill(ChatLook.field).shadow(color: .black.opacity(0.08), radius: 10, y: 3))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(dropping ? ChatLook.accent : ChatLook.line))
            .contentShape(Rectangle()).onTapGesture { focused = true }
            .dropDestination(for: URL.self) { urls, _ in add(urls.filter(\.isFileURL)) } isTargeted: { dropping = $0 }
            if let n = voice.note ?? hub.notes[key] { Text(n).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        // Taking the focus marks all of the text: the next key would replace a kept draft.
        .onAppear {
            focused = text.isEmpty
            // A text field takes only text and leaves ⌘V dead while a picture is copied.
            pasteKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                guard focused, e.charactersIgnoringModifiers == "v", e.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return e }
                return add(ChatImages.pasted(board)) ? nil : e
            }
        }
        .onDisappear { voice.cancel(); if let pasteKey { NSEvent.removeMonitor(pasteKey) }; pasteKey = nil }
    }

    private func submit() {
        guard !empty, stop == nil, !hub.busy else { return }
        voice.cancel(); send(); focused = true
    }

    private func round(_ icon: String, on: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9).fill(ChatLook.accent.opacity(on ? 1 : 0.4)))
    }

    private func talk() {
        let before = text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") ? text : text + " "
        voice.toggle { text = before + $0 }
    }

    private func addFiles() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = true
        if p.runModal() == .OK { _ = add(p.urls) }
    }
    private func add(_ files: [URL]) -> Bool {
        guard !files.isEmpty else { return false }
        let now = ChatImages.split(text), images = files.map(\.path).filter { ChatImages.isImage($0) && !now.paths.contains($0) }
        let others = files.map(\.path).filter { !ChatImages.isImage($0) }
        text = ChatImages.join(now.paths + images, now.text + (others.isEmpty ? "" : (now.text.isEmpty ? "" : "\n") + others.joined(separator: "\n") + "\n"))
        return true
    }
}

/// Per account: weekly quota left, cloud sessions running and the limit as last seen.
struct HubAccounts: View {
    @ObservedObject private var hub = SessionsHub.shared
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            ForEach(hub.accounts) { a in
                GridRow {
                    Text(Demo.mask(a.name)).lineLimit(1)
                    Text(a.freePct.map { L("\(Int($0)) % of the week free", "\(Int($0)) % der Woche frei") } ?? L("week: unknown", "Woche: unbekannt"))
                    Text(verbatim: "Cloud: \(HubText.load(running: a.running, limit: a.limit))")
                    if a.full { Text(L("full", "voll")).foregroundStyle(.orange) }
                    else if !a.signedIn, let id = a.account {
                        Button(L("Sign in to count", "Zum Zählen anmelden")) { ClaudeBrowser.shared.open(account: id) }.buttonStyle(.link)
                    }
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .help(L("Running sessions are counted on claude.ai every few minutes. The limit is how many ran when the account last refused one.",
                "Laufende Sitzungen werden alle paar Minuten auf claude.ai gezählt. Das Limit ist, wie viele liefen, als das Konto zuletzt eine ablehnte."))
    }
}

struct HubComposer: View {
    /// The id of the started local session, or nil when it runs in the cloud.
    var onStart: (String?) -> Void
    @ObservedObject private var hub = SessionsHub.shared
    @ObservedObject private var drafts = HubDrafts.shared
    @AppStorage("hubFolder") private var folder = ""
    @AppStorage("hubPlace") private var place = HubDraft.Place.local.rawValue
    @AppStorage("hubAccount") private var account = ""
    @AppStorage("hubModel") private var model = ""
    @AppStorage("hubEffort") private var effort = ""
    @AppStorage("hubMode") private var mode = "auto"

    /// Folders sessions run in, without the worktrees.
    private var folders: [String] {
        let known = hub.local.map(\.folder).filter { !$0.isEmpty && !$0.contains("/.claude/worktrees/") }
        return Array(Set(known + (folder.isEmpty ? [] : [folder]))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            ChatGreeting().frame(maxWidth: .infinity).padding(.bottom, 14)
            HubInput(key: "", text: drafts.text(""), prompt: L("Describe the task", "Beschreibe die Aufgabe")) { start() }
            // Two rows: in one they were wider than the window and cut off both sides.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(folders, id: \.self) { f in Button(Demo.mask(URL(fileURLWithPath: f).lastPathComponent)) { folder = f }.help(Demo.mask(f)) }
                        Divider()
                        Button(L("Choose …", "Wählen …")) { choose() }
                    } label: {
                        Label(folder.isEmpty ? L("Folder", "Ordner") : Demo.mask(URL(fileURLWithPath: folder).lastPathComponent), systemImage: "folder")
                    }
                    Picker(L("Place", "Ort"), selection: $place) {
                        ForEach(HubDraft.Place.allCases, id: \.rawValue) { Text(HubText.place($0)).tag($0.rawValue) }
                    }
                    Picker(L("Account", "Konto"), selection: $account) { Text(L("Automatic", "Automatisch")).tag(""); ForEach(hub.profiles, id: \.self) { Text(Demo.mask($0)).tag($0) } }
                }
                if place != HubDraft.Place.cloud.rawValue {
                    HStack(spacing: 10) {
                        Picker(L("Model", "Modell"), selection: $model) { ForEach(HubDraft.models, id: \.self) { Text(HubText.model($0)).tag($0) } }
                        Picker(L("Effort", "Aufwand"), selection: $effort) { ForEach(HubDraft.efforts, id: \.self) { Text(HubText.effort($0)).tag($0) } }
                        Picker(L("Permissions", "Rechte"), selection: $mode) { ForEach(HubDraft.modes, id: \.self) { Text(HubText.mode($0)).tag($0) } }
                    }
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize().controlSize(.small)
            if place == HubDraft.Place.cloud.rawValue {
                Text(L("The cloud uses the account's own model setting.", "Die Cloud nutzt die Modell-Einstellung des Kontos."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !hub.accounts.isEmpty { HubAccounts() }
            if hub.notes[""] != nil, !folder.isEmpty, place != HubDraft.Place.cloud.rawValue {
                Button(L("Open this folder with Claude in Terminal", "Diesen Ordner mit Claude im Terminal öffnen")) { hub.openFolder(current) }
                    .controlSize(.small)
                    .help(L("Needed once per account and folder, when Claude asks whether you trust it.",
                            "Einmal je Konto und Ordner nötig, wenn Claude fragt, ob du ihm vertraust."))
            }
            Spacer()
        }
        .padding(24).frame(maxWidth: ChatLook.width + 48).frame(maxWidth: .infinity, maxHeight: .infinity).background(ChatLook.page)
        .navigationTitle(L("New session", "Neue Sitzung"))
        .onChange(of: hub.profiles) { _, p in if !p.contains(account) { account = "" } }
    }

    private var current: HubDraft {
        HubDraft(text: drafts.texts[""] ?? "", folder: folder, place: HubDraft.Place(rawValue: place) ?? .local, account: account, model: model, effort: effort, mode: mode)
    }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }

    private func start() {
        guard !folder.isEmpty, FileManager.default.fileExists(atPath: folder) else {
            hub.notes[""] = L("Choose a folder first.", "Wähle zuerst einen Ordner."); return
        }
        let d = current, before = Set(hub.local.map(\.id))
        Task {
            guard await hub.start(d) else { return }
            drafts.sent(d.text, from: "")
            onStart(hub.local.first { !before.contains($0.id) && $0.job != nil }?.id)
        }
    }
}
