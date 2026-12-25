// Deploy Center — Agents: give a task to a Claude agent and chat with it, and chat with the Claude Code sessions
// that already run on this Mac.
// Team agents: the agents of the person's mods (~/.claude/plugins/cache/my-mods/*/…/register.ts) plus the ones the
// `claude` CLI knows. A task is a thread: agent + folder + messages; each message is one `claude -p --resume` in that
// folder, so the agent keeps its context. Threads are kept in ~/.config/deploys/agent-chats.json.
// Running sessions: the transcript (~/.claude/projects/…/<session>.jsonl) as a chat; a message goes out with
// `deploys control send` and arrives at the session's next step (shown in the chat by ChatMail.swift). The label is the assignment (same as in the
// sessions window).

import AppKit
import SwiftUI

struct AgentDef: Identifiable, Hashable {
    let name: String
    let description: String
    let model: String?
    /// The `--agents` JSON, when the CLI does not know the agent by itself (mod agents).
    let inline: String?
    var id: String { name }
}

struct AgentMessage: Codable, Hashable {
    let role: String  // "user" or "agent"
    let text: String
    let at: Date
    /// Sent with `control send` (ChatMail): whether it still waits; nil for what the thread or transcript holds.
    var mail: ChatMail.State? = nil
}

struct AgentThread: Codable, Identifiable, Hashable {
    var id = UUID()
    var agent: String
    var folder: String
    var title: String
    var session: String?
    var allowEdits = false
    var messages: [AgentMessage] = []
}

enum AgentCatalog {
    /// `name: '…'`-style fields of one `$.agent.register({…})` call.
    static func field(_ key: String, in block: String) -> String? {
        guard let r = block.range(of: "\(key):\\s*'((?:[^'\\\\]|\\\\.)*)'", options: .regularExpression) else { return nil }
        let m = String(block[r])
        guard let start = m.firstIndex(of: "'") else { return nil }
        return String(m[m.index(after: start)..<m.index(before: m.endIndex)]).replacingOccurrences(of: "\\'", with: "'")
    }

    static func tools(in block: String) -> [String] {
        guard let r = block.range(of: "\\btools:\\s*\\[[^\\]]*\\]", options: .regularExpression) else { return [] }
        return block[r].split(separator: "'").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
    }

    /// The object of one `register(…)` call: up to the `}` that closes its first `{`; braces in strings and comments do not count.
    static func registerBlock(_ part: Substring) -> String {
        var quote: Character?, escaped = false, depth = 0, i = part.startIndex
        while i < part.endIndex {
            let c = part[i], next = part.index(after: i)
            if let q = quote {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == q { quote = nil }
            } else if c == "'" || c == "\"" || c == "`" {
                quote = c
            } else if c == "/", part[next...].first == "/" {
                i = part[next...].firstIndex(where: \.isNewline) ?? part.endIndex
                continue
            } else if c == "/", part[next...].first == "*" {
                i = part[part.index(after: next)...].range(of: "*/")?.upperBound ?? part.endIndex
                continue
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 { return String(part[..<next]) }
            }
            i = next
        }
        return String(part)
    }

    /// Agents a mod registers; the name gets the mod's name in front, as in Claude Code (team:recherche).
    static func modAgents(_ source: String, mod: String) -> [AgentDef] {
        source.components(separatedBy: "agent.register(").dropFirst().compactMap { part in
            let block = registerBlock(Substring(part))
            guard let name = field("name", in: block), let prompt = field("prompt", in: block) else { return nil }
            let desc = field("description", in: block) ?? ""
            let model = field("model", in: block)
            var def: [String: Any] = ["description": desc, "prompt": prompt]
            if let model { def["model"] = model }
            let tools = tools(in: block)
            if !tools.isEmpty { def["tools"] = tools }
            let full = "\(mod):\(name)"
            let json = (try? JSONSerialization.data(withJSONObject: [full: def])).map { String(decoding: $0, as: UTF8.self) }
            return AgentDef(name: full, description: desc, model: model, inline: json)
        }
    }

