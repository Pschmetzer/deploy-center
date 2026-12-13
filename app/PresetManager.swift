// Deploy Center — Deploy menu > "Daily Tasks …": the tasks of Settings > Tasks as one grid, repo by prompt block.
// One click on a cell switches a block on or off for a repo; a preset (a named set of blocks with a model and a time)
// goes to several repos in one click, at staggered times. Presets live in the app (UserDefaults); applying one writes
// plain tasks through `deploys tasks save`, so the CLI stays the one source of truth and Settings > Tasks shows the
// same list. Nothing here deploys; a send only starts the user's own Claude routine, which opens pull requests.

import AppKit
import SwiftUI

/// A named set of prompt blocks with a model and a daily start time.
struct TaskPreset: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var blocks: [String]
    var model: String
    var at: String              // HH:MM, the first repo; the next ones follow every `step` minutes
}

/// Pure rules of the grid and the presets, tested in tests/app/preset-manager.swift.
enum PresetRules {
    static let step = 30

    /// The task that the grid shows for a repo: the first one in the list for it.
    static func task(for repo: String, in tasks: [ScheduledTask]) -> ScheduledTask? {
        tasks.first { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }
    }

    /// Whether a cell is ticked: the repo's task is switched on and sends this block.
    static func isOn(_ block: String, repo: String, in tasks: [ScheduledTask]) -> Bool {
        guard let t = task(for: repo, in: tasks) else { return false }
        return t.on != false && t.blocks.contains(block)
    }

    /// "HH:MM" plus minutes, wrapped at midnight; nil for a malformed time.
    static func shifted(_ at: String, by minutes: Int) -> String? {
        let p = at.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0...23).contains(p[0]), (0...59).contains(p[1]) else { return nil }
        let m = ((p[0] * 60 + p[1] + minutes) % 1440 + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// The first half-hour from 01:00 on that no daily task uses yet, so a new task does not start with another.
    static func freeTime(_ tasks: [ScheduledTask]) -> String {
        let used = Set(tasks.compactMap { $0.schedule.kind == "daily" ? $0.schedule.at : nil })
        for k in 0..<48 { if let t = shifted("01:00", by: k * step), !used.contains(t) { return t } }
        return "01:00"
    }

    /// A new id from the repo's name, never one that is taken.
    static func newId(_ repo: String, in tasks: [ScheduledTask]) -> String {
        let base = TasksSettings.slug(String(repo.split(separator: "/").last ?? ""), or: "task")
        var id = base, k = 2
        while tasks.contains(where: { $0.id == id }) { id = "\(base)-\(k)"; k += 1 }
        return id
    }

    /// A click on a cell. On: the block joins the repo's task, which is switched on (a repo without one gets a daily
    /// task at a free time). Off: the block leaves; the last block stays in the list and the task is switched off
    /// instead, because a task without blocks cannot be saved.
    static func toggle(_ block: String, repo: String, in tasks: [ScheduledTask]) -> [ScheduledTask] {
        var out = tasks
        let on = isOn(block, repo: repo, in: tasks)
        if let i = out.firstIndex(where: { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }) {
            var t = out[i]
            if on {
                if t.blocks.count > 1 { t.blocks.removeAll { $0 == block } } else { t.on = false }
            } else {
                if t.on == false { t.blocks = [block] } else if !t.blocks.contains(block) { t.blocks.append(block) }
                t.on = true
            }
            out[i] = t
        } else if !on {
            out.append(ScheduledTask(id: newId(repo, in: out), name: nil, repo: repo, blocks: [block],
                                     schedule: TaskSchedule(kind: "daily", at: freeTime(out), date: nil, minute: nil, days: Array(1...7)),
                                     model: "sonnet", on: true, account: nil, last: nil))
        }
        return out
    }

    /// A preset for each repo: its blocks, model and a daily time, `step` minutes apart in the order given; switched on.
    /// An existing task keeps its id, name and account.
    static func apply(_ p: TaskPreset, to repos: [String], in tasks: [ScheduledTask]) -> [ScheduledTask] {
        var out = tasks
        for (k, repo) in repos.enumerated() {
            let at = shifted(p.at, by: k * step) ?? p.at
            let schedule = TaskSchedule(kind: "daily", at: at, date: nil, minute: nil, days: Array(1...7))
            if let i = out.firstIndex(where: { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }) {
                out[i].blocks = p.blocks; out[i].model = p.model; out[i].schedule = schedule; out[i].on = true
            } else {
                out.append(ScheduledTask(id: newId(repo, in: out), name: nil, repo: repo, blocks: p.blocks,
                                         schedule: schedule, model: p.model, on: true, account: nil, last: nil))
            }
        }
        return out
    }

    /// The presets shown when the user has made none: one per block, and one with all of them.
    static func defaults(_ blocks: [TaskBlock]) -> [TaskPreset] {
        var out = blocks.map { TaskPreset(id: "block-" + $0.id, name: $0.name, blocks: [$0.id], model: "sonnet", at: "01:00") }
        if blocks.count > 1 {
            out.append(TaskPreset(id: "all", name: L("All blocks", "Alle Bausteine"), blocks: blocks.map(\.id), model: "sonnet", at: "01:00"))
        }
        return out
    }

    /// Presets without the blocks that are gone; a preset left with none is dropped.
    static func clean(_ presets: [TaskPreset], blocks: [TaskBlock]) -> [TaskPreset] {
        let ids = Set(blocks.map(\.id))
        return presets.compactMap { p in
            var p = p; p.blocks = p.blocks.filter { ids.contains($0) }
            return p.blocks.isEmpty ? nil : p
        }
    }

    /// Repos with a task first (in the task order), then the other known ones, alphabetically; filtered by `query`.
    static func rows(tasks: [ScheduledTask], known: [String], query: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for r in tasks.map(\.repo) + known.sorted() where seen.insert(r.lowercased()).inserted { out.append(r) }
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? out : out.filter { $0.localizedCaseInsensitiveContains(q) }
    }
}

struct PresetManagerView: View {
    @Environment(\.openSettings) private var openSettings
    @State private var status: TasksStatus?
    @State private var known: [String] = []
    @State private var readError: String?
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    @State private var query = ""
    @State private var picked: Set<String> = []
    @State private var editPreset: TaskPreset?
    @State private var applying: TaskPreset?
    @State private var sendNow: ScheduledTask?
    @State private var stored: [TaskPreset]? = (try? JSONDecoder().decode([TaskPreset].self, from: UserDefaults.standard.data(forKey: "taskPresets") ?? Data()))

