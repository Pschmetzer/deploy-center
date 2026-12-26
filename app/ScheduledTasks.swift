// Deploy Center — Settings > Tasks: `deploys tasks` without a terminal.
// Prompt blocks of your own go to a Claude Code routine in the cloud for the repos you pick, once, hourly, daily or
// weekly, to the routine of the Claude account signed in now. The routine opens pull requests; nothing is deployed.
// All the work is in lib/x-tasks.sh; this view reads `deploys tasks status --json` and writes the whole file through
// `deploys tasks save`, which checks it first. (Not named `Task`: that is Swift's own `Task { … }`.)

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TaskBlock: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var text: String
}

struct TaskSchedule: Codable, Hashable {
    var kind: String            // once | hourly | daily | weekly
    var at: String?
    var date: String?
    var minute: Int?
    var days: [Int]?
}

struct TaskFire: Codable, Hashable {
    let status: String
    let slot: String?
    let session: String?
    let error: String?
    /// "no-token": the routine exists but has no token yet (needs-setup only).
    var reason: String? = nil
    var routine: String? = nil
}

/// Pure rules for the task list: the last runs kept here (the script keeps only the last one), copies, undo.
enum TaskRules {
    /// The slots seen per task, newest first, at most 10; a run (status + slot) is added once, an update of the
    /// same slot (pending -> fired) replaces the older line.
    static func record(_ history: [String: [TaskFire]], tasks: [ScheduledTask]) -> [String: [TaskFire]] {
        var h = history.filter { id, _ in tasks.contains { $0.id == id } }
        for t in tasks {
            guard let l = t.last else { continue }
            var list = h[t.id] ?? []
            if let i = list.firstIndex(where: { $0.slot != nil && $0.slot == l.slot }) { list[i] = l }
            else if list.first != l { list.insert(l, at: 0) }
            h[t.id] = Array(list.prefix(10))
        }
        return h
    }

    /// The pickers' minute choices: every 5 minutes, plus the saved one when the CLI set another.
    static func minutes(with current: Int) -> [Int] {
        Set(Array(stride(from: 0, to: 60, by: 5)) + [current]).sorted()
    }

    /// Whether a one-time date and time lies before now (it would never be sent).
    static func isPast(date: String?, at: String?, now: Date = Date()) -> Bool {
        guard let date, let at else { return false }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        guard let d = f.date(from: date + " " + at) else { return false }
        return d < now
    }

    /// What an imported file adds to the tasks here. Nothing here is overwritten: an equal block or task is left out, a
    /// taken id gets a new one (the imported tasks follow it), imported tasks come switched off, and an account this Mac
    /// does not know becomes "the one signed in".
    static func merge(blocks: [TaskBlock], tasks: [ScheduledTask], imported: (blocks: [TaskBlock], tasks: [ScheduledTask]),
                      accounts: Set<String>) -> (blocks: [TaskBlock], tasks: [ScheduledTask]) {
        func free(_ id: String, _ taken: Set<String>) -> String {
            var new = id, k = 2
            while taken.contains(new) { new = "\(id.prefix(28))-\(k)"; k += 1 }
            return new
        }
        var newBlocks: [TaskBlock] = [], newTasks: [ScheduledTask] = [], rename: [String: String] = [:]
        var blockIds = Set(blocks.map(\.id)), taskIds = Set(tasks.map(\.id))
        for var b in imported.blocks {
            if let same = (blocks + newBlocks).first(where: { $0.name == b.name && $0.text == b.text }) { rename[b.id] = same.id; continue }
            let id = free(b.id, blockIds)
            rename[b.id] = id; b.id = id; blockIds.insert(id); newBlocks.append(b)
        }
        for var t in imported.tasks {
            t.blocks = t.blocks.map { rename[$0] ?? $0 }
            if let a = t.account, !accounts.contains(a) { t.account = nil }
            if (tasks + newTasks).contains(where: { $0.repo == t.repo && $0.name == t.name && $0.blocks == t.blocks && $0.schedule == t.schedule }) { continue }
            t.id = free(t.id, taskIds); taskIds.insert(t.id); t.on = false; t.last = nil; newTasks.append(t)
        }
        return (newBlocks, newTasks)
    }

    /// A copy: no id (the editor's save makes one), switched off, never sent.
    static func duplicate(_ t: ScheduledTask) -> ScheduledTask {
        var c = t; c.id = ""; c.on = false; c.last = nil
        c.name = (t.name ?? t.repo) + L(" (copy)", " (Kopie)")
        return c
    }

    /// The task list with `t` put back (undo of a delete): at its old place when known, never twice.
    static func restore(_ t: ScheduledTask, at index: Int, in tasks: [ScheduledTask]) -> [ScheduledTask] {
        guard !tasks.contains(where: { $0.id == t.id }) else { return tasks }
        var out = tasks; out.insert(t, at: min(max(0, index), out.count)); return out
    }
}

struct ScheduledTask: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var repo: String
    var blocks: [String]
    var schedule: TaskSchedule
    var model: String?
    var on: Bool?
    var account: String?
    /// Filled by `tasks status` only; never written back.
    var runsOn: TaskRunsOn? = nil
    var last: TaskFire?
    /// The last 10 sends, newest first (`tasks status`); nil from an older CLI.
    var recent: [TaskFire]? = nil

    /// What goes into tasks.json: everything but what `tasks status` adds (the last send, the account it runs on).
    var saved: ScheduledTask { var t = self; t.last = nil; t.runsOn = nil; t.recent = nil; return t }
}

struct TaskAccount: Decodable, Identifiable, Hashable {
    let id: String
    let label: String?
    let routines: [String: String]
    let tokens: [String]
    var title: String { label ?? String(id.prefix(8)) }
}

struct TaskRunsOn: Codable, Hashable {
    let label: String
    let signedIn: Bool
    let week: Double?
}

struct TasksStatus: Decodable {
    let perDay: Int?
    let perTask: Int?
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
    let scheduled: Bool
    let active: String?
    let accounts: [TaskAccount]
    let needsSetup: [String]
    /// Every Claude login saved on this Mac, id → name ("default" = the CLI's own login).
    let logins: [String: String]?
}

/// What "Import tasks …" shows before it adds anything.
private struct TasksImport: Identifiable {
    let id = UUID()
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
}

private struct TasksImportFile: Decodable {
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
}

private struct TasksFile: Encodable {
    let version = 1
    let perDay: Int?
    let perTask: Int?
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
}

struct TasksSettings: View {
    @State private var status: TasksStatus?
    @State private var readError: String?
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false
    @State private var editTask: ScheduledTask?
    @State private var editBlock: TaskBlock?
    /// Why the last "Save" of the open editor did not go through.
    @State private var editorError: String?
    @State private var sendNow: ScheduledTask?
    @State private var deleting: ScheduledTask?
    @State private var deletingBlock: TaskBlock?
    /// A shared task from the clipboard, waiting for "Import" (and a repo where the file names none).
    @State private var pasted: TaskShare.Pasted?
    @State private var pastedRepo = ""
    @State private var templates: [TaskBlock] = []
    /// The last deleted task and where it stood, for "Undo".
    @State private var undoTask: (task: ScheduledTask, index: Int)?
    @State private var runs: [String: [TaskFire]] = (try? JSONDecoder().decode([String: [TaskFire]].self, from: UserDefaults.standard.data(forKey: "taskRunHistory") ?? Data())) ?? [:]
    @State private var setupAccount = ""
    @State private var showSetup = false
    @State private var setupLabel = ""
    @State private var setupModel = "sonnet"
    @State private var routineId = ""
    @State private var token = ""
    @State private var watching = ""
    @State private var tokenTask: Task<Void, Never>?
    @State private var importing: TasksImport?
    @State private var repos: [String] = []