    /// The names after "Available agents:" in the CLI's answer to an unknown agent (no model call).
    static func cliNames(_ text: String) -> [String] {
        guard let r = text.range(of: "Available agents:") else { return [] }
        return text[r.upperBound...].split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func load() async -> [AgentDef] {
        var out: [AgentDef] = []
        let mods = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/plugins/cache/my-mods")
        for mod in (try? FileManager.default.contentsOfDirectory(atPath: mods.path)) ?? [] {
            let dir = mods.appendingPathComponent(mod)
            for v in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
                if let s = try? String(contentsOf: dir.appendingPathComponent(v).appendingPathComponent("hooks/register.ts"), encoding: .utf8) {
                    out += modAgents(s, mod: mod).filter { d in !out.contains { $0.name == d.name } }
                }
            }
        }
        let r = await AgentRunner.claude(["-p", "--agent", "deploy-center-list-agents", "x"], cwd: nil, timeout: 30)
        for n in cliNames(String(decoding: r.out, as: UTF8.self)) where !out.contains(where: { $0.name == n }) {
            out.append(AgentDef(name: n, description: "", model: nil, inline: nil))
        }
        return out
    }
}

enum AgentRunner {
    static func claude(_ args: [String], cwd: URL?, timeout: Double, running: Tool.Running? = nil) async -> (status: Int32?, out: Data) {
        await Tool.exec("/usr/bin/env", ["PATH=" + Tool.searchPath, "claude"] + args, cwd: cwd, mergeStderr: true, timeout: timeout, running: running)
    }

    /// One turn: the reply text and the session to resume next time.
    static func ask(_ t: AgentThread, def: AgentDef?, text: String, running: Tool.Running) async -> (reply: String, session: String?, failed: Bool) {
        var args = ["-p", "--output-format", "json", "--agent", t.agent]
        if let inline = def?.inline { args += ["--agents", inline] }
        if let s = t.session { args += ["--resume", s] }
        if t.allowEdits { args += ["--permission-mode", "acceptEdits"] }
        args += ["--", text]
        let r = await claude(args, cwd: URL(fileURLWithPath: t.folder), timeout: 1800, running: running)
        guard let obj = try? JSONSerialization.jsonObject(with: r.out) as? [String: Any] else {
            let raw = String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (raw.isEmpty ? L("No answer (time limit or claude not found).", "Keine Antwort (Zeitlimit oder claude nicht gefunden).") : Tool.shorten(raw, max: 800), t.session, true)
        }
        let reply = (obj["result"] as? String) ?? ""
        return (reply.isEmpty ? L("(empty answer)", "(leere Antwort)") : reply, (obj["session_id"] as? String) ?? t.session, (obj["is_error"] as? Bool) ?? false)
    }
}

@MainActor
final class AgentsStore: ObservableObject {
    static let shared = AgentsStore()
    @Published var agents: [AgentDef] = []
    @Published var threads: [AgentThread] = []
    @Published var busy: Set<UUID> = []
    /// The process of each busy thread, to stop it.
    private var runs: [UUID: Tool.Running] = [:]
    /// Threads with an answer nobody has looked at yet (the dot in the list).
    @Published var unread: Set<UUID> = []
    /// A thread a notification asked for; the window picks it up and clears it.
    @Published var requested: UUID?
    /// The thread on screen right now; an answer to it needs no notification while the app is in front.
    var viewing: UUID?
    private var file: URL { QuitApps.configDir.appendingPathComponent("agent-chats.json") }

    /// False: the file could not be read and not be moved aside either, so it is not written over.
    private var writable = true

    init() { (threads, writable) = Self.load(file) }

