// Deploy Center — "Hand out tasks": one place to start Claude sessions. Pick a project, write one task per line, start:
// `deploys dispatch start` opens cloud sessions and shares them out over the saved accounts, the ones with quota left
// first. What finds no room waits here and goes out by itself. Below: every account with its use and new quota.

import SwiftUI

struct StarterAccount: Decodable, Identifiable, Equatable {
    let name: String
    let email: String?
    let week: Double?
    let resetsAt: Double?
    let ready: Bool
    let allowed: Bool
    let coolUntil: Double?
    let out: Int
    var id: String { name }

    /// Why it gets no session right now; nil when it does.
    var blocked: String? {
        if !allowed { return L("not allowed yet", "noch nicht freigegeben") }
        if !ready { return L("full", "voll") }
        if coolUntil != nil { return L("takes no more right now", "nimmt gerade keine mehr") }
        return nil
    }
}

struct StarterTask: Decodable, Identifiable, Equatable {
    let id: String, repo: String, text: String
    let why: String?
}

struct StarterResult: Decodable, Equatable {
    struct Session: Decodable, Equatable { let repo: String; let status: String; let session: String?; let tasks: Int; let account: String }
    let tasks: Int, waiting: Int
    let why: String?
    let started: [Session]

    var summary: String {
        var parts: [String] = []
        if !started.isEmpty {
            parts.append(started.count == 1 ? L("1 session started", "1 Sitzung gestartet") : L("\(started.count) sessions started", "\(started.count) Sitzungen gestartet"))
        }
        if waiting > 0 {
            parts.append(waiting == 1 ? L("1 task waits for room and goes out by itself", "1 Aufgabe wartet auf Platz und startet von selbst")
                                      : L("\(waiting) tasks wait for room and go out by themselves", "\(waiting) Aufgaben warten auf Platz und starten von selbst"))
        }
        return parts.joined(separator: " · ")
    }
}

enum Starter {
    /// The tasks go in over stdin: they are no arguments anyone can read in the process list.
    static func arguments(repo: String, sessions: Int) -> [String] {
        ["dispatch", "start", "--repo", repo] + (sessions > 0 ? ["--sessions", String(sessions)] : []) + ["--yes", "-", "--json"]
    }
    /// A start without an answer may run anyway: its project is held for a while, like an unsure deploy. Kept over a restart.
    static let unsureKey = "starterUnsure"
    /// The saved holds that still count, by project (seconds since 1970). Pure.
    static func holds(_ saved: [String: Double], now: Date) -> [String: Double] {
        saved.filter { now.timeIntervalSince1970 - $0.value < Timing.unsureWait }
    }
    /// Said instead of "try again" after a start that got no answer. Pure.
    static func unsureNote(since: Double) -> String {
        let until = uiTime(Date(timeIntervalSince1970: since + Timing.unsureWait))
        return L("No answer in time. The sessions may already be running: look under “Waiting for room” and at claude.ai/code first. Start is locked for this project until \(until).",
                 "Keine Antwort in der Zeit. Die Sitzungen können schon laufen: erst unter „Warten auf Platz“ und auf claude.ai/code nachsehen. Starten ist für dieses Projekt bis \(until) gesperrt.")
    }

    static func approve() throws {
        try NewCloudSession.openTerminal("#!/bin/zsh -l\n\(ChatGPTHandover.quoted(Tool.path)) dispatch approve\n")
    }
}

struct SessionStarterView: View {
    @AppStorage("newCloudSessionRepo") private var repo = ""
    @AppStorage("starterSessions") private var sessions = 0
    @ObservedObject private var drafts = HubDrafts.shared
    @State private var repos: [String] = []
    @State private var accounts: [StarterAccount]?
    @State private var waiting: [StarterTask] = []
    @State private var result: StarterResult?
    @State private var failure: String?
    @State private var busy = false
    @State private var unsure = Starter.holds(UserDefaults.standard.dictionary(forKey: Starter.unsureKey) as? [String: Double] ?? [:], now: Date())
    private static let draft = "starter"