    private var blocks: [TaskBlock] { status?.blocks ?? [] }
    private var tasks: [ScheduledTask] { status?.tasks ?? [] }
    private var presets: [TaskPreset] { stored.map { PresetRules.clean($0, blocks: blocks) } ?? PresetRules.defaults(blocks) }
    private var rows: [String] { PresetRules.rows(tasks: tasks, known: known, query: query) }

    /// Nothing goes out while the account signed in now has no routine (the tasks then say "needs-setup").
    private var notSetUp: Bool {
        guard let s = status else { return false }
        let have = Set(s.accounts.filter { !$0.routines.isEmpty && !$0.tokens.isEmpty }.map(\.id))
        return s.active == nil || !have.contains(s.active ?? "") || s.tasks.contains { $0.last?.status == "needs-setup" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            presetBar
            Divider()
            grid
            footer
        }
        .padding(14)
        .frame(minWidth: 720, minHeight: 480)
        .task { await reload(); await loadRepos() }
        .sheet(item: $editPreset) { p in
            PresetEditor(preset: p, blocks: blocks) { saved, delete in
                editPreset = nil
                guard let saved else { return }
                var list = presets
                if delete { list.removeAll { $0.id == saved.id } }
                else if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved }
                else { list.append(saved) }
                storePresets(list)
            }
        }
        .confirmationDialog(L("Apply “\(applying?.name ?? "")” to \(picked.count) repos?", "„\(applying?.name ?? "")“ auf \(picked.count) Repos anwenden?"),
                            isPresented: Binding(get: { applying != nil }, set: { if !$0 { applying = nil } }), titleVisibility: .visible) {
            Button(L("Apply", "Anwenden")) {
                if let p = applying { Task { await save(PresetRules.apply(p, to: rows.filter { picked.contains($0) }, in: tasks)) } }
                applying = nil
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { applying = nil }
        } message: {
            Text(L("Each picked repo then sends these blocks every day from \(applying?.at ?? ""), \(PresetRules.step) minutes apart. Their old blocks are replaced.",
                   "Jedes gewählte Repo sendet dann täglich diese Bausteine, ab \(applying?.at ?? "") im Abstand von \(PresetRules.step) Minuten. Die bisherigen Bausteine werden ersetzt."))
        }
        .confirmationDialog(L("Send “\(sendNow?.name ?? sendNow?.id ?? "")” to Claude now?", "„\(sendNow?.name ?? sendNow?.id ?? "")“ jetzt an Claude senden?"),
                            isPresented: Binding(get: { sendNow != nil }, set: { if !$0 { sendNow = nil } }), titleVisibility: .visible) {
            Button(L("Send now", "Jetzt senden")) { if let t = sendNow { Task { await run(["tasks", "run", t.id, "--yes"], timeout: 90) } }; sendNow = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { sendNow = nil }
        } message: {
            Text(L("A Claude session starts in the cloud and opens pull requests in \(sendNow?.repo ?? "").", "In der Cloud startet eine Claude-Sitzung und öffnet Pull Requests in \(sendNow?.repo ?? "")."))
        }
    }

    // MARK: - parts

    @ViewBuilder private var header: some View {
        Text(L("Tick which prompt blocks run every day in which repo. A click saves at once. Each run goes to your Claude routine in the cloud, which opens pull requests; nothing is deployed.",
               "Hake an, welche Prompt-Bausteine jeden Tag in welchem Repo laufen. Ein Klick speichert sofort. Jeder Lauf geht an deine Claude-Routine in der Cloud, die Pull Requests öffnet; es wird nichts deployt."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let e = readError {
            Text(L("Could not read the tasks: ", "Aufgaben nicht lesbar: ") + LogTools.maskSecrets(e)).font(.caption).foregroundStyle(.red)
        }
        if notSetUp {
            HStack {
                Label(L("Nothing is sent yet: the Claude account signed in now has no routine with a token. Set it up once in Settings > Tasks.",
                        "Noch geht nichts raus: Das jetzt angemeldete Claude-Konto hat keine Routine mit Token. Einmal in Einstellungen › Aufgaben einrichten."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                Spacer()
                Button(L("Set up …", "Einrichten …")) { openTasksSettings() }
            }
        }
        HStack {
            Toggle(L("Send by themselves every day", "Jeden Tag selbst senden"), isOn: Binding(
                get: { status?.scheduled ?? false },
                set: { on in Task {
                    if on, !(await OwnerCheck.confirm(L("let the tasks that are switched on go to Claude by themselves", "die eingeschalteten Aufgaben selbst an Claude senden lassen"))) { return }
                    await run(["tasks", "schedule", on ? "on" : "off"]) } }))
                .disabled(busy || status == nil)
            Spacer()
            TextField(L("Filter repos", "Repos filtern"), text: $query).textFieldStyle(.roundedBorder).frame(width: 200)
            Button { Task { await reload(); await loadRepos() } } label: { Image(systemName: "arrow.clockwise") }
                .help(L("Reload", "Neu laden")).accessibilityLabel(L("Reload", "Neu laden")).disabled(busy)
        }
    }

    private var presetBar: some View {
        HStack(spacing: 6) {
            Text(L("Presets:", "Presets:")).font(.callout.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(presets) { p in
                        Button(p.name) { applying = p }
                            .disabled(busy || picked.isEmpty)
                            .help(L("Apply to the ticked repos (left column). Right-click to edit.", "Auf die angehakten Repos anwenden (linke Spalte). Rechtsklick zum Bearbeiten."))
                            .contextMenu {
                                Button(L("Edit …", "Bearbeiten …")) { editPreset = p }
                                Button(L("Duplicate", "Duplizieren")) {
                                    var c = p; c.id = UUID().uuidString; c.name += L(" (copy)", " (Kopie)"); storePresets(presets + [c])
                                }
                            }
                    }
                }
            }
            Button(L("New preset …", "Neues Preset …")) {
                editPreset = TaskPreset(id: UUID().uuidString, name: "", blocks: blocks.first.map { [$0.id] } ?? [], model: "sonnet", at: "01:00")
            }
            .disabled(blocks.isEmpty)
        }
    }

    private var grid: some View {
        ScrollView([.vertical, .horizontal]) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Toggle("", isOn: Binding(get: { !rows.isEmpty && rows.allSatisfy { picked.contains($0) } },
                                             set: { picked = $0 ? Set(rows) : [] }))
                        .labelsHidden().help(L("Pick all shown repos for a preset", "Alle angezeigten Repos für ein Preset wählen"))
                    Text(L("Repo", "Repo")).bold()
                    ForEach(blocks) { b in Text(b.name).bold().lineLimit(2).frame(maxWidth: 110).help(b.text) }
                    Text(L("Time", "Uhrzeit")).bold()
                    Text("")
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(rows, id: \.self) { repo in row(repo) }
            }
            .padding(.vertical, 4)
        }
        .overlay {
            if status != nil && blocks.isEmpty {
                Text(L("No prompt blocks yet. Add them in Settings > Tasks.", "Noch keine Prompt-Bausteine. Lege sie in Einstellungen › Aufgaben an.")).foregroundStyle(.secondary)
            } else if status != nil && rows.isEmpty {
                Text(L("No repos found.", "Keine Repos gefunden.")).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func row(_ repo: String) -> some View {
        let t = PresetRules.task(for: repo, in: tasks)
        GridRow {
            Toggle("", isOn: Binding(get: { picked.contains(repo) },
                                     set: { if $0 { picked.insert(repo) } else { picked.remove(repo) } })).labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(repo).foregroundStyle(t?.on == false || t == nil ? .secondary : .primary)
                if let l = t?.last { Text(TasksSettings.statusText(l)).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            ForEach(blocks) { b in
                Toggle("", isOn: Binding(get: { PresetRules.isOn(b.id, repo: repo, in: tasks) },
                                         set: { _ in Task { await save(PresetRules.toggle(b.id, repo: repo, in: tasks)) } }))
                    .labelsHidden().disabled(busy).frame(maxWidth: 110)
            }
            Text(t.map { TasksSettings.scheduleText($0.schedule) } ?? "–").font(.caption).foregroundStyle(.secondary)
            if let t {
                Button(L("Send now", "Jetzt senden")) { sendNow = t }.buttonStyle(.link).disabled(busy || t.on == false)
            } else { Text("") }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            if let m = message {
                Text(m).font(.caption).foregroundStyle(failed ? .red : .secondary).textSelection(.enabled).lineLimit(3)
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button(L("Settings > Tasks …", "Einstellungen › Aufgaben …")) { openTasksSettings() }
        }
    }

    // MARK: - actions

    private func openTasksSettings() {
        UserDefaults.standard.set(SettingsTab.tasks.rawValue, forKey: SettingsNav.tabKey)
        NSApp.activate(ignoringOtherApps: true); openSettings()
    }

    private func storePresets(_ list: [TaskPreset]) {
        stored = list
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "taskPresets") }
    }

    /// The whole file through `deploys tasks save`, which checks it first (as Settings > Tasks does).
    private func save(_ newTasks: [ScheduledTask]) async {
        guard let s = status else { return }
        let file = TasksFileOut(perDay: s.perDay, perTask: s.perTask, blocks: s.blocks, tasks: newTasks.map(\.saved))
        guard let data = try? JSONEncoder().encode(file), let text = String(data: data, encoding: .utf8) else { return }
        await run(["tasks", "save"], stdin: text)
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

    private func reload() async {
        do { status = try await Tool.json(["tasks", "status", "--json"], as: TasksStatus.self, timeout: 20); readError = nil }
        catch { readError = error.localizedDescription }
    }

    private func loadRepos() async {
        known = (try? await Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60)) ?? known
    }
}

/// What `deploys tasks save` reads; the same fields as Settings > Tasks writes.
private struct TasksFileOut: Encodable {
    let version = 1
    let perDay: Int?
    let perTask: Int?
    let blocks: [TaskBlock]
    let tasks: [ScheduledTask]
}

/// One preset: name, blocks, model, start time.
struct PresetEditor: View {
    @State var preset: TaskPreset
    let blocks: [TaskBlock]
    let done: (TaskPreset?, Bool) -> Void

    private var ok: Bool {
        !preset.name.trimmingCharacters(in: .whitespaces).isEmpty && !preset.blocks.isEmpty && PresetRules.shifted(preset.at, by: 0) != nil
    }

    var body: some View {
        Form {
            TextField(L("Name", "Name"), text: $preset.name)
            Section(L("Blocks", "Bausteine")) {
                ForEach(blocks) { b in
                    Toggle(b.name, isOn: Binding(get: { preset.blocks.contains(b.id) },
                                                 set: { on in if on { preset.blocks.append(b.id) } else { preset.blocks.removeAll { $0 == b.id } } }))
                        .help(b.text)
                }
            }
            Picker(L("Model", "Modell"), selection: $preset.model) {
                ForEach(TasksSettings.models, id: \.self) { Text($0).tag($0) }
            }
            TextField(L("Daily from (HH:MM)", "Täglich ab (HH:MM)"), text: $preset.at)
            Text(L("The first repo starts at this time, each next one \(PresetRules.step) minutes later.",
                   "Das erste Repo startet zu dieser Zeit, jedes weitere \(PresetRules.step) Minuten später."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { done(nil, false) } }
            ToolbarItem(placement: .destructiveAction) { Button(L("Delete", "Löschen"), role: .destructive) { done(preset, true) } }
            ToolbarItem(placement: .confirmationAction) { Button(L("Save", "Speichern")) { done(preset, false) }.disabled(!ok) }
        }
    }
}

/// Deploy menu → "Daily Tasks …" (⇧⌘T).
struct PresetManagerCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("Daily Tasks …", "Tägliche Aufgaben …")) { openWindow(id: "presets"); NSApp.activate(ignoringOtherApps: true) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }
    }
}