    static let models = ["sonnet", "haiku", "opus"]

    /// The name of an account: the one you gave it, else its saved login, else the start of its id.
    private func accountName(_ id: String) -> String {
        if let l = status?.accounts.first(where: { $0.id == id })?.label { return l }
        if let n = status?.logins?[id] { return n == "default" ? L("CLI login", "CLI-Anmeldung") : n }
        return String(id.prefix(8))
    }

    /// One account with a routine and its token serves every task, whoever is signed in.
    private var ready: Bool { status?.accounts.contains { !$0.tokens.isEmpty } ?? false }

    /// Routines that are set up but have no token yet (the one step left when nothing can send).
    private var tokenless: [(account: TaskAccount, routine: String)] {
        guard !ready else { return [] }
        return (status?.accounts ?? []).flatMap { a in Set(a.routines.values).sorted().map { (a, $0) } }
    }

    /// Accounts that a task wanted, or the one signed in, that have no routine yet ("none": nobody signed in).
    private var missing: [String] {
        if ready || !tokenless.isEmpty { return [] }
        let have = Set(status?.accounts.filter { !$0.routines.isEmpty }.map(\.id) ?? [])
        var out = (status?.needsSetup ?? []).filter { !have.contains($0) }
        if let a = status?.active, !have.contains(a), !out.contains(a) { out.insert(a, at: 0) }
        return out
    }