    private var tasks: [String] { NewCloudSession.tasks(drafts.texts[Self.draft] ?? "") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Hand out tasks", "Aufgaben verteilen")).font(.title2)
                Text(L("One task per line. Deploy Center starts the sessions in the cloud and shares them out over your accounts. They open pull requests; nothing goes live.",
                       "Eine Aufgabe pro Zeile. Deploy Center startet die Sitzungen in der Cloud und verteilt sie auf deine Konten. Sie öffnen Pull Requests; live geht nichts."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker(L("Project", "Projekt"), selection: $repo) {
                        if !repos.contains(repo) { Text(repo.isEmpty ? L("Choose …", "Wählen …") : Demo.mask(repo)).tag(repo) }
                        ForEach(repos, id: \.self) { Text(Demo.mask($0)).tag($0) }
                    }
                    Picker(L("Sessions", "Sitzungen"), selection: $sessions) {
                        Text(L("Automatic", "Automatisch")).tag(0)
                        ForEach(1...10, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .fixedSize()
                    .help(L("Automatic: at most three, neighbouring tasks together.", "Automatisch: höchstens drei, benachbarte Aufgaben zusammen."))
                }
                TextEditor(text: drafts.text(Self.draft)).font(.body).frame(minHeight: 150)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                    .accessibilityLabel(L("Tasks", "Aufgaben"))
                HStack {
                    Button(L("Start", "Starten")) { Task { await start() } }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                        .disabled(busy || tasks.isEmpty || !NewCloudSession.validRepo(repo) || unsure[repo] != nil)
                    if busy { ProgressView().controlSize(.small); Text(L("Starting …", "Starte …")).font(.callout).foregroundStyle(.secondary) }
                    if let result, !busy { Text(result.summary).font(.callout) }
                }
                if let failure { ErrorText(failure) }
                if let since = unsure[repo] { ErrorText(Starter.unsureNote(since: since)) }
                if let result, !busy { started(result) }
                if !waiting.isEmpty { waitingList }
                Divider()
                accountList
            }
            .padding(24).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
        }
        .task {
            repos = (try? await Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60)) ?? []
            while !Task.isCancelled {
                let live = Starter.holds(unsure, now: Date())
                if live != unsure { unsure = live }
                if !PollPace.screensAsleep, !busy { await load() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    private func started(_ r: StarterResult) -> some View {
        ForEach(Array(r.started.enumerated()), id: \.offset) { _, s in
            HStack {
                Image(systemName: s.session == nil ? "questionmark.circle" : "checkmark.circle.fill").foregroundStyle(s.session == nil ? Color.secondary : Color.green)
                Text(Demo.mask(s.account))
                Text(s.tasks == 1 ? L("1 task", "1 Aufgabe") : L("\(s.tasks) tasks", "\(s.tasks) Aufgaben")).foregroundStyle(.secondary)
                if let u = s.session.flatMap(URL.init(string:)) { Button(L("Open", "Öffnen")) { SafeLink.open(u) }.buttonStyle(.link) }
                else { Text(L("no clear answer, it may run", "keine klare Antwort, sie läuft vielleicht")).foregroundStyle(.secondary) }
            }.font(.callout)
        }
    }

    private var waitingList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Waiting for room", "Warten auf Platz")).font(.subheadline.bold())
            ForEach(waiting) { t in
                HStack {
                    Text("\(Demo.mask(t.repo)): \(Demo.mask(t.text))").lineLimit(1).help(t.why ?? "")
                    Spacer()
                    Button(L("Take back", "Zurücknehmen")) { Task { await drop(t) } }.buttonStyle(.link).disabled(busy)
                }.font(.callout)
            }
        }
    }

    private var accountList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Accounts", "Konten")).font(.subheadline.bold())
                Spacer()
                if accounts?.contains(where: { !$0.allowed }) == true {
                    Button(L("Allow accounts …", "Konten freigeben …")) {
                        do { try Starter.approve() } catch { failure = error.localizedDescription }
                    }
                    .help(L("Claude asks once per account in Terminal whether it may work in Deploy Center's start folder.",
                            "Claude fragt je Konto einmal im Terminal, ob es im Startordner von Deploy Center arbeiten darf."))
                }
            }
            if let accounts {
                if accounts.isEmpty { Text(L("No saved account is signed in.", "Kein gespeichertes Konto ist angemeldet.")).font(.callout).foregroundStyle(.secondary) }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                    ForEach(accounts) { a in
                        GridRow {
                            Text(Demo.mask(a.email ?? a.name)).lineLimit(1)
                            Text(a.week.map { L("\(ClaudeLimitText.percent($0)) used", "\(ClaudeLimitText.percent($0)) verbraucht") } ?? L("use unknown", "Verbrauch unbekannt")).monospacedDigit()
                            Text(a.resetsAt.map { L("new quota \(ClaudeLimitText.when($0))", "neues Kontingent \(ClaudeLimitText.when($0))") } ?? "")
                            Text(a.out == 1 ? L("1 session handed out", "1 Sitzung vergeben") : L("\(a.out) sessions handed out", "\(a.out) Sitzungen vergeben"))
                            Text(a.blocked ?? "").foregroundStyle(Color.warningText)
                        }
                    }
                }.font(.callout).foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
    }

    private func load() async {
        if let a = try? await Tool.json(["dispatch", "accounts", "--json"], as: [StarterAccount].self, timeout: 60) { accounts = a }
        if let w = try? await Tool.json(["dispatch", "waiting", "--json"], as: [StarterTask].self, timeout: 20) { waiting = w }
    }

    private func start() async {
        let text = drafts.texts[Self.draft] ?? "", list = tasks, project = repo
        guard Starter.holds(unsure, now: Date())[project] == nil else { return }
        busy = true; failure = nil; result = nil
        do {
            // Every account may be asked for its quota first, and each session takes a few seconds.
            let d = try await Tool.run(Starter.arguments(repo: repo, sessions: sessions), stdin: list.joined(separator: "\n") + "\n", timeout: 600)
            result = try JSONDecoder().decode(StarterResult.self, from: d)
            drafts.sent(text, from: Self.draft)
        } catch let e as ToolError where e.timedOut {
            unsure = Starter.holds(unsure, now: Date())
            unsure[project] = Date().timeIntervalSince1970
            UserDefaults.standard.set(unsure, forKey: Starter.unsureKey)
        } catch { failure = (error as? ToolError)?.message ?? error.localizedDescription }
        busy = false
        await load()
    }

    private func drop(_ t: StarterTask) async {
        do { _ = try await Tool.run(["dispatch", "drop", t.id], timeout: 30) } catch { failure = (error as? ToolError)?.message ?? error.localizedDescription }
        await load()
    }
}