    /// The saved chats. A file that is there but cannot be read is moved aside, so that the next save keeps it.
    static func load(_ file: URL) -> (threads: [AgentThread], writable: Bool) {
        if let d = try? Data(contentsOf: file), let t = try? JSONDecoder().decode([AgentThread].self, from: d) { return (t, true) }
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], true) }
        let aside = file.deletingLastPathComponent().appendingPathComponent("agent-chats-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        do { try FileManager.default.moveItem(at: file, to: aside) } catch {
            Log.write("agent-chats.json unreadable and not movable: \(error.localizedDescription)")
            return ([], false)
        }
        Log.write("agent-chats.json unreadable, moved to \(aside.lastPathComponent)")
        return ([], true)
    }

    func loadAgents() async { if agents.isEmpty { agents = await AgentCatalog.load() } }

    private func save() {
        guard writable else { return }
        try? FileManager.default.createDirectory(at: QuitApps.configDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(threads) { try? d.write(to: file, options: [.atomic]) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func create(agent: String, folder: String, task: String, allowEdits: Bool) -> UUID {
        var t = AgentThread(agent: agent, folder: folder, title: String(task.prefix(80)))
        t.allowEdits = allowEdits
        threads.insert(t, at: 0); save()
        send(t.id, task)
        return t.id
    }

    func delete(_ id: UUID) { stop(id); threads.removeAll { $0.id == id }; save() }
    func stop(_ id: UUID) { runs[id]?.cancel() }
    func stopAll() { runs.values.forEach { $0.cancel() } }

    /// Asks before quitting (or restarting) stops running agents; true when the app may go.
    func confirmQuit(restart: Bool = false) -> Bool {
        guard !busy.isEmpty else { return true }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = busy.count == 1 ? L("An agent is still working", "Ein Agent arbeitet noch") : L("\(busy.count) agents are still working", "\(busy.count) Agents arbeiten noch")
        a.informativeText = L("If Deploy Center closes now, they are stopped and their answers are lost.", "Wird Deploy Center jetzt beendet, werden sie gestoppt und ihre Antworten gehen verloren.")
        a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
        a.addButton(withTitle: restart ? L("Restart anyway", "Trotzdem neu starten") : L("Quit anyway", "Trotzdem beenden"))
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Takes the message into the thread and runs the agent on it; false when the thread is gone or still running.
    /// `resend`: ask again with the last message of the person, which is already in the thread (after an error, or after
    /// the app was closed during the turn); a trailing error text is dropped first.
    @discardableResult func send(_ id: UUID, _ text: String, resend: Bool = false) -> Bool {
        guard let i = threads.firstIndex(where: { $0.id == id }), !busy.contains(id) else { return false }
        if resend, threads[i].messages.last?.role == "agent", threads[i].messages.last?.text.hasPrefix("⚠︎ ") == true { threads[i].messages.removeLast() }
        if !resend { threads[i].messages.append(AgentMessage(role: "user", text: text, at: Date())) }
        save()
        busy.insert(id)
        let t = threads[i], run = Tool.Running()
        runs[id] = run
        Task { await answer(t, text, run) }
        return true
    }

    private func answer(_ t: AgentThread, _ text: String, _ run: Tool.Running) async {
        let id = t.id
        let r = await AgentRunner.ask(t, def: agents.first { $0.name == t.agent }, text: text, running: run)
        busy.remove(id); runs[id] = nil
        guard let j = threads.firstIndex(where: { $0.id == id }) else { return }
        threads[j].session = r.session
        let reply = run.isCancelled && r.failed ? L("Stopped.", "Gestoppt.") : r.reply
        threads[j].messages.append(AgentMessage(role: "agent", text: (r.failed ? "⚠︎ " : "") + reply, at: Date())); save()
        // A turn can last half an hour: say when it is over, unless the person stopped it or is looking at this very thread.
        if !run.isCancelled, !(NSApp.isActive && viewing == id) {
            unread.insert(id)
            Notify.agentReply(r.failed ? L("Agent failed: ", "Agent fehlgeschlagen: ") + threads[j].title : L("Agent answered: ", "Agent hat geantwortet: ") + threads[j].title,
                              reply, thread: id, failed: r.failed)
        }
    }

    /// The last message is the person's (no answer yet) or an error: it can be sent again.
    func canResend(_ id: UUID) -> Bool {
        guard !busy.contains(id), let last = threads.first(where: { $0.id == id })?.messages.last else { return false }
        return last.role == "user" || last.text.hasPrefix("⚠︎ ")
    }
    func resend(_ id: UUID) {
        guard let t = threads.first(where: { $0.id == id }),
              let user = t.messages.last(where: { $0.role == "user" }) else { return }
        send(id, user.text, resend: true)
    }
}

/// The readable part of a Claude Code transcript: what the person and the session wrote, no tool calls.
enum Transcript {
    /// `config`: the CLI folder of a saved account; nil is ~/.claude.
    static func file(session: String, cwd: String, config: String? = nil) -> URL? {
        let root = (config.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"))
            .appendingPathComponent("projects")
        let dir = String(cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let direct = root.appendingPathComponent(dir).appendingPathComponent("\(session).jsonl")
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        for d in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            let f = root.appendingPathComponent(d).appendingPathComponent("\(session).jsonl")
            if FileManager.default.fileExists(atPath: f.path) { return f }
        }
        return nil
    }

    static func text(_ content: Any?) -> String? {
        if let s = content as? String { return s }
        guard let parts = content as? [[String: Any]] else { return nil }
        let texts = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    private static func stamp(_ text: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    /// Size and change time of a transcript: when both are as before, the file is not read again.
    static func signature(_ url: URL) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return "\((a[.size] as? NSNumber)?.intValue ?? 0)/\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// The last `limit` messages; only the end of a big file is read.
    static func messages(_ url: URL, limit: Int = 40) -> [AgentMessage] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 1_000_000 ? size - 1_000_000 : 0)
        let data = (try? h.readToEnd()) ?? Data()
        var out: [AgentMessage] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = o["type"] as? String, type == "user" || type == "assistant",
                  o["isMeta"] as? Bool != true,
                  let m = o["message"] as? [String: Any], let t = text(m["content"]),
                  !t.hasPrefix("<"), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            // The time comes from the line itself: a fresh Date() per read made every message new and the list redrew each time.
            let at = (o["timestamp"] as? String).flatMap { stamp($0) } ?? Date(timeIntervalSince1970: 0)
            out.append(AgentMessage(role: type == "user" ? "user" : "agent", text: t, at: at))
        }
        return Array(out.suffix(limit))
    }
}

struct AgentsView: View {
    enum Pick: Hashable { case thread(UUID), session(String), new }
    @ObservedObject private var store = AgentsStore.shared
    @ObservedObject private var control = SessionControlStore.shared
    @State private var pick: Pick? = .new

    var body: some View {
        NavigationSplitView {
            List(selection: $pick) {
                Label(L("New task", "Neue Aufgabe"), systemImage: "plus.bubble").tag(Pick.new)
                Section(L("Team agents", "Team-Agents")) {
                    ForEach(store.threads) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                if store.unread.contains(t.id) { Circle().fill(Color.accentColor).frame(width: 8, height: 8).accessibilityLabel(L("unread answer", "ungelesene Antwort")) }
                                Text(Demo.mask(t.title)).lineLimit(1)
                            }
                            Text("\(t.agent) · \(Demo.mask(URL(fileURLWithPath: t.folder).lastPathComponent))" + (store.busy.contains(t.id) ? " · …" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(Pick.thread(t.id))
                        .contextMenu {
                            if store.busy.contains(t.id) { Button(L("Stop", "Stoppen")) { store.stop(t.id) } }
                            Button(L("Delete", "Löschen"), role: .destructive) { askDelete(t) }
                        }
                    }
                }
                Section(L("Running sessions", "Laufende Sitzungen")) {
                    // Not the ended ones; the last good answer, so one failed read does not close the open chat.
                    ForEach(control.lastLive) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Demo.mask(control.labels[s.session] ?? s.folder)).lineLimit(1)
                            Text("\(Demo.mask(s.folder)) · \(SessionControlText.state(s))").font(.caption).foregroundStyle(.secondary)
                        }.tag(Pick.session(s.session))
                    }
                }
            }
            .frame(minWidth: 240)
        } detail: {
            switch pick {
            case .thread(let id)?: AgentThreadView(id: id).id(id)
            case .session(let id)?:
                if let s = control.lastLive.first(where: { $0.session == id }) { SessionChatView(s: s).id(id) }
                else { Text(L("The session has ended.", "Die Sitzung ist beendet.")).foregroundStyle(.secondary) }
            default: NewAgentTaskView { pick = .thread($0) }
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .task { control.window("agents", open: true); control.start(); await control.refresh(); await store.loadAgents() }
        .onChange(of: store.requested) { _, id in if let id { pick = .thread(id); store.requested = nil } }
        .onAppear { control.window("agents", open: true); if let id = store.requested { pick = .thread(id); store.requested = nil } }
        .onDisappear { control.window("agents", open: false) }
    }

    private func askDelete(_ t: AgentThread) {
        let a = NSAlert()
        a.messageText = L("Delete “\(t.title)”?", "„\(t.title)“ löschen?")
        a.informativeText = store.busy.contains(t.id) ? L("The agent is stopped and the chat is gone for good.", "Der Agent wird gestoppt, und der Verlauf ist dann weg.")
            : L("The chat is gone for good.", "Der Verlauf ist dann weg.")
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.addButton(withTitle: L("Delete", "Löschen"))
        if a.runModal() == .alertSecondButtonReturn { store.delete(t.id) }
    }
}

struct NewAgentTaskView: View {
    var onCreate: (UUID) -> Void
    @ObservedObject private var store = AgentsStore.shared
    @AppStorage("agentsLastAgent") private var agent = ""
    @AppStorage("agentsLastFolder") private var folder = ""
    @ObservedObject private var drafts = HubDrafts.shared
    @State private var allowEdits = false

    var body: some View {
        Form {
            Picker(L("Agent", "Agent"), selection: $agent) {
                ForEach(store.agents) { a in Text(a.name + (a.model.map { " (\($0))" } ?? "")).tag(a.name) }
            }
            if let d = store.agents.first(where: { $0.name == agent })?.description, !d.isEmpty {
                Text(d).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if Demo.on { LabeledContent(L("Folder", "Ordner"), value: Demo.path(folder)) }
                else { TextField(L("Folder", "Ordner"), text: $folder) }
                Button(L("Choose …", "Wählen …")) {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                    if p.runModal() == .OK, let u = p.url { folder = u.path }
                }
            }
            Toggle(L("May change files", "Darf Dateien ändern"), isOn: $allowEdits)
            TextField(L("Task", "Aufgabe"), text: drafts.text("agent-new"), axis: .vertical).lineLimit(4...12)
            Button(L("Assign", "Zuteilen")) {
                let task = drafts.texts["agent-new"] ?? ""
                onCreate(store.create(agent: agent, folder: folder, task: task, allowEdits: allowEdits)); drafts.sent(task, from: "agent-new")
            }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(agent.isEmpty || (drafts.texts["agent-new"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || !FileManager.default.fileExists(atPath: folder))
        }
        .formStyle(.grouped)
        .onAppear { if folder.isEmpty { folder = FileManager.default.homeDirectoryForCurrentUser.path } }
        .onChange(of: store.agents) { _, a in if !a.contains(where: { $0.name == agent }) { agent = a.first?.name ?? "" } }
    }
}

struct ChatList: View {
    let messages: [AgentMessage]
    let waiting: Bool
    /// The button under a sent message that still waits.
    var withdraw: (() -> Void)? = nil
    /// An answer may quote a log or a web page (prompt injection): only web links stay clickable, each with its domain.
    /// Chat texts quote files, paths and names, too many to replace one by one: demo mode hides them.
    static func shown(_ text: String, demo: Bool = Demo.on) -> AttributedString {
        demo ? AttributedString(L("Hidden in demo mode", "Im Demo-Modus ausgeblendet")) : ClaudeAI.rendered(text)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(messages.enumerated()), id: \.offset) { i, m in
                        HStack {
                            if m.role == "user" { Spacer(minLength: 60) }
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Self.shown(m.text)).textSelection(.enabled).padding(8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(m.role == "user" ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1)))
                                if let state = m.mail {
                                    HStack(spacing: 6) {
                                        Text(ChatMail.line(state, at: m.at)).font(.caption2).foregroundStyle(.secondary)
                                        if state == .waiting, let withdraw { Button(L("Withdraw …", "Zurückziehen …"), action: withdraw).buttonStyle(.link).font(.caption2) }
                                    }
                                }
                            }
                            if m.role != "user" { Spacer(minLength: 60) }
                        }.id(i)
                    }
                    if waiting { ProgressView().controlSize(.small).id(-1) }
                }.padding()
            }
            // The last message, not the count: at the reader's cap (40, 100) the count stays the same.
            .onChange(of: messages.last) { _, _ in withAnimation { proxy.scrollTo(waiting ? -1 : messages.count - 1, anchor: .bottom) } }
            .onAppear { proxy.scrollTo(messages.count - 1, anchor: .bottom) }
        }
        .environment(\.openURL, OpenURLAction { SafeLink.ok($0) ? .systemAction : .discarded })
    }
}