    var body: some View {
        Section {
            Text(L("Your own prompts go to a Claude Code routine in the cloud, for the repos you pick, once, every hour, every day or every week. The routine works in the repo and opens a few pull requests. Nothing is deployed, nothing is force-pushed.",
                   "Deine eigenen Prompts gehen an eine Claude-Code-Routine in der Cloud, für die Repos, die du wählst: einmal, stündlich, täglich oder wöchentlich. Die Routine arbeitet im Repo und öffnet wenige Pull Requests. Es wird nichts deployt und nichts force-gepusht."))
                .font(.caption).foregroundStyle(.secondary)
            if let e = readError {
                Text(L("Could not read the tasks: ", "Aufgaben nicht lesbar: ") + LogTools.maskSecrets(e)).font(.caption).foregroundStyle(Color.dangerText)
            }
            ForEach(missing, id: \.self) { a in
                Label(a == "none" ? L("No Claude account is signed in on this Mac, so tasks are not sent.", "Auf diesem Mac ist kein Claude-Konto angemeldet, daher gehen keine Aufgaben raus.")
                                  : L("Set up tasks for the Claude account \(accountName(a)): nothing is sent until one account has a routine.",
                                      "Aufgaben für das Claude-Konto \(accountName(a)) einrichten: Bis ein Konto eine Routine hat, geht nichts raus."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.warningText)
                if a != "none" {
                    Button(L("Set up this account …", "Dieses Konto einrichten …")) { setupAccount = a; showSetup = true }.disabled(busy)
                }
            }
            ForEach(tokenless, id: \.routine) { x in
                Label(L("The routine \(x.routine) of \(x.account.title) has no token yet, so nothing is sent. One click: Get the token, then copy it on the page (Trigger › + › API › Generate token).",
                        "Die Routine \(x.routine) von \(x.account.title) hat noch keinen Schlüssel, daher geht nichts raus. Ein Klick: Schlüssel holen, dann auf der Seite kopieren (Trigger › + › API › Generate token)."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.warningText)
                if watching == x.routine {
                    Text(Self.watchHint).font(.caption).foregroundStyle(.secondary)
                    Button(L("Cancel", "Abbrechen")) { tokenTask?.cancel() }
                } else {
                    Button(L("Get the token …", "Schlüssel holen …")) { tokenTask = Task { await fetchToken(routine: x.routine) } }
                        .disabled(busy || !watching.isEmpty)
                }
            }
            if ready, let s = status, s.accounts.count < (s.logins?.count ?? 0) {
                Text(L("All Claude accounts on this Mac use the routines set up here: a routine runs on its own account, whoever is signed in.",
                       "Alle Claude-Konten auf diesem Mac nutzen die hier eingerichteten Routinen: Eine Routine läuft auf ihrem eigenen Konto, egal wer angemeldet ist."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(L("Send by themselves at their times", "Zu ihren Zeiten selbst senden"), isOn: Binding(
                get: { status?.scheduled ?? false },
                set: { on in Task {
                    if on, !(await OwnerCheck.confirm(L("let the tasks that are switched on go to Claude by themselves", "die eingeschalteten Aufgaben selbst an Claude senden lassen"))) { return }
                    await run(["tasks", "schedule", on ? "on" : "off"]) } }))
                .disabled(busy || status == nil)
            Text(L("Checked every 10 minutes while this Mac is awake; each time a task is meant to run goes out once. A Mac that sleeps at the time sends it when it wakes, on the same day (hourly tasks up to 50 minutes late, the others up to 6 hours).",
                   "Wird alle 10 Minuten geprüft, solange der Mac wach ist; jeder vorgesehene Termin geht einmal raus. Schläft der Mac, geht er beim Aufwachen am selben Tag raus (stündliche Aufgaben bis 50 Minuten später, die anderen bis 6 Stunden)."))
                .font(.caption).foregroundStyle(.secondary)
            if let s = status {
                if s.tasks.isEmpty {
                    Text(L("No tasks yet.", "Noch keine Aufgaben.")).foregroundStyle(.secondary)
                }
                ForEach(s.tasks) { t in row(t, blocks: s.blocks, accounts: s.accounts) }
                Button(L("Add task …", "Aufgabe hinzufügen …")) {
                    editTask = ScheduledTask(id: "", name: nil, repo: "", blocks: s.blocks.first.map { [$0.id] } ?? [],
                                             schedule: TaskSchedule(kind: "daily", at: "02:00", date: nil, minute: nil, days: Array(1...7)),
                                             model: "sonnet", on: false, account: nil, last: nil)
                }
                .disabled(busy || s.blocks.isEmpty)
            }
            if let u = undoTask {
                HStack {
                    Text(L("Deleted “\(u.task.name ?? u.task.id)”.", "„\(u.task.name ?? u.task.id)“ gelöscht.")).font(.caption)
                    Button(L("Undo", "Rückgängig")) { Task { await undoDelete() } }.buttonStyle(.link).disabled(busy)
                }
            }
            if status != nil {
                Button(L("Export tasks …", "Aufgaben exportieren …")) { exportTasks() }.disabled(busy)
                Button(L("Import tasks …", "Aufgaben importieren …")) { importTasks() }.disabled(busy)
                Button(L("Paste a shared task …", "Geteilte Aufgabe einfügen …")) { pasteShared() }.disabled(busy)
            }
            if let m = message {
                Text(m).font(.caption).foregroundStyle(failed ? Color.dangerText : Color.secondary).textSelection(.enabled)
            }
        } header: {
            Text(L("Tasks", "Aufgaben"))
        }
        .task { await reload() }
        // The clipboard watch ends with the page, not five minutes later.
        .onDisappear { tokenTask?.cancel() }
        .sheet(isPresented: $showSetup) {
            VStack(alignment: .leading, spacing: 0) {
                Form {
                    Section {
                        Link(L("Open claude.ai/code › Routines", "claude.ai/code › Routinen öffnen"), destination: URL(string: "https://claude.ai/code/routines")!)
                        setupForm
                    } header: { Text(setupAccount.isEmpty ? L("Set up the account signed in now", "Angemeldetes Konto einrichten")
                                                          : L("Set up \(accountName(setupAccount))", "\(accountName(setupAccount)) einrichten")) }
                    if let m = message { Text(m).font(.caption).foregroundStyle(failed ? Color.dangerText : Color.secondary) }
                }
                .formStyle(.grouped)
                HStack { Spacer(); Button(L("Done", "Fertig")) { showSetup = false }.keyboardShortcut(.defaultAction) }.padding()
            }
            .frame(width: 560, height: 520)
            // The clipboard watch ends with the setup sheet too.
            .onDisappear { tokenTask?.cancel() }
        }
        .sheet(item: $editTask, onDismiss: { editorError = nil }) { t in
            TaskEditor(task: t, blocks: status?.blocks ?? [], repos: repos, accounts: status?.accounts ?? [], saving: busy, error: editorError) { saved, afterFail in
                if let saved { Task { await saveTask(saved, afterFail: afterFail) } } else { editTask = nil }
            }
            .task { if repos.isEmpty { repos = (try? await Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60)) ?? [] } }
        }
        .sheet(item: $importing) { i in
            TasksImportPreview(blocks: i.blocks, tasks: i.tasks) { yes in
                importing = nil
                if yes { Task { await save { s in (s.blocks + i.blocks, s.tasks + i.tasks) } } }
            }
        }
        .sheet(item: $editBlock, onDismiss: { editorError = nil }) { b in
            TaskBlockEditor(block: b, saving: busy, error: editorError) { saved in
                if let saved { Task { await saveBlock(saved) } } else { editBlock = nil }
            }
        }
        .confirmationDialog(L("Delete “\(deleting?.name ?? deleting?.id ?? "")”?", "„\(deleting?.name ?? deleting?.id ?? "")“ löschen?"),
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(L("Delete", "Löschen"), role: .destructive) { if let t = deleting { Task { await removeTask(t) } }; deleting = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { deleting = nil }
        } message: {
            Text(L("Nothing more is sent for it. You can undo this right after.", "Dafür wird nichts mehr gesendet. Gleich danach kannst du es rückgängig machen."))
        }
        // A sheet, not an alert: the blocks can be opened and read before they come in.
        .sheet(isPresented: Binding(get: { pasted != nil }, set: { if !$0 { pasted = nil } })) {
            if let p = pasted {
                SharedTaskPreview(pasted: p, repo: $pastedRepo) { yes in
                    pasted = nil
                    if yes { Task { await run(TaskShare.importArgs(p, repo: pastedRepo), stdin: p.text) } }
                }
            }
        }
        .confirmationDialog(L("Delete the block “\(deletingBlock?.name ?? "")”?", "Baustein „\(deletingBlock?.name ?? "")“ löschen?"),
                            isPresented: Binding(get: { deletingBlock != nil }, set: { if !$0 { deletingBlock = nil } }), titleVisibility: .visible) {
            Button(L("Delete", "Löschen"), role: .destructive) { if let b = deletingBlock { Task { await deleteBlock(b) } }; deletingBlock = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { deletingBlock = nil }
        } message: {
            Text(L("Its text is gone with it. Export first if you want a copy.", "Sein Text geht damit verloren. Exportiere vorher, wenn du eine Kopie willst."))
        }
        .confirmationDialog(L("Send “\(sendNow?.name ?? sendNow?.id ?? "")” to Claude now?", "„\(sendNow?.name ?? sendNow?.id ?? "")“ jetzt an Claude senden?"),
                            isPresented: Binding(get: { sendNow != nil }, set: { if !$0 { sendNow = nil } }), titleVisibility: .visible) {
            Button(L("Send now", "Jetzt senden")) { if let t = sendNow { Task { await run(["tasks", "run", t.id, "--yes"], timeout: 90) } }; sendNow = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { sendNow = nil }
        } message: {
            Text(L("A Claude session starts in the cloud and opens pull requests in \(sendNow?.repo ?? "").", "In der Cloud startet eine Claude-Sitzung und öffnet Pull Requests in \(sendNow?.repo ?? "")."))
        }

        Section {
            if status != nil && (status?.blocks ?? []).isEmpty {
                Text(L("No prompt blocks yet. Add one below: a task sends one or more blocks, so this comes first.",
                       "Noch keine Prompt-Bausteine. Unten einen hinzufügen: eine Aufgabe sendet einen oder mehrere Bausteine, darum kommt das zuerst."))
                    .foregroundStyle(.secondary)
            }
            ForEach(status?.blocks ?? []) { b in
                HStack {
                    VStack(alignment: .leading) {
                        Text(b.name)
                        Text(b.text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button(L("Edit", "Bearbeiten")) { editBlock = b }.buttonStyle(.link).disabled(busy)
                    Button(L("Delete", "Löschen")) { deletingBlock = b }.buttonStyle(.link)
                        .disabled(busy || (status?.tasks.contains { $0.blocks.contains(b.id) } ?? false))
                        .help(L("A block that a task uses cannot be deleted.", "Ein Baustein, den eine Aufgabe nutzt, lässt sich nicht löschen."))
                }
            }
            HStack {
                Button(L("Add block …", "Baustein hinzufügen …")) { editBlock = TaskBlock(id: "", name: "", text: "") }.disabled(busy || status == nil)
                // Ready-made blocks (deploys tasks templates): one click copies a template in as a block of your own.
                Menu(L("Add from a template", "Aus Vorlage hinzufügen")) {
                    ForEach(templates) { t in
                        let there = TaskTemplates.has(t, in: status?.blocks ?? [])
                        Button(there ? L("\(t.name) (added)", "\(t.name) (hinzugefügt)") : t.name) { Task { await addTemplate(t) } }
                            .disabled(there)
                            .help(t.text)
                    }
                }
                .fixedSize()
                .disabled(busy || status == nil || templates.isEmpty)
                .help(L("Ready-made prompts: dependency updates, flaky tests, docs, changelog, security and more. Edit them after adding.",
                        "Fertige Prompts: Abhängigkeiten, wackelige Tests, Doku, Changelog, Sicherheit und mehr. Nach dem Hinzufügen frei bearbeitbar."))
                .task { if templates.isEmpty { templates = await TaskTemplates.load() } }
            }
        } header: {
            Text(L("Prompt blocks", "Prompt-Bausteine"))
        } footer: {
            Text(L("Every send also carries the fixed rules: only this repo, check gh pr list and origin/main first, a few PRs, never deploy, never force-push, no secrets.",
                   "Jeder Versand enthält zusätzlich die festen Regeln: nur dieses Repo, vorher gh pr list und origin/main prüfen, wenige PRs, nie deployen, nie force-pushen, keine Secrets."))
        }

        accountsSection.id("accounts")
    }

    // Split into small pieces: as one expression the type checker of the CI compiler gives up.
    @ViewBuilder private func row(_ t: ScheduledTask, blocks: [TaskBlock], accounts: [TaskAccount]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            rowHeader(t)
            Text(Self.summaryText(t, blocks: blocks, accounts: accounts))
                .font(.caption).foregroundStyle(.secondary)
            if let r = t.runsOn { runsOnRow(r) }
            if let l = t.last { lastSendRow(l) }
            if let list = t.recent ?? runs[t.id], list.count > 1 {
                DisclosureGroup(L("Last \(list.count) runs", "Letzte \(list.count) Läufe")) {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, f in lastSendRow(f) }
                }.font(.caption)
            }
        }
    }

    private func runsOnRow(_ r: TaskRunsOn) -> some View {
        var text: String = L("Runs on \(r.label)", "Läuft auf \(r.label)")
        if !r.signedIn { text += " · " + L("not the signed-in account", "nicht das angemeldete Konto") }
        if let w = r.week { text += " · " + L("\(Int(w * 100)) % of the week used", "\(Int(w * 100)) % der Woche verbraucht") }
        let bad: Bool = !r.signedIn || (r.week ?? 0) >= 0.98
        let color: Color = bad ? Color.warningText : Color.secondary
        return Text(text).font(.caption).foregroundStyle(color)
    }

    private func rowHeader(_ t: ScheduledTask) -> some View {
        let enabled = Binding<Bool>(get: { t.on ?? false }, set: { on in setEnabled(t, on) })
        let title: String = Demo.on ? Demo.mask(t.repo) : t.repo
        return HStack {
            Toggle(isOn: enabled) { Text(title).bold() }
                .disabled(busy)
            Spacer()
            Button(L("Send now", "Jetzt senden")) { sendNow = t }.disabled(busy)
            Button(L("Edit", "Bearbeiten")) { editTask = t }.buttonStyle(.link).disabled(busy)
            Button(L("Duplicate", "Duplizieren")) { editTask = TaskRules.duplicate(t) }.buttonStyle(.link).disabled(busy)
            Button(L("Share", "Teilen")) { Task { await share(t) } }.buttonStyle(.link).disabled(busy)
                .help(L("Copies the task and its blocks to send to someone: no account, routine, token or repo.",
                        "Kopiert die Aufgabe und ihre Bausteine zum Weitergeben: ohne Konto, Routine, Schlüssel und Repo."))
            Button(L("Delete", "Löschen")) { deleting = t }.buttonStyle(.link).disabled(busy)
        }
    }

    private func setEnabled(_ t: ScheduledTask, _ on: Bool) {
        let verb: String = on ? "enable" : "disable"
        Task { await run(["tasks", verb, t.id]) }
    }

    private func removeTask(_ t: ScheduledTask) async {
        let idx = status?.tasks.firstIndex { $0.id == t.id } ?? 0
        await run(["tasks", "remove", t.id])
        if !failed { undoTask = (t, idx) }
    }

    private func undoDelete() async {
        guard let u = undoTask else { return }
        undoTask = nil
        await save { s in (s.blocks, TaskRules.restore(u.task.saved, at: u.index, in: s.tasks)) }
    }

    /// The tasks and blocks as a JSON file (the same shape `deploys tasks save` takes).
    private func exportTasks() {
        guard let s = status else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(TasksFile(perDay: s.perDay, perTask: s.perTask, blocks: s.blocks, tasks: s.tasks.map(\.saved))) else { return }
        let p = NSSavePanel(); p.nameFieldStringValue = "tasks.json"
        if p.runModal() == .OK, let u = p.url {
            do { try PrivateFile.write(data, to: u); message = L("Exported.", "Exportiert."); failed = false }
            catch { message = error.localizedDescription; failed = true }
        }
    }

    /// Copies `deploys tasks export <task>` for someone else; a block that looks like a secret is left out by the CLI.
    private func share(_ t: ScheduledTask) async {
        do {
            let out = String(data: try await Tool.run(["tasks", "export", t.id], timeout: 20), encoding: .utf8) ?? ""
            Pasteboard.copy(out)
            message = L("Copied “\(t.name ?? t.id)” to share: no account, routine, token or repo. They add it with “Paste a shared task …”.",
                        "„\(t.name ?? t.id)“ zum Teilen kopiert: ohne Konto, Routine, Schlüssel und Repo. Eingefügt wird es mit „Geteilte Aufgabe einfügen …“.")
            failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
    }

    private func pasteShared() {
        guard let p = TaskShare.clipboard() else {
            message = L("The clipboard holds no shared task. Copy one with “Share” first.",
                        "In der Zwischenablage ist keine geteilte Aufgabe. Kopiere zuerst eine mit „Teilen“.")
            failed = true; return
        }
        pastedRepo = ""; pasted = p
    }

    private func importTasks() {
        guard let s = status else { return }
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]; p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            let f = try JSONDecoder().decode(TasksImportFile.self, from: Data(contentsOf: u))
            let add = TaskRules.merge(blocks: s.blocks, tasks: s.tasks, imported: (f.blocks, f.tasks), accounts: Set(s.accounts.map(\.id)))
            if add.blocks.isEmpty && add.tasks.isEmpty {
                message = L("Nothing new in that file.", "In der Datei steht nichts Neues."); failed = false
            } else { importing = TasksImport(blocks: add.blocks, tasks: add.tasks) }
        } catch {
            message = L("Not a tasks file: ", "Keine Aufgaben-Datei: ") + error.localizedDescription; failed = true
        }
    }

    /// Schedule, model, account and block names of one task, in one line.
    private static func summaryText(_ t: ScheduledTask, blocks: [TaskBlock], accounts: [TaskAccount]) -> String {
        let schedule: String = scheduleText(t.schedule)
        let model: String = (t.model ?? "sonnet").capitalized
        let account: String
        if let a = t.account {
            account = accounts.first { $0.id == a }?.title ?? String(a.prefix(8))
        } else {
            account = L("account signed in", "angemeldetes Konto")
        }
        let names: [String] = t.blocks.map { id -> String in blocks.first { $0.id == id }?.name ?? id }
        let parts: [String] = [schedule, model, account, names.joined(separator: ", ")]
        return parts.joined(separator: " · ")
    }

    private func lastSendRow(_ l: TaskFire) -> some View {
        let bad: Bool = l.status == "failed" || l.status == "needs-setup" || l.status == "missed"
        let color: Color = bad ? Color.warningText : Color.secondary
        return HStack(spacing: 6) {
            Text(Self.statusText(l)).font(.caption).foregroundStyle(color)
            if let s = l.session, let u = URL(string: s), s.hasPrefix("https://") {
                Link(L("Open session", "Sitzung öffnen"), destination: u).font(.caption)
            }
        }
    }

    /// The routine form: in the accounts section and in the sheet "Set up this account …" opens.
    @ViewBuilder private var setupForm: some View {
            Text(L("Once per Claude account: at claude.ai/code, Routines › New, attach every repo a task should work in, pick Sonnet (recommended), paste the prompt. Then Trigger › + › API › Generate token, and enter the routine id and the token here. Haiku or Opus tasks go to that account's Sonnet routine unless it has one of their own.",
                   "Einmal je Claude-Konto: auf claude.ai/code Routines › New, alle Repos anhängen, in denen Aufgaben arbeiten sollen, Sonnet wählen (empfohlen), Prompt einfügen. Dann Trigger › + › API › Generate token und Routinen-ID und Token hier eintragen. Haiku- oder Opus-Aufgaben gehen an die Sonnet-Routine des Kontos, außer es hat eine eigene."))
                .font(.caption).foregroundStyle(.secondary)
            Button(L("Copy the routine prompt", "Routine-Prompt kopieren")) {
                Task { if let d = try? await Tool.run(["tasks", "prompt"], timeout: 10) { Pasteboard.copy(String(decoding: d, as: UTF8.self)); message = L("Prompt copied.", "Prompt kopiert."); failed = false } }
            }
            Picker(L("Account", "Konto"), selection: $setupAccount) {
                Text(L("Signed in now", "Gerade angemeldet")).tag("")
                ForEach(Array(Set((status?.accounts.map(\.id) ?? []) + Array((status?.logins ?? [:]).keys) + missing.filter { $0 != "none" })).sorted(), id: \.self) { a in
                    Text(accountName(a)).tag(a)
                }
            }
            TextField(L("Name for this account (optional, e.g. Work)", "Name für das Konto (optional, z. B. Arbeit)"), text: $setupLabel).textFieldStyle(.roundedBorder)
            Picker(L("Model of the routine", "Modell der Routine"), selection: $setupModel) {
                Text(L("Sonnet (recommended)", "Sonnet (empfohlen)")).tag("sonnet"); Text("Haiku").tag("haiku"); Text("Opus").tag("opus")
            }
            TextField(L("Routine id (trig_…)", "Routinen-ID (trig_…)"), text: $routineId).textFieldStyle(.roundedBorder)
            SecureField(L("Token of this routine", "Token dieser Routine"), text: $token).textFieldStyle(.roundedBorder)
            Button(L("Save routine", "Routine speichern")) { Task { await saveRoutine() } }
                .disabled(busy || routineId.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    @ViewBuilder private var accountsSection: some View {
        Section {
            ForEach(status?.accounts ?? []) { a in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(a.title).bold()
                        if a.id == status?.active { Text(L("signed in", "angemeldet")).font(.caption).foregroundStyle(Color.successText) }
                        Spacer()
                        Button(L("Change …", "Ändern …")) { setupAccount = a.id; setupLabel = a.label ?? ""; showSetup = true }.buttonStyle(.link).disabled(busy)
                    }
                    ForEach(Self.models, id: \.self) { m in
                        if let r = a.routines[m] {
                            Label("\(m.capitalized): \(r)", systemImage: a.tokens.contains(m) ? "checkmark.circle.fill" : "exclamationmark.triangle")
                                .font(.caption.monospaced()).foregroundStyle(a.tokens.contains(m) ? Color.secondary : Color.warningText)
                                .help(a.tokens.contains(m) ? L("Token saved", "Token gespeichert") : L("No token for this routine", "Kein Token für diese Routine"))
                            if !a.tokens.contains(m) {
                                if watching == r {
                                    Text(L("Waiting for the token: on the page, Trigger › + › API › Generate token, then copy it.",
                                           "Warte auf den Token: auf der Seite Trigger › + › API › Generate token, dann kopieren."))
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(Self.watchHint).font(.caption).foregroundStyle(.secondary)
                                    Button(L("Cancel", "Abbrechen")) { tokenTask?.cancel() }.buttonStyle(.link)
                                } else {
                                    Button(L("Get the token …", "Token holen …")) { tokenTask = Task { await fetchToken(routine: r) } }
                                        .buttonStyle(.link).disabled(busy || !watching.isEmpty)
                                        .help(L("Opens the routine in the browser. Copy the new token there: Deploy Center takes it from the clipboard into the keychain and clears the clipboard.",
                                                "Öffnet die Routine im Browser. Kopiere dort den neuen Token: Deploy Center übernimmt ihn aus der Zwischenablage in den Schlüsselbund und leert die Zwischenablage."))
                                }
                            }
                        }
                    }
                }
            }
            setupForm
        } header: {
            Text(L("Claude accounts and routines", "Claude-Konten und Routinen"))
        } footer: {
            Text(L("Each routine's token is kept in the keychain (deploy-center-tasks) and goes to curl on stdin only. Of each Claude login only its id is read; accounts are named as you named them in Deploy Center.",
                   "Der Token jeder Routine liegt im Schlüsselbund (deploy-center-tasks) und geht nur über stdin an curl. Von jeder Claude-Anmeldung wird nur die ID gelesen; Konten heißen so, wie du sie in Deploy Center benannt hast."))
        }
    }

    /// What the clipboard watch of `fetchToken` takes, shown while it runs ("Cancel" stops it).
    static var watchHint: String {
        L("Only a copied text that starts with “sk-ant-” is used; anything else is dropped at once.",
          "Genutzt wird nur ein kopierter Text, der mit „sk-ant-“ beginnt; alles andere wird sofort verworfen.")
    }

    static func daysText(_ d: [Int]) -> String {
        if Set(d) == Set(1...7) { return L("every day", "täglich") }
        if Set(d) == Set(1...5) { return L("Monday to Friday", "Montag bis Freitag") }
        return d.sorted().map { String(NightlySettings.weekday($0).prefix(2)) }.joined(separator: ", ")
    }

    static func scheduleText(_ s: TaskSchedule) -> String {
        let at = s.at ?? "?", mm = String(format: "%02d", s.minute ?? 0), days = daysText(s.days ?? [])
        switch s.kind {
        case "once": return L("once on \(s.date ?? "?") at \(at)", "einmal am \(s.date ?? "?") um \(at)")
        case "hourly": return L("hourly at :\(mm), \(days)", "stündlich um :\(mm), \(days)")
        case "weekly":
            let day = NightlySettings.weekday(s.days?.first ?? 1)
            return L("weekly on \(day) at \(at)", "wöchentlich am \(day) um \(at)")
        default: return L("daily at \(at), \(days)", "täglich um \(at), \(days)")
        }
    }

    static func statusText(_ f: TaskFire) -> String {
        let when = f.slot.map { " (\($0.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "-now", with: "")))" } ?? ""
        switch f.status {
        case "fired": return L("sent, a session works on it", "gesendet, eine Sitzung arbeitet daran") + when
        case "pending": return L("sending", "wird gesendet") + when
        case "ratelimited": return L("waiting (rate limit), tried again", "wartet (Rate-Limit), neuer Versuch") + when
        case "needs-setup" where f.reason == "no-token":
            return L("not sent: the routine has no token yet (Get the token … above)", "nicht gesendet: die Routine hat noch keinen Schlüssel (oben „Schlüssel holen …“)") + when
        case "needs-setup": return L("not sent: the Claude account has no routine yet", "nicht gesendet: das Claude-Konto hat noch keine Routine") + when
        case "failed": return L("could not send: ", "Senden fehlgeschlagen: ") + LogTools.maskSecrets(f.error ?? "") + when
        case "missed": return L("not sent: missed, the Mac was asleep or off (Send now sends it)", "nicht gesendet: verpasst, der Mac schlief oder war aus („Jetzt senden“ holt es nach)") + when
        default: return f.status + when
        }
    }

    /// An id the script takes: a-z, 0-9 and -, starting with a letter or digit, 32 at most.
    static func slug(_ s: String, or fallback: String) -> String {
        let raw = s.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        let parts = raw.split(separator: "-").joined(separator: "-")
        let cut = String(parts.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cut.isEmpty ? fallback : cut
    }

    // MARK: - writing

    /// What a write of the tasks file came to: `error` says why nothing was saved, else `said` is the CLI's answer.
    typealias Written = (said: String, error: String?)

    /// The change is made to a fresh read, so what the daily tasks window or the CLI added since this page read stays.
    static func write(_ change: (TasksStatus) -> (blocks: [TaskBlock], tasks: [ScheduledTask])) async -> Written {
        do {
            let s = try await Tool.json(["tasks", "status", "--json"], as: TasksStatus.self, timeout: 20)
            let new = change(s)
            let data = try JSONEncoder().encode(TasksFile(perDay: s.perDay, perTask: s.perTask, blocks: new.blocks, tasks: new.tasks.map(\.saved)))
            let out = try await Tool.run(["tasks", "save"], stdin: String(decoding: data, as: UTF8.self), timeout: 60)
            let said = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (LogTools.maskSecrets(said), nil)
        } catch { return ("", LogTools.maskSecrets(error.localizedDescription)) }
    }

    /// "Save" in the task editor.
    static func writeTask(_ t: ScheduledTask, afterFail: Bool) async -> Written {
        var t = t
        let w = await write { s in
            var tasks = s.tasks
            if t.id.isEmpty {
                let base = slug(String(t.repo.split(separator: "/").last ?? ""), or: "task")
                var id = base, k = 2
                while tasks.contains(where: { $0.id == id }) { id = "\(base)-\(k)"; k += 1 }
                t.id = id
                tasks.append(t)
            } else if let i = tasks.firstIndex(where: { $0.id == t.id }) { tasks[i] = t }
            else { tasks.append(t) }
            return (s.blocks, tasks)
        }
        // Only now: the id is final, and "Cancel" or a refused save changes nothing.
        if w.error == nil { TaskTriggers.set(t.id, on: afterFail) }
        return w
    }

    /// "Save" in the block editor. The draft it keeps goes only once the block is saved.
    static func writeBlock(_ b: TaskBlock) async -> Written {
        let w = await write { s in
            var b = b, blocks = s.blocks
            if b.id.isEmpty {
                let base = slug(b.name, or: "block")
                var id = base, k = 2
                while blocks.contains(where: { $0.id == id }) { id = "\(base)-\(k)"; k += 1 }
                b.id = id
                blocks.append(b)
            } else if let i = blocks.firstIndex(where: { $0.id == b.id }) { blocks[i] = b }
            else { blocks.append(b) }
            return (blocks, s.tasks)
        }
        if w.error == nil { TaskBlockEditor.drafts[b.id] = nil }
        return w
    }

    private func show(_ w: Written) async {
        message = w.error ?? (w.said.isEmpty ? nil : w.said); failed = w.error != nil
        await reload()
    }

    /// False when the tasks could not be read or saved.
    @discardableResult
    private func save(_ change: (TasksStatus) -> (blocks: [TaskBlock], tasks: [ScheduledTask])) async -> Bool {
        busy = true; defer { busy = false }
        let w = await Self.write(change)
        await show(w)
        return w.error == nil
    }

    /// An editor closes only when its "Save" went through; else it stays open with the text and says why.
    private func saveTask(_ t: ScheduledTask, afterFail: Bool) async {
        busy = true; defer { busy = false }
        editorError = nil
        let w = await Self.writeTask(t, afterFail: afterFail)
        await show(w)
        if let e = w.error { editorError = e } else { editTask = nil }
    }

    private func saveBlock(_ b: TaskBlock) async {
        busy = true; defer { busy = false }
        editorError = nil
        let w = await Self.writeBlock(b)
        await show(w)
        if let e = w.error { editorError = e } else { editBlock = nil }
    }

    private func addTemplate(_ t: TaskBlock) async {
        await save { s in (TaskTemplates.adding(t, to: s.blocks) ?? s.blocks, s.tasks) }
    }

    private func deleteBlock(_ b: TaskBlock) async {
        await save { s in (s.blocks.filter { $0.id != b.id }, s.tasks) }
    }

    /// Opens the routine on claude.ai and watches the clipboard for up to 5 minutes. A newly copied text that looks
    /// like a token (starts with "sk-ant-", one word) is stored for that routine and removed from the clipboard.
    /// Nothing else on the clipboard is read further or kept.
    private func fetchToken(routine: String) async {
        // The id goes into an address: letters, digits, "_" and "-" only.
        guard !routine.isEmpty, routine.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }),
              let url = URL(string: "https://claude.ai/code/routines/\(routine)") else {
            message = L("This routine's id has characters that cannot go into an address. Open the routine on claude.ai by hand.",
                        "Die ID dieser Routine hat Zeichen, die nicht in eine Adresse passen. Öffne die Routine selbst auf claude.ai.")
            failed = true; return
        }
        NSWorkspace.shared.open(url)
        watching = routine; defer { watching = "" }
        let pb = NSPasteboard.general
        var seen = pb.changeCount
        let deadline = Date().addingTimeInterval(300)   // wall clock: time asleep counts too
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            guard Date() < deadline else { break }
            guard pb.changeCount != seen else { continue }
            seen = pb.changeCount
            guard let t = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  t.hasPrefix("sk-ant-"), t.count >= 20, !t.contains(where: \.isWhitespace) else { continue }
            // Any Anthropic key matches: the person says whether this one is the routine's token.
            let ask = NSAlert()
            ask.messageText = L("Save the copied token …\(t.suffix(4))?", "Kopiertes Token …\(t.suffix(4)) speichern?")
            ask.informativeText = L("Deploy Center saw a key on the clipboard. Save it as this routine's token?",
                                    "Deploy Center hat einen Schlüssel in der Zwischenablage gesehen. Als Token dieser Routine speichern?")
            ask.addButton(withTitle: L("Save", "Speichern"))
            ask.addButton(withTitle: L("Not this one", "Diesen nicht"))
            NSApp.activate(ignoringOtherApps: true)
            guard ask.runModal() == .alertFirstButtonReturn else { continue }
            busy = true; defer { busy = false }
            do {
                _ = try await Tool.run(["tasks", "set-token", "--routine", routine], stdin: t, timeout: 20)
                // Clear only while the clipboard still holds this token; something copied since then stays.
                let stillToken = pb.changeCount == seen
                    || pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == t
                if stillToken { pb.clearContents() }
                message = stillToken
                    ? L("Token saved in the keychain; the clipboard is cleared.", "Token im Schlüsselbund gespeichert, Zwischenablage geleert.")
                    : L("Token saved in the keychain. The clipboard changed meanwhile and was left as it is.", "Token im Schlüsselbund gespeichert. Die Zwischenablage hat sich inzwischen geändert und bleibt, wie sie ist.")
                failed = false
            } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
            await reload()
            return
        }
        message = L("No token was copied within 5 minutes. Try again, or paste it in the field below.",
                    "Innerhalb von 5 Minuten wurde kein Token kopiert. Nochmal versuchen oder unten ins Feld einfügen."); failed = true
    }

    private func saveRoutine() async {
        let id = routineId.trimmingCharacters(in: .whitespaces)
        var args = ["tasks", "routine", id, "--model", setupModel, "--account", setupAccount.isEmpty ? "current" : setupAccount]
        let label = setupLabel.trimmingCharacters(in: .whitespaces)
        if !label.isEmpty { args += ["--label", label] }
        await run(args)
        if !failed, !token.isEmpty {
            busy = true; defer { busy = false }
            do {
                _ = try await Tool.run(["tasks", "set-token", "--routine", id], stdin: token.trimmingCharacters(in: .whitespacesAndNewlines), timeout: 20)
                token = ""; message = L("Routine and token saved.", "Routine und Token gespeichert."); failed = false
            } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
            await reload()
        }
        if !failed { routineId = "" }
    }

    private func run(_ args: [String], stdin: String? = nil, timeout: Double = 60) async {
        busy = true; defer { busy = false }
        do {
            let out = String(data: try await Tool.run(args, stdin: stdin, timeout: timeout), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let safe = LogTools.maskSecrets(out)
            message = safe.isEmpty ? nil : safe; failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await reload()
    }

    @discardableResult private func reload() async -> Bool {
        do {
            status = try await Tool.json(["tasks", "status", "--json"], as: TasksStatus.self, timeout: 20)
            readError = nil
            if let t = status?.tasks {
                runs = TaskRules.record(runs, tasks: t)
                if let d = try? JSONEncoder().encode(runs) { UserDefaults.standard.set(d, forKey: "taskRunHistory") }
            }
            return true
        } catch { readError = error.localizedDescription; return false }
    }
}

/// One task: the repo, its blocks, the schedule, the model, the account.
struct TaskEditor: View {
    @State var task: ScheduledTask
    let blocks: [TaskBlock]
    let repos: [String]
    let accounts: [TaskAccount]
    var saving = false
    var error: String? = nil
    let done: (ScheduledTask?, Bool) -> Void
    @State private var afterFail: Bool

    init(task: ScheduledTask, blocks: [TaskBlock], repos: [String], accounts: [TaskAccount], saving: Bool = false, error: String? = nil,
         done: @escaping (ScheduledTask?, Bool) -> Void) {
        _task = State(initialValue: task)
        _afterFail = State(initialValue: !task.id.isEmpty && TaskTriggers.enabled().contains(task.id))
        self.blocks = blocks; self.repos = repos; self.accounts = accounts; self.saving = saving; self.error = error; self.done = done
    }

    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    private var hour: Binding<Int> { Binding(get: { Int((task.schedule.at ?? "02:00").prefix(2)) ?? 2 },
                                             set: { task.schedule.at = String(format: "%02d:%02d", $0, minute.wrappedValue) }) }
    private var minute: Binding<Int> { Binding(get: { Int((task.schedule.at ?? "02:00").suffix(2)) ?? 0 },
                                               set: { task.schedule.at = String(format: "%02d:%02d", hour.wrappedValue, $0) }) }
    private var date: Binding<Date> {
        Binding(get: { task.schedule.date.flatMap { Self.day.date(from: $0) } ?? Date() }, set: { task.schedule.date = Self.day.string(from: $0) })
    }
    private var kind: Binding<String> {
        Binding(get: { task.schedule.kind }, set: { k in
            var s = task.schedule; s.kind = k
            let all = (s.days?.isEmpty ?? true) ? Array(1...7) : (s.days ?? [])
            switch k {
            case "once": s.at = s.at ?? "09:00"; s.minute = nil; s.days = nil; s.date = s.date ?? Self.day.string(from: Date())
            case "hourly": s.minute = s.minute ?? 0; s.at = nil; s.date = nil; s.days = all
            case "weekly": s.at = s.at ?? "02:00"; s.date = nil; s.minute = nil; s.days = [s.days?.first ?? 1]
            default: s.at = s.at ?? "02:00"; s.date = nil; s.minute = nil; s.days = all
            }
            task.schedule = s
        })
    }
    /// What "Save" still waits for, nil when the task can be saved.
    private var missingText: String? {
        let s = task.schedule
        var out: [String] = []
        if task.repo.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) == nil {
            out.append(L("a repo as owner/name", "ein Repo als owner/name"))
        }
        if task.blocks.isEmpty { out.append(L("a block", "ein Baustein")) }
        switch s.kind {
        case "once": if s.date == nil || s.at == nil { out.append(L("a date", "ein Datum")) }
        case "weekly": if (s.days ?? []).count != 1 { out.append(L("one day", "ein Tag")) }
        default: if (s.days ?? []).isEmpty { out.append(L("a day", "ein Tag")) }
        }
        return out.isEmpty ? nil : L("Still needed: ", "Es fehlt: ") + out.joined(separator: ", ")
    }

    /// Hour and minute side by side, labelled once; both pickers keep their natural width.
    private var timePickers: some View {
        LabeledContent(L("At", "Um")) {
            HStack(spacing: 4) {
                Picker(L("Hour", "Stunde"), selection: hour) { ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) } }
                    .labelsHidden().fixedSize()
                Text(":")
                Picker(L("Minute", "Minute"), selection: minute) { ForEach(TaskRules.minutes(with: minute.wrappedValue), id: \.self) { Text(String(format: "%02d", $0)).tag($0) } }
                    .labelsHidden().fixedSize()
                Text(L("local time", "Ortszeit")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var dayToggles: some View {
        LabeledContent(L("Days", "Tage")) {
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { d in
                    Toggle(String(NightlySettings.weekday(d).prefix(2)), isOn: Binding(
                        get: { (task.schedule.days ?? []).contains(d) },
                        set: { on in var ds = task.schedule.days ?? []; ds.removeAll { $0 == d }; if on { ds.append(d); ds.sort() }; task.schedule.days = ds }))
                        .toggleStyle(.button).controlSize(.small)
                }
            }
            .fixedSize()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(task.id.isEmpty ? L("New task", "Neue Aufgabe") : L("Task", "Aufgabe")).font(.headline)
                .padding([.horizontal, .top]).padding(.bottom, 4)
            Form {
                Section {
                    LabeledContent(L("Repo", "Repo")) {
                        HStack {
                            TextField(L("Repo", "Repo"), text: $task.repo, prompt: Text(L("owner/name", "Besitzer/Name"))).labelsHidden()
                            if !repos.isEmpty {
                                Menu(L("Pick", "Wählen")) { ForEach(repos, id: \.self) { r in Button(r) { task.repo = r } } }.fixedSize()
                            }
                        }
                    }
                    TextField(L("Name", "Name"), text: Binding(get: { task.name ?? "" }, set: { task.name = $0.isEmpty ? nil : $0 }),
                              prompt: Text(L("optional", "optional")))
                }
                Section(L("Blocks", "Bausteine")) {
                    if blocks.isEmpty {
                        Text(L("No prompt blocks yet.", "Noch keine Prompt-Bausteine.")).foregroundStyle(.secondary)
                    }
                    ForEach(blocks) { b in
                        Toggle(isOn: Binding(get: { task.blocks.contains(b.id) },
                                             set: { on in task.blocks.removeAll { $0 == b.id }; if on { task.blocks.append(b.id) } })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(b.name)
                                Text(b.text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .help(b.text)
                    }
                }
                Section(L("Schedule", "Zeitplan")) {
                    Picker(L("Repeat", "Wiederholen"), selection: kind) {
                        Text(L("Once", "Einmalig")).tag("once"); Text(L("Hourly", "Stündlich")).tag("hourly")
                        Text(L("Daily", "Täglich")).tag("daily"); Text(L("Weekly", "Wöchentlich")).tag("weekly")
                    }
                    switch task.schedule.kind {
                    case "once":
                        DatePicker(L("On", "Am"), selection: date, displayedComponents: .date)
                        timePickers
                        if TaskRules.isPast(date: task.schedule.date, at: task.schedule.at) {
                            Label(L("This time has passed: a one-time task sent nothing before now will not be sent later.",
                                    "Dieser Zeitpunkt ist vorbei: eine einmalige Aufgabe geht dann womöglich nie raus."), systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(Color.warningText)
                        }
                    case "hourly":
                        Picker(L("Minutes past the hour", "Minuten nach der vollen Stunde"), selection: Binding(get: { task.schedule.minute ?? 0 }, set: { task.schedule.minute = $0 })) {
                            ForEach(TaskRules.minutes(with: task.schedule.minute ?? 0), id: \.self) { Text(String(format: ":%02d", $0)).tag($0) }
                        }
                        dayToggles
                    case "weekly":
                        Picker(L("Day", "Tag"), selection: Binding(get: { task.schedule.days?.first ?? 1 }, set: { task.schedule.days = [$0] })) {
                            ForEach(1...7, id: \.self) { Text(NightlySettings.weekday($0)).tag($0) }
                        }
                        timePickers
                    default:
                        timePickers
                        dayToggles
                    }
                    LabeledContent(L("Shortcut", "Schnellwahl")) {
                        Button(L("Friday 16:00", "Freitag 16 Uhr")) { task.schedule = TaskPresets.fridayAfternoon(task.schedule) }
                    }
                    Toggle(isOn: $afterFail) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L("Also after a failed deploy", "Auch nach fehlgeschlagenem Deploy"))
                            Text(L("Sends the task when a deploy of this repo fails, at most once every 6 hours.",
                                   "Schickt die Aufgabe, wenn ein Deploy dieses Repos fehlschlägt, höchstens alle 6 Stunden."))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Section(L("Claude", "Claude")) {
                    Picker(selection: Binding(get: { task.model ?? "sonnet" }, set: { task.model = $0 })) {
                        Text(L("Sonnet (recommended)", "Sonnet (empfohlen)")).tag("sonnet"); Text("Haiku").tag("haiku"); Text("Opus").tag("opus")
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L("Model", "Modell"))
                            Text(L("Haiku uses less and is enough for check and status tasks.", "Haiku verbraucht weniger und reicht für Prüf- und Statusaufgaben."))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Picker(L("Claude account", "Claude-Konto"), selection: Binding(get: { task.account ?? "" }, set: { task.account = $0.isEmpty ? nil : $0 })) {
                        Text(L("The one signed in at the time", "Das zur Zeit angemeldete")).tag("")
                        ForEach(accounts) { a in Text(a.title).tag(a.id) }
                    }
                    Toggle(L("Task switched on", "Aufgabe eingeschaltet"), isOn: Binding(get: { task.on ?? false }, set: { task.on = $0 }))
                }
            }
            .formStyle(.grouped)
            Divider()
            if let error { TaskSaveError(text: error).padding([.horizontal, .top]) }
            HStack {
                if let m = missingText { Text(m).font(.caption).foregroundStyle(Color.warningText) }
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { done(nil, afterFail) }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(L("Save", "Sichern")) { done(task, afterFail) }.keyboardShortcut(.defaultAction).disabled(saving || missingText != nil)
            }
            .padding()
        }
        .frame(width: 600).frame(minHeight: 420, idealHeight: 680, maxHeight: 680)
    }
}

/// One prompt block: a name and its text. "Cancel" keeps changed text as a draft, so Esc loses nothing.
struct TaskBlockEditor: View {
    /// Unsaved edits by block id ("" = a new block), for as long as the app runs.
    @MainActor static var drafts: [String: TaskBlock] = [:]

    @State private var block: TaskBlock
    @State private var restored: Bool
    let original: TaskBlock
    var saving = false
    var error: String? = nil
    let done: (TaskBlock?) -> Void

    @MainActor init(block: TaskBlock, saving: Bool = false, error: String? = nil, done: @escaping (TaskBlock?) -> Void) {
        let draft = Self.drafts[block.id]
        _block = State(initialValue: draft ?? block)
        _restored = State(initialValue: draft != nil)
        original = block
        self.saving = saving
        self.error = error
        self.done = done
    }

    private var missingText: String? {
        var out: [String] = []
        if block.name.trimmingCharacters(in: .whitespaces).isEmpty { out.append(L("a name", "ein Name")) }
        if block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(L("a text", "ein Text")) }
        return out.isEmpty ? nil : L("Still needed: ", "Es fehlt: ") + out.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(block.id.isEmpty ? L("New prompt block", "Neuer Prompt-Baustein") : L("Prompt block", "Prompt-Baustein")).font(.headline)
            if restored {
                HStack {
                    Text(L("Your unsaved text is back.", "Dein ungesicherter Text ist wieder da.")).font(.caption).foregroundStyle(.secondary)
                    Button(L("Discard it", "Verwerfen")) { block = original; restored = false; Self.drafts[original.id] = nil }
                        .buttonStyle(.link).font(.caption)
                }
            }
            TextField(L("Name", "Name"), text: $block.name).textFieldStyle(.roundedBorder)
            TextEditor(text: $block.text).font(.body).frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            if let error { TaskSaveError(text: error) }
            HStack {
                if let m = missingText { Text(m).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) {
                    Self.drafts[original.id] = block == original ? nil : block
                    done(nil)
                }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(L("Save", "Sichern")) {
                    Self.drafts[original.id] = block == original ? nil : block   // `writeBlock` drops it once saved
                    done(block)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || missingText != nil)
            }
        }
        .padding()
        .frame(width: 560)
    }
}

/// One block of an import, closed to its name; opened, the whole text as it will be sent.
private struct ImportedBlock: View {
    let block: TaskBlock
    var body: some View {
        DisclosureGroup {
            Text(verbatim: block.text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        } label: {
            Label(block.name, systemImage: "text.alignleft")
        }
    }
}

private var readBeforeImport: String {
    L("Claude later runs this text on your repos. Open each block and read it before you import.",
      "Diesen Text führt Claude später auf deinen Repos aus. Klapp jeden Baustein auf und lies ihn vor dem Import.")
}

/// A shared task from the clipboard; nothing is changed until "Import".
private struct SharedTaskPreview: View {
    let pasted: TaskShare.Pasted
    @Binding var repo: String
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Import the shared task?", "Geteilte Aufgabe importieren?")).font(.headline)
            Text(TaskShare.summary(pasted)).font(.caption).foregroundStyle(.secondary)
            Text(readBeforeImport).font(.callout)
            List {
                ForEach(Array(pasted.contents.enumerated()), id: \.offset) { ImportedBlock(block: $0.element) }
            }
            .frame(minHeight: 220)
            if pasted.needsRepo {
                TextField(L("Which repo is it for? owner/repo", "Für welches Repo ist sie? Besitzer/Repo"), text: $repo)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { done(false) }.keyboardShortcut(.cancelAction)
                Button(L("Import", "Importieren")) { done(true) }.keyboardShortcut(.defaultAction)
                    .disabled(pasted.needsRepo && !TaskShare.validRepo(repo))
            }
        }
        .padding()
        .frame(width: 520)
    }
}

/// Why "Save" did not go through, in the editor that stays open.
private struct TaskSaveError: View {
    let text: String
    var body: some View {
        Text(L("Not saved: ", "Nicht gesichert: ") + text).font(.caption).foregroundStyle(Color.dangerText)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

/// What an import would add; nothing is changed until "Import".
private struct TasksImportPreview: View {
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Import tasks", "Aufgaben importieren")).font(.headline)
            Text(L("New here (added next to what you have; tasks come switched off):",
                   "Neu (kommt zu deinen dazu; Aufgaben kommen ausgeschaltet):")).font(.caption).foregroundStyle(.secondary)
            if !blocks.isEmpty { Text(readBeforeImport).font(.callout) }
            List {
                ForEach(blocks) { b in ImportedBlock(block: b) }
                ForEach(tasks) { t in Label(Demo.mask(t.repo) + " · " + TasksSettings.scheduleText(t.schedule), systemImage: "clock") }
            }
            .frame(minHeight: 180)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { done(false) }.keyboardShortcut(.cancelAction)
                Button(L("Import", "Importieren")) { done(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 460)
    }
}