struct ChatInput: View {
    /// Whose draft this is: it stays with that chat and comes back with it.
    let key: String
    let disabled: Bool
    /// True when the message was taken; the text stays in the field otherwise.
    let send: @MainActor (String) async -> Bool
    @ObservedObject private var drafts = HubDrafts.shared
    @State private var sending = false
    var body: some View {
        HStack(alignment: .bottom) {
            TextField(L("Message", "Nachricht"), text: drafts.text(key), axis: .vertical).lineLimit(1...6).textFieldStyle(.roundedBorder)
            Button(L("Send", "Senden")) {
                let sent = drafts.texts[key] ?? ""
                sending = true
                Task {
                    if await send(sent) { drafts.sent(sent, from: key) }
                    sending = false
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(disabled || sending || (drafts.texts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.padding(10)
    }
}

struct AgentThreadView: View {
    let id: UUID
    @ObservedObject private var store = AgentsStore.shared
    var body: some View {
        if let t = store.threads.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                HStack {
                    Text(t.agent).font(.headline)
                    Text(Demo.path(t.folder)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if t.allowEdits { Text(L("may change files", "darf Dateien ändern")).font(.caption).foregroundStyle(.orange) }
                    if store.busy.contains(id) { Button(L("Stop", "Stoppen")) { store.stop(id) } }
                }.padding(10)
                Divider()
                ChatList(messages: t.messages, waiting: store.busy.contains(id))
                Divider()
                if store.canResend(id) {
                    HStack {
                        Text(t.messages.last?.role == "user" ? L("No answer yet.", "Noch keine Antwort.") : L("The last turn failed.", "Der letzte Zug ist fehlgeschlagen."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L("Send again", "Nochmal senden")) { store.resend(id) }
                        Spacer()
                    }.padding(.horizontal, 10).padding(.top, 6)
                }
                ChatInput(key: "agent-\(id.uuidString)", disabled: store.busy.contains(id)) { store.send(id, $0) }
            }
            .onAppear { store.viewing = id; store.unread.remove(id) }
            .onDisappear { if store.viewing == id { store.viewing = nil } }
            .onChange(of: store.unread) { _, u in if u.contains(id), NSApp.isActive { store.unread.remove(id) } }
        }
    }
}

struct SessionChatView: View {
    let s: ControlSession
    @ObservedObject private var control = SessionControlStore.shared
    @State private var messages: [AgentMessage] = []
    @State private var label = ""
    @State private var seen: String?   // signature of the transcript that `messages` came from

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if Demo.on { Text(Demo.mask(label)).lineLimit(1) }
                else {
                    TextField(L("Assignment (label)", "Zuteilung (Label)"), text: $label).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                        .onSubmit { control.setLabel(s, label) }
                }
                Text("\(Demo.mask(s.folder)) · \(SessionControlText.state(s))").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Reload", "Neu laden")) { reload(force: true) }
            }.padding(10)
            Divider()
            ChatList(messages: messages, waiting: false, withdraw: { Task { await control.unsend(s.session, folder: s.folder); reload(force: true) } })
            if let m = control.message { Text(Demo.text(m, words: [s.folder, label])).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10) }
            Divider()
            ChatInput(key: "chat-\(s.session)", disabled: false) { text in
                let ok = await control.send(s, text: text)
                reload(force: true)
                return ok
            }
        }
        .onAppear { label = control.labels[s.session] ?? ""; reload(force: true) }
        .onChange(of: s.session) { _, _ in label = control.labels[s.session] ?? ""; seen = nil; reload(force: true) }
        .task(id: s.session) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                reload()
            }
        }
    }

    /// Reads off the main thread, and only when a file's size or change time moved.
    private func reload(force: Bool = false) {
        let session = s.session, cwd = s.cwd
        let before = seen
        Task {
            let result: (sig: String, rows: [AgentMessage], box: ChatMail.Box)? = await Task.detached(priority: .utility) { () -> (sig: String, rows: [AgentMessage], box: ChatMail.Box)? in
                let f = Transcript.file(session: session, cwd: cwd)
                let sig = (f.flatMap { Transcript.signature($0) } ?? "-") + " " + ChatMail.signature(session)
                if !force, sig == before { return nil }
                return (sig, f.map { Transcript.messages($0) } ?? [], ChatMail.read(session))
            }.value
            guard let r = result, session == s.session else { return }
            seen = r.sig
            let rows = ChatMail.add(r.box, to: r.rows, session: session)
            if rows != messages { messages = rows }
        }
    }
}
