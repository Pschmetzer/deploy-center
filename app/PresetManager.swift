// Deploy Center — Deploy menu > "Daily Tasks …": the tasks of Settings > Tasks as one grid, repo by prompt block.
// One click on a cell switches a block on or off for a repo; a preset (a named set of blocks with a model and a time)
// goes to several repos in one click, at staggered times. Presets live in the app (UserDefaults); applying one writes
// plain tasks through `deploys tasks save`, so the CLI stays the one source of truth and Settings > Tasks shows the
// same list. Nothing here deploys; a send only starts the user's own Claude routine, which opens pull requests.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A named set of prompt blocks with a model and a daily start time.
struct TaskPreset: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var blocks: [String]
    var model: String
    var at: String              // HH:MM, the first repo; the next ones follow every `step` minutes
    /// Weekdays 1 (Monday) … 7; nil or empty: every day.
    var days: [Int]? = nil
    /// Minutes between one repo and the next; nil: `PresetRules.step`.
    var step: Int? = nil
    /// An SF Symbol shown on the chip and the badge; nil: none.
    var symbol: String? = nil
}

/// Which repos the grid shows.
enum PresetRowFilter: String, CaseIterable, Identifiable {
    case all, withTask, withoutTask, noPreset
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return L("All", "Alle")
        case .withTask: return L("With task", "Mit Aufgabe")
        case .withoutTask: return L("Without", "Ohne")
        case .noPreset: return L("No preset", "Ohne Preset")
        }
    }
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
        for (repo, at) in plan(p, repos: repos) {
            let schedule = TaskSchedule(kind: "daily", at: at, date: nil, minute: nil, days: days(of: p))
            if let i = out.firstIndex(where: { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }) {
                out[i].blocks = p.blocks; out[i].model = p.model; out[i].schedule = schedule; out[i].on = true
            } else {
                out.append(ScheduledTask(id: newId(repo, in: out), name: nil, repo: repo, blocks: p.blocks,
                                         schedule: schedule, model: p.model, on: true, account: nil, last: nil))
            }
        }
        return out
    }

    /// Minutes between two repos of a preset: its own (0 … 240) or the default.
    static func step(of p: TaskPreset) -> Int { min(240, max(0, p.step ?? step)) }

    /// The weekdays of a preset, sorted; every day when it names none.
    static func days(of p: TaskPreset) -> [Int] {
        let d = Array(Set((p.days ?? []).filter { (1...7).contains($0) })).sorted()
        return d.isEmpty ? Array(1...7) : d
    }

    /// Each repo with the time it starts at, in the order given.
    static func plan(_ p: TaskPreset, repos: [String]) -> [(repo: String, at: String)] {
        repos.enumerated().map { k, r in (r, shifted(p.at, by: k * step(of: p)) ?? p.at) }
    }

    /// A task's schedule and model as they are now: "weekly 09:00 · Mo · opus". Pure.
    static func oldPlan(_ t: ScheduledTask, like p: TaskPreset) -> String {
        let kind: String
        switch t.schedule.kind {
        case "once": kind = L("once", "einmal")
        case "hourly": kind = L("hourly", "stündlich")
        case "weekly": kind = L("weekly", "wöchentlich")
        default: kind = L("daily", "täglich")
        }
        var q = p; q.days = t.schedule.days
        let time = t.schedule.at.map { " " + $0 } ?? ""
        return kind + time + " · " + daysText(q) + " · " + (t.model ?? "sonnet")
    }

    /// Would applying `p` at `at` change the task's schedule or model? Pure.
    static func replacesPlan(_ t: ScheduledTask, with p: TaskPreset, at: String) -> Bool {
        var q = p; q.days = t.schedule.days
        return t.schedule.kind != "daily" || t.schedule.at != at || days(of: q) != days(of: p) || (t.model ?? "sonnet") != p.model
    }

    /// "Mo–Fr", "every day", "Mo, We, Fr": the weekdays of a preset in short.
    static func daysText(_ p: TaskPreset) -> String {
        let d = days(of: p)
        if d.count == 7 { return L("every day", "täglich") }
        if d == [1, 2, 3, 4, 5] { return L("Mon–Fri", "Mo–Fr") }
        if d == [6, 7] { return L("weekends", "am Wochenende") }
        return d.map { String(NightlySettings.weekday($0).prefix(2)) }.joined(separator: ", ")
    }

    /// The repos whose task follows this preset now.
    static func following(_ p: TaskPreset, tasks: [ScheduledTask]) -> [String] {
        tasks.filter { matching([p], task: $0) != nil }.map(\.repo)
    }

    /// Switches the tasks of these repos on or off; repos without a task stay without one.
    static func setOn(_ on: Bool, repos: Set<String>, in tasks: [ScheduledTask]) -> [ScheduledTask] {
        let keys = Set(repos.map { $0.lowercased() })
        return tasks.map { t in var t = t; if keys.contains(t.repo.lowercased()) { t.on = on }; return t }
    }

    /// Gives the tasks of these repos another model.
    static func setModel(_ model: String, repos: Set<String>, in tasks: [ScheduledTask]) -> [ScheduledTask] {
        let keys = Set(repos.map { $0.lowercased() })
        return tasks.map { t in var t = t; if keys.contains(t.repo.lowercased()) { t.model = model }; return t }
    }

    /// The rows a filter keeps.
    static func filter(_ rows: [String], by f: PresetRowFilter, tasks: [ScheduledTask], presets: [TaskPreset]) -> [String] {
        switch f {
        case .all: return rows
        case .withTask: return rows.filter { task(for: $0, in: tasks) != nil }
        case .withoutTask: return rows.filter { task(for: $0, in: tasks) == nil }
        case .noPreset: return rows.filter { task(for: $0, in: tasks) != nil && matching(presets, task: task(for: $0, in: tasks)) == nil }
        }
    }

    /// Presets read from a file join the list: an id that is taken gets a new one, blocks that do not exist here are
    /// dropped (a preset left with none is not taken). Nil when the data is no list of presets.
    static func importing(_ data: Data, into list: [TaskPreset], blocks: [TaskBlock], newId: () -> String = { UUID().uuidString }) -> [TaskPreset]? {
        guard let read = try? JSONDecoder().decode([TaskPreset].self, from: data) else { return nil }
        var out = list
        for var p in clean(read, blocks: blocks) {
            if out.contains(where: { $0.id == p.id }) { p.id = newId() }
            out.append(p)
        }
        return out
    }

    /// What an export file holds: the presets and the blocks they use (name and text), so a preset keeps its blocks on
    /// another Mac. Files from before hold only the list of presets (`blocks` stays empty).
    struct PresetFile: Codable, Equatable {
        var presets: [TaskPreset]
        var blocks: [TaskBlock] = []
    }

    /// True when a block's text looks like it holds a secret (a key, token or password): as `deploys tasks export`, such a
    /// block is neither written to a file nor taken from one. Pure.
    static func looksSecret(_ b: TaskBlock) -> Bool { LogTools.maskSecrets(b.text) != b.text }

    /// The file for these presets: each with the blocks it uses, once, in the order first met; a block that looks like it
    /// holds a secret is left out. Pure.
    static func exportFile(_ presets: [TaskPreset], blocks: [TaskBlock]) -> PresetFile {
        var used: [String] = []
        for p in presets { for id in p.blocks where !used.contains(id) { used.append(id) } }
        return PresetFile(presets: presets, blocks: used.compactMap { id in blocks.first { $0.id == id && !looksSecret($0) } })
    }

    /// The file's content: the new form, or the old list of presets. Nil for anything else. Pure.
    static func readFile(_ data: Data) -> PresetFile? {
        let dec = JSONDecoder()
        if let f = try? dec.decode(PresetFile.self, from: data) { return f }
        if let list = try? dec.decode([TaskPreset].self, from: data) { return PresetFile(presets: list) }
        return nil
    }

    /// What an import would do: the presets to join the list, and the blocks to add to the task blocks.
    struct ImportPlan: Equatable {
        var presets: [TaskPreset]
        var newBlocks: [TaskBlock]
        /// All task blocks after the import (the ones here and the new ones).
        var blocks: [TaskBlock]
    }

    /// Plans an import. A block that is here already (same name and text, under any id) is used as it is; one that is
    /// not is added from the file (under a new id if its id is taken); one the file does not carry and that is not here
    /// is dropped, and a preset left with none is not taken. A taken preset id gets a new one. Pure.
    static func plan(_ file: PresetFile, into list: [TaskPreset], blocks: [TaskBlock], newId: () -> String = { UUID().uuidString }) -> ImportPlan {
        var all = blocks, added: [TaskBlock] = [], map: [String: String] = [:]
        for b in file.blocks where !looksSecret(b) {
            if let same = all.first(where: { $0.name == b.name && $0.text == b.text }) { map[b.id] = same.id; continue }
            var b = b; if b.id.count > 36 { b.id = String(b.id.prefix(36)) }
            if let next = TaskTemplates.adding(b, to: all), let n = next.last { all = next; added.append(n); map[b.id] = n.id }
        }
        var out = list
        for var p in file.presets {
            p.blocks = p.blocks.compactMap { id in map[id] ?? (all.contains { $0.id == id } && !file.blocks.contains { $0.id == id } ? id : nil) }
            guard !p.blocks.isEmpty else { continue }
            if out.contains(where: { $0.id == p.id }) { p.id = newId() }
            out.append(p)
        }
        // Blocks added for a preset that was not taken are not needed.
        let needed = Set(out.dropFirst(list.count).flatMap(\.blocks))
        let keep = added.filter { needed.contains($0.id) }
        return ImportPlan(presets: out, newBlocks: keep, blocks: blocks + keep)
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

    /// The text Claude gets for these blocks, in their order: "## name" and the text, as `tasks_payload` writes it
    /// (lib/x-tasks.sh); the head (task, repo, model) and the repo's rules come on top when it is sent.
    static func promptText(_ ids: [String], blocks: [TaskBlock]) -> String {
        ids.compactMap { id in blocks.first { $0.id == id } }.map { "## \($0.name)\n\($0.text)\n" }.joined(separator: "\n")
    }

    /// The preset a repo's task follows now: same blocks (any order) and model, switched on. Nil when none fits.
    static func matching(_ presets: [TaskPreset], task: ScheduledTask?) -> TaskPreset? {
        guard let t = task, t.on != false else { return nil }
        return presets.first { Set($0.blocks) == Set(t.blocks) && $0.model == (t.model ?? "sonnet") }
    }

    /// The site of a repo, from the projects of the main list (first one with a domain); nil when none has one.
    static func domain(for repo: String, in items: [(repo: String?, domain: String?)]) -> String? {
        items.first { $0.repo?.caseInsensitiveCompare(repo) == .orderedSame && !($0.domain ?? "").isEmpty }?.domain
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
    @ObservedObject var store: Store
    @Environment(\.openSettings) private var openSettings
    @Environment(\.controlActiveState) private var windowState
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
    @State private var showPrompts: TaskPreset?
    @State private var showBlock: TaskBlock?
    /// Held, not watched: only the pinned cells of the grid redraw while it scrolls.
    @State private var gridScroll = GridScroll()
    @State private var previewTask: ScheduledTask?
    @State private var ready: [TaskTemplates.Ready] = []
    @State private var rowFilter: PresetRowFilter = .all
    @State private var sendMany = false
    @State private var stored: [TaskPreset]?

    private var blocks: [TaskBlock] { status?.blocks ?? [] }
    private var tasks: [ScheduledTask] { status?.tasks ?? [] }
    private var presets: [TaskPreset] { stored.map { PresetRules.clean($0, blocks: blocks) } ?? PresetRules.defaults(blocks) }
    private var rows: [String] { PresetRules.filter(PresetRules.rows(tasks: tasks, known: known, query: query), by: rowFilter, tasks: tasks, presets: presets) }
    /// The ticked repos the grid shows: what every bulk action works on. A search or filter hides, it does not include.
    private var shownPicked: [String] { rows.filter { picked.contains($0) } }
    /// Those of them that have a task.
    private var pickedTasks: [ScheduledTask] { shownPicked.compactMap { PresetRules.task(for: $0, in: tasks) } }
    private var sites: [(repo: String?, domain: String?)] { store.allItems.map { ($0.repo, $0.domain) } }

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
            if !picked.isEmpty { bulkBar }
            Divider()
            grid
            footer
        }
        .padding(14)
        .frame(minWidth: 720, minHeight: 480)
        .task {
            stored = try? JSONDecoder().decode([TaskPreset].self, from: UserDefaults.standard.data(forKey: "taskPresets") ?? Data())
            await reload(); await loadRepos()
        }
        // Back in front: Settings > Tasks or the CLI may have changed the tasks meanwhile.
        .onChange(of: windowState) { _, s in if s == .key { Task { await reload() } } }
        .sheet(item: $editPreset) { p in
            PresetEditor(preset: p, blocks: blocks, isNew: !presets.contains { $0.id == p.id }) { saved, delete in
                editPreset = nil
                guard let saved else { return }
                var list = presets
                if delete { list.removeAll { $0.id == saved.id } }
                else if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved }
                else { list.append(saved) }
                storePresets(list)
            }
        }
        .sheet(item: $applying) { p in
            PresetApplySheet(preset: p, plan: PresetRules.plan(p, repos: shownPicked), tasks: tasks, blocks: blocks) { ok in
                applying = nil
                let repos = shownPicked
                if ok { Task { await save { PresetRules.apply(p, to: repos, in: $0) } } }
            }
        }
        .confirmationDialog(L("Send \(pickedTasks.filter { $0.on != false }.count) tasks to Claude now?", "\(pickedTasks.filter { $0.on != false }.count) Aufgaben jetzt an Claude senden?"),
                            isPresented: $sendMany, titleVisibility: .visible) {
            Button(L("Send now", "Jetzt senden")) { let list = pickedTasks.filter { $0.on != false }; Task { await sendAll(list) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("One Claude session per repo starts in the cloud and opens pull requests. Switched-off tasks are left out.",
                   "Pro Repo startet eine Claude-Sitzung in der Cloud und öffnet Pull Requests. Ausgeschaltete Aufgaben bleiben draußen."))
        }
        .confirmationDialog(L("Send “\(sendNow?.name ?? sendNow?.id ?? "")” to Claude now?", "„\(sendNow?.name ?? sendNow?.id ?? "")“ jetzt an Claude senden?"),
                            isPresented: Binding(get: { sendNow != nil }, set: { if !$0 { sendNow = nil } }), titleVisibility: .visible) {
            Button(L("Send now", "Jetzt senden")) { if let t = sendNow { Task { await run(["tasks", "run", t.id, "--yes"], timeout: 90) } }; sendNow = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { sendNow = nil }
        } message: {
            Text(L("A Claude session starts in the cloud and opens pull requests in \(Demo.mask(sendNow?.repo ?? "")).", "In der Cloud startet eine Claude-Sitzung und öffnet Pull Requests in \(Demo.mask(sendNow?.repo ?? ""))."))
        }
    }

    // MARK: - parts

    @ViewBuilder private var header: some View {
        Text(L("Tick which prompt blocks run every day in which repo. A click saves at once. Each run goes to your Claude routine in the cloud, which opens pull requests; nothing is deployed.",
               "Hake an, welche Prompt-Bausteine jeden Tag in welchem Repo laufen. Ein Klick speichert sofort. Jeder Lauf geht an deine Claude-Routine in der Cloud, die Pull Requests öffnet; es wird nichts deployt."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let e = readError {
            Text(L("Could not read the tasks: ", "Aufgaben nicht lesbar: ") + LogTools.maskSecrets(e)).font(.caption).foregroundStyle(Color.dangerText)
        }
        if notSetUp {
            HStack {
                Label(L("Nothing is sent yet: the Claude account signed in now has no routine with a token. Set it up once in Settings > Tasks.",
                        "Noch geht nichts raus: Das jetzt angemeldete Claude-Konto hat keine Routine mit Token. Einmal in Einstellungen › Aufgaben einrichten."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Color.warningText)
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
            Picker(L("Show", "Zeigen"), selection: $rowFilter) {
                ForEach(PresetRowFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help(L("Which repos the list shows", "Welche Repos die Liste zeigt"))
            TextField(L("Filter repos", "Repos filtern"), text: $query).textFieldStyle(.roundedBorder).frame(width: 180)
            Button { Task { await reload(); await loadRepos() } } label: { Image(systemName: "arrow.clockwise") }
                .help(L("Reload", "Neu laden")).accessibilityLabel(L("Reload", "Neu laden")).disabled(busy)
        }
    }

    private var presetBar: some View {
        HStack(spacing: 6) {
            Text(L("Presets:", "Presets:")).font(.callout.weight(.semibold))
            // Wraps instead of scrolling: with a plain mouse nobody saw the presets on the right.
            FlowRow(gap: 6) {
                    ForEach(presets) { p in
                        HStack(spacing: 0) {
                            Button { applying = p } label: {
                                HStack(spacing: 4) {
                                    if let sym = p.symbol { Image(systemName: sym) }
                                    Text(p.name)
                                    let n = PresetRules.following(p, tasks: tasks).count
                                    if n > 0 { Text("\(n)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
                                }
                            }
                                .disabled(busy || shownPicked.isEmpty)
                                .help(L("Apply to the ticked repos (left column). Right-click to edit.", "Auf die angehakten Repos anwenden (linke Spalte). Rechtsklick zum Bearbeiten."))
                            Button { showPrompts = p } label: { Image(systemName: "text.magnifyingglass") }
                                .accessibilityLabel(L("Show prompts", "Prompts zeigen"))
                                .buttonStyle(.borderless).padding(.horizontal, 4)
                                .help(L("Show the prompts of this preset", "Prompts dieses Presets zeigen"))
                                .popover(isPresented: Binding(get: { showPrompts?.id == p.id }, set: { if !$0 { showPrompts = nil } })) {
                                    PromptPreview(title: p.name, subtitle: L("Model \(p.model) · \(PresetRules.daysText(p)) from \(p.at), every next repo \(PresetRules.step(of: p)) min later",
                                                                             "Modell \(p.model) · \(PresetRules.daysText(p)) ab \(p.at), jedes weitere Repo \(PresetRules.step(of: p)) Min. später"),
                                                  ids: p.blocks, blocks: blocks)
                                }
                        }
                        .contextMenu {
                                Button(L("Show prompts", "Prompts zeigen")) { showPrompts = p }
                                Button(L("Edit …", "Bearbeiten …")) { editPreset = p }
                                Button(L("Tick the repos that follow it", "Repos mit diesem Preset anhaken")) { picked = Set(PresetRules.following(p, tasks: tasks)) }
                                Button(L("Duplicate", "Duplizieren")) {
                                    var c = p; c.id = UUID().uuidString; c.name += L(" (copy)", " (Kopie)"); storePresets(presets + [c])
                                }
                                Button(L("Move left", "Nach links")) { movePreset(p, by: -1) }.disabled(presets.first?.id == p.id)
                                Button(L("Move right", "Nach rechts")) { movePreset(p, by: 1) }.disabled(presets.last?.id == p.id)
                            }
                    }
            }
            Button(L("New preset …", "Neues Preset …")) {
                editPreset = TaskPreset(id: UUID().uuidString, name: "", blocks: blocks.first.map { [$0.id] } ?? [], model: "sonnet", at: "01:00")
            }
            .disabled(blocks.isEmpty)
            // Ready-made presets (deploys tasks presets): their templates become blocks, the preset joins the bar.
            Menu(L("Ready-made", "Fertige")) {
                ForEach(ready) { r in
                    Button(r.title) { Task { await addReady(r) } }.help(r.templates.map(\.name).joined(separator: ", "))
                }
            }
            .fixedSize()
            .disabled(busy || status == nil || ready.isEmpty)
            .help(L("Add a ready-made preset: maintenance, quality, release prep or hardening. Its prompts become blocks you can edit.",
                    "Ein fertiges Preset hinzufügen: Wartung, Qualität, Release vorbereiten oder Härten. Seine Prompts werden zu Bausteinen, die du bearbeiten kannst."))
            .task { if ready.isEmpty { ready = await TaskTemplates.loadPresets() } }
            Menu {
                Button(L("Export presets …", "Presets exportieren …")) { exportPresets() }
                Button(L("Import presets …", "Presets importieren …")) { importPresets() }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
            // Without the loaded blocks the list reads as empty: a file written or saved then would hold nothing.
            .disabled(status == nil)
            .help(L("Export or import presets as a file", "Presets als Datei exportieren oder importieren"))
            .accessibilityLabel(L("More preset actions", "Weitere Preset-Aktionen"))
        }
    }

    /// What can be done with the ticked repos at once.
    private var bulkBar: some View {
        HStack(spacing: 10) {
            let hidden = picked.count - shownPicked.count
            Text(hidden == 0 ? L("\(picked.count) ticked:", "\(picked.count) angehakt:")
                 : L("\(picked.count) ticked, \(hidden) hidden and left alone:", "\(picked.count) angehakt, \(hidden) ausgeblendet und außen vor:"))
                .font(.callout.weight(.semibold))
            Button(L("Switch on", "Einschalten")) { let repos = Set(shownPicked); Task { await save { PresetRules.setOn(true, repos: repos, in: $0) } } }
                .disabled(busy || pickedTasks.isEmpty)
            Button(L("Switch off", "Ausschalten")) { let repos = Set(shownPicked); Task { await save { PresetRules.setOn(false, repos: repos, in: $0) } } }
                .disabled(busy || pickedTasks.isEmpty)
            Menu(L("Model", "Modell")) {
                ForEach(TasksSettings.models, id: \.self) { m in Button(m) { let repos = Set(shownPicked); Task { await save { PresetRules.setModel(m, repos: repos, in: $0) } } } }
            }
            .fixedSize().disabled(busy || pickedTasks.isEmpty)
            Button(L("Send now …", "Jetzt senden …")) { sendMany = true }
                .disabled(busy || !pickedTasks.contains { $0.on != false })
            Spacer()
            Button(L("Untick all", "Alle abhaken")) { picked = [] }.buttonStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.08)))
    }

    private var grid: some View {
        ScrollView([.vertical, .horizontal]) {
            // No spacing: the cells pad themselves, so the pinned ones leave no gaps.
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Toggle("", isOn: Binding(get: { !rows.isEmpty && rows.allSatisfy { picked.contains($0) } },
                                             set: { picked = $0 ? Set(rows) : [] }))
                        .labelsHidden().help(L("Pick all shown repos for a preset", "Alle angezeigten Repos für ein Preset wählen"))
                        .accessibilityLabel(L("Select all repos", "Alle Repos auswählen"))
                        .pinned(gridScroll, top: true, leading: true)
                    Text(L("Repo", "Repo")).bold().pinned(gridScroll, top: true, leading: true)
                    ForEach(blocks) { b in
                        Button { showBlock = b } label: {
                            HStack(spacing: 3) { Text(b.name).bold().lineLimit(2); Image(systemName: "info.circle").font(.caption2).foregroundStyle(.secondary) }
                        }
                        .buttonStyle(.plain).frame(maxWidth: 110)
                        .help(L("Click to read the whole prompt", "Klicken, um den ganzen Prompt zu lesen"))
                        .popover(isPresented: Binding(get: { showBlock?.id == b.id }, set: { if !$0 { showBlock = nil } })) {
                            PromptPreview(title: b.name, subtitle: L("Prompt block · \(b.text.count) characters", "Prompt-Baustein · \(b.text.count) Zeichen"), ids: [b.id], blocks: blocks)
                        }
                        .pinned(gridScroll, top: true)
                    }
                    Text(L("Time", "Uhrzeit")).bold().pinned(gridScroll, top: true)
                    Text("").pinned(gridScroll, top: true)
                }
                ForEach(rows, id: \.self) { repo in row(repo) }
            }
            // None on top: rows would show through above the header.
            .padding(.bottom, 4)
        }
        .pinsCells(gridScroll)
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
                .accessibilityLabel(L("Select \(Demo.mask(repo))", "\(Demo.mask(repo)) auswählen"))
                .pinned(gridScroll, leading: true)
            HStack(spacing: 8) {
                Logo(domain: Demo.on ? nil : PresetRules.domain(for: repo, in: sites),
                     name: Demo.mask(String(repo.split(separator: "/").last ?? Substring(repo))), size: 24)
                    .opacity(t?.on == false || t == nil ? 0.5 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(GridScroll.short(Demo.mask(repo))).foregroundStyle(t?.on == false || t == nil ? .secondary : .primary).help(Demo.mask(repo))
                        if let m = PresetRules.matching(presets, task: t) {
                            Button { picked = Set(PresetRules.following(m, tasks: tasks)) } label: {
                                HStack(spacing: 3) {
                                    if let sym = m.symbol { Image(systemName: sym) }
                                    Text(m.name)
                                }
                                .font(.caption2.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.15))).foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .help(L("Follows the preset “\(m.name)”. Click to tick every repo that follows it.",
                                    "Folgt dem Preset „\(m.name)“. Klicken hakt alle Repos mit diesem Preset an."))
                        }
                    }
                    if let l = t?.last { Text(GridScroll.short(TasksSettings.statusText(l), 64)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).help(TasksSettings.statusText(l)) }
                }
            }
            .pinned(gridScroll, leading: true)
            ForEach(blocks) { b in
                Toggle("", isOn: Binding(get: { PresetRules.isOn(b.id, repo: repo, in: tasks) },
                                         // To what was clicked: a box someone else ticked meanwhile is not toggled back.
                                         set: { v in Task { await save { PresetRules.isOn(b.id, repo: repo, in: $0) == v ? $0 : PresetRules.toggle(b.id, repo: repo, in: $0) } } }))
                    .labelsHidden().disabled(busy).frame(maxWidth: 110)
                    .accessibilityLabel(L("\(b.name) for \(Demo.mask(repo))", "\(b.name) für \(Demo.mask(repo))"))
                    .padding(.horizontal, 6).padding(.vertical, 3)
            }
            Text(t.map { TasksSettings.scheduleText($0.schedule) } ?? "–").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
            if let t {
                HStack(spacing: 8) {
                    Button { previewTask = t } label: { Image(systemName: "text.magnifyingglass") }
                        .accessibilityLabel(L("What Claude gets", "Was Claude bekommt"))
                        .buttonStyle(.borderless)
                        .help(L("What Claude gets for this repo", "Was Claude für dieses Repo bekommt"))
                        .popover(isPresented: Binding(get: { previewTask?.id == t.id }, set: { if !$0 { previewTask = nil } })) {
                            PromptPreview(title: Demo.mask(t.name ?? repo), subtitle: L("Model \(t.model ?? "sonnet") · \(TasksSettings.scheduleText(t.schedule))",
                                                                           "Modell \(t.model ?? "sonnet") · \(TasksSettings.scheduleText(t.schedule))"),
                                          ids: t.blocks, blocks: blocks)
                        }
                    Button(L("Send now", "Jetzt senden")) { sendNow = t }.buttonStyle(.link).disabled(busy || t.on == false)
                }
                .padding(.horizontal, 6)
            } else { Text("") }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            if let m = message {
                Text(m).font(.caption).foregroundStyle(failed ? Color.dangerText : Color.secondary).textSelection(.enabled).lineLimit(3)
            }
            Spacer()
            if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            Button(L("Settings > Tasks …", "Einstellungen › Aufgaben …")) { openTasksSettings() }
        }
    }

    // MARK: - actions

    private func openTasksSettings() {
        UserDefaults.standard.set(SettingsTab.tasks.rawValue, forKey: SettingsNav.tabKey)
        NSApp.activate(ignoringOtherApps: true); openSettings()
    }

    /// A ready-made preset: its templates join the blocks (saved through `deploys tasks save`), then the preset joins the bar.
    private func addReady(_ r: TaskTemplates.Ready) async {
        guard await reload(), let s = status else { return }
        let (newBlocks, ids) = TaskTemplates.install(r, into: s.blocks)
        let list = presets
        if newBlocks != s.blocks {
            let file = TasksFileOut(perDay: s.perDay, perTask: s.perTask, blocks: newBlocks, tasks: s.tasks.map(\.saved))
            guard let data = try? JSONEncoder().encode(file), let text = String(data: data, encoding: .utf8) else { return }
            await run(["tasks", "save"], stdin: text)   // reloads the status
            guard status?.blocks == newBlocks else { return }   // not saved: the message of run says why
        }
        storePresets(list + [TaskTemplates.preset(r, ids: ids)])
    }

    /// Sends the tasks one after the other; the message shows the last answer.
    private func sendAll(_ list: [ScheduledTask]) async {
        for (sent, t) in list.enumerated() {
            await run(["tasks", "run", t.id, "--yes"], timeout: 90)
            guard failed else { continue }
            // Say what is out already and leave only the rest ticked: sending all again would start sessions twice.
            let open = Set(list.dropFirst(sent).map(\.repo))
            picked.subtract(Set(list.prefix(sent).map(\.repo)).subtracting(open))
            let why = message ?? ""
            message = L("\(sent) of \(list.count) sent, failed at \(Demo.mask(t.repo)): \(why)", "\(sent) von \(list.count) gesendet, Fehler bei \(Demo.mask(t.repo)): \(why)")
            return
        }
        message = L("Sent \(list.count) tasks to Claude.", "\(list.count) Aufgaben an Claude gesendet.")
    }

    private func exportPresets() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "deploy-center-presets.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = PresetRules.exportFile(presets, blocks: blocks)
        do { try enc.encode(file).write(to: url, options: .atomic); message = L("Exported \(presets.count) presets with \(file.blocks.count) blocks.", "\(presets.count) Presets mit \(file.blocks.count) Bausteinen exportiert."); failed = false }
        catch { message = error.localizedDescription; failed = true }
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let file = PresetRules.readFile(data) else {
            message = L("That file holds no presets.", "Die Datei enthält keine Presets."); failed = true; return
        }
        Task { await importPresets(file) }
    }

    /// Shows what comes new (presets and blocks), asks, saves the new blocks through `deploys tasks save`, then adds the presets.
    private func importPresets(_ file: PresetRules.PresetFile) async {
        guard await reload(), let s = status else { return }
        let plan = PresetRules.plan(file, into: presets, blocks: s.blocks)
        let added = plan.presets.count - presets.count
        guard added > 0 else {
            message = L("Nothing to import: no preset of the file has blocks that exist here or come with it.", "Nichts zu importieren: Kein Preset der Datei hat Bausteine, die es hier gibt oder die mitkommen."); failed = true; return
        }
        let a = NSAlert()
        a.messageText = L("Import \(added) presets?", "\(added) Presets importieren?")
        var info = plan.presets.dropFirst(presets.count).map { "• " + $0.name }.joined(separator: "\n")
        if !plan.newBlocks.isEmpty {
            info += "\n\n" + L("New blocks that will be added:", "Neue Bausteine, die dazukommen:") + "\n" + plan.newBlocks.map { "• " + $0.name }.joined(separator: "\n")
        }
        a.informativeText = info
        a.addButton(withTitle: L("Import", "Importieren"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if !plan.newBlocks.isEmpty {
            // Read again after the confirmation: a task changed meanwhile (switched off, edited) must not be overwritten.
            guard await reload(), let fresh = status else { return }
            let again = PresetRules.plan(file, into: presets, blocks: fresh.blocks)
            guard again.newBlocks.map(\.name) == plan.newBlocks.map(\.name) else {
                message = L("The tasks changed while you were confirming. Import again.", "Die Aufgaben haben sich währenddessen geändert. Bitte noch einmal importieren."); failed = true; return
            }
            let out = TasksFileOut(perDay: fresh.perDay, perTask: fresh.perTask, blocks: again.blocks, tasks: fresh.tasks.map(\.saved))
            guard let d = try? JSONEncoder().encode(out), let text = String(data: d, encoding: .utf8) else { return }
            await run(["tasks", "save"], stdin: text)   // reloads the status
            guard status?.blocks == again.blocks else { return }   // not saved: the message of run says why
        }
        // The presets as they are now (one may have been saved while the blocks were written), with the imported ones added.
        storePresets(PresetRules.plan(file, into: presets, blocks: status?.blocks ?? s.blocks).presets)
        message = plan.newBlocks.isEmpty
            ? L("Imported \(added) presets.", "\(added) Presets importiert.")
            : L("Imported \(added) presets and \(plan.newBlocks.count) new blocks.", "\(added) Presets und \(plan.newBlocks.count) neue Bausteine importiert.")
        failed = false
    }

    private func movePreset(_ p: TaskPreset, by step: Int) {
        var list = presets
        guard let i = list.firstIndex(where: { $0.id == p.id }), list.indices.contains(i + step) else { return }
        list.swapAt(i, i + step)
        storePresets(list)
    }

    private func storePresets(_ list: [TaskPreset]) {
        guard status != nil else { return }
        stored = list
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "taskPresets") }
    }

    /// The whole file through `deploys tasks save`, which checks it first (as Settings > Tasks does). The change is made
    /// to a fresh read, so what was added elsewhere since this window last read stays.
    private func save(_ change: ([ScheduledTask]) -> [ScheduledTask]) async {
        busy = true; defer { busy = false }
        guard await reload(), let s = status else { return }
        let file = TasksFileOut(perDay: s.perDay, perTask: s.perTask, blocks: s.blocks, tasks: change(s.tasks).map(\.saved))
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

    /// False when the tasks could not be read: then nothing is written from the old state.
    @discardableResult private func reload() async -> Bool {
        do { status = try await Tool.json(["tasks", "status", "--json"], as: TasksStatus.self, timeout: 20); readError = nil; return true }
        catch { readError = error.localizedDescription; return false }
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
    static let symbols = ["sparkles", "ladybug", "paintbrush", "checkmark.seal", "doc.text", "lock.shield", "bolt", "hammer",
                          "wrench.and.screwdriver", "chart.bar", "leaf", "flame", "star", "shippingbox"]
    @State var preset: TaskPreset
    @State private var showText = false
    let blocks: [TaskBlock]
    /// Not saved yet: there is nothing to delete.
    var isNew = false
    let done: (TaskPreset?, Bool) -> Void
    @State private var askDelete = false

    private var ok: Bool {
        !preset.name.trimmingCharacters(in: .whitespaces).isEmpty && !preset.blocks.isEmpty && PresetRules.shifted(preset.at, by: 0) != nil
    }

    var body: some View {
        Form {
            TextField(L("Name", "Name"), text: $preset.name)
            Section(L("Blocks", "Bausteine")) {
                ForEach(blocks) { b in
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(b.name, isOn: Binding(get: { preset.blocks.contains(b.id) },
                                                     set: { on in if on { preset.blocks.append(b.id) } else { preset.blocks.removeAll { $0 == b.id } } }))
                        Text(b.text).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(b.text)
                    }
                }
            }
            Section {
                DisclosureGroup(isExpanded: $showText) {
                    PromptText(text: PresetRules.promptText(preset.blocks, blocks: blocks)).frame(height: 220)
                } label: {
                    Text(L("What Claude gets (\(preset.blocks.count) blocks)", "Was Claude bekommt (\(preset.blocks.count) Bausteine)"))
                }
            }
            Picker(L("Model", "Modell"), selection: $preset.model) {
                ForEach(TasksSettings.models, id: \.self) { Text($0).tag($0) }
            }
            TextField(L("From (HH:MM)", "Ab (HH:MM)"), text: $preset.at)
            LabeledContent(L("Days", "Tage")) {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(String(NightlySettings.weekday(d).prefix(2)), isOn: Binding(
                            get: { PresetRules.days(of: preset).contains(d) },
                            set: { on in
                                var ds = Set(PresetRules.days(of: preset)); if on { ds.insert(d) } else { ds.remove(d) }
                                preset.days = ds.count == 7 || ds.isEmpty ? nil : ds.sorted()
                            }))
                            .toggleStyle(.button).controlSize(.small)
                    }
                }
                .fixedSize()
            }
            Stepper(value: Binding(get: { PresetRules.step(of: preset) }, set: { preset.step = $0 == PresetRules.step ? nil : $0 }), in: 0...240, step: 5) {
                LabeledContent(L("Minutes between repos", "Minuten zwischen Repos"), value: "\(PresetRules.step(of: preset))")
            }
            Picker(L("Symbol", "Symbol"), selection: Binding(get: { preset.symbol ?? "" }, set: { preset.symbol = $0.isEmpty ? nil : $0 })) {
                Text(L("None", "Keins")).tag("")
                ForEach(PresetEditor.symbols, id: \.self) { Label($0, systemImage: $0).labelStyle(.iconOnly).tag($0) }
            }
            Text(L("The first repo starts at this time, each next one \(PresetRules.step(of: preset)) minutes later, \(PresetRules.daysText(preset)).",
                   "Das erste Repo startet zu dieser Zeit, jedes weitere \(PresetRules.step(of: preset)) Minuten später, \(PresetRules.daysText(preset))."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .confirmationDialog(L("Delete the preset “\(preset.name)”?", "Preset „\(preset.name)“ löschen?"), isPresented: $askDelete, titleVisibility: .visible) {
            Button(L("Delete", "Löschen"), role: .destructive) { done(preset, true) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("The tasks of the repos stay as they are.", "Die Aufgaben der Repos bleiben, wie sie sind."))
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { done(nil, false) } }
            if !isNew { ToolbarItem(placement: .destructiveAction) { Button(L("Delete", "Löschen"), role: .destructive) { askDelete = true } } }
            ToolbarItem(placement: .confirmationAction) { Button(L("Save", "Speichern")) { done(preset, false) }.disabled(!ok) }
        }
    }
}

/// Before a preset is applied: every picked repo with its start time and what changes.
struct PresetApplySheet: View {
    let preset: TaskPreset
    let plan: [(repo: String, at: String)]
    let tasks: [ScheduledTask]
    let blocks: [TaskBlock]
    let done: (Bool) -> Void

    private func names(_ ids: [String]) -> String {
        let n = ids.compactMap { id in blocks.first { $0.id == id }?.name }
        return n.isEmpty ? "–" : n.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Apply “\(preset.name)” to \(plan.count) repos?", "„\(preset.name)“ auf \(plan.count) Repos anwenden?")).font(.headline)
            Text(L("Model \(preset.model) · \(PresetRules.daysText(preset)) · blocks: \(names(preset.blocks)). Their old blocks, time, days and model are replaced; what changes is orange.",
                   "Modell \(preset.model) · \(PresetRules.daysText(preset)) · Bausteine: \(names(preset.blocks)). Die bisherigen Bausteine, Zeit, Tage und Modell werden ersetzt; was sich ändert, ist orange."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        Text(L("Repo", "Repo")).bold(); Text(L("Starts", "Start")).bold(); Text(L("Before", "Vorher")).bold()
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(plan, id: \.repo) { item in
                        let old = PresetRules.task(for: item.repo, in: tasks)
                        GridRow {
                            Text(Demo.mask(item.repo))
                            Text(item.at).monospacedDigit()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(old.map { ($0.on == false ? L("off · ", "aus · ") : "") + names($0.blocks) } ?? L("no task yet", "noch keine Aufgabe"))
                                    .foregroundStyle(.secondary)
                                if let old {
                                    Text(PresetRules.oldPlan(old, like: preset))
                                        .foregroundStyle(PresetRules.replacesPlan(old, with: preset, at: item.at) ? AnyShapeStyle(Color.warningText) : AnyShapeStyle(.secondary))
                                }
                            }
                            .font(.caption).lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { done(false) }.keyboardShortcut(.cancelAction)
                Button(L("Apply", "Anwenden")) { done(true) }.keyboardShortcut(.defaultAction).disabled(plan.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560)
    }
}

/// The prompts of a preset, a block or a task: one card per block with its full text, and a copy button for all.
struct PromptPreview: View {
    let title: String
    let subtitle: String
    let ids: [String]
    let blocks: [TaskBlock]

    private var picked: [TaskBlock] { ids.compactMap { id in blocks.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Copy all", "Alles kopieren")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PresetRules.promptText(ids, blocks: blocks), forType: .string)
                }
                .disabled(picked.isEmpty)
            }
            if picked.isEmpty {
                Text(L("No prompt blocks.", "Keine Prompt-Bausteine.")).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(picked.enumerated()), id: \.element.id) { k, b in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(k + 1). \(b.name)").font(.subheadline.weight(.semibold))
                                Text(b.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                        }
                    }
                }
            }
            Text(L("Claude also gets the task, the repo, the model and the repo's rules on top.",
                   "Dazu bekommt Claude die Aufgabe, das Repo, das Modell und die Regeln des Repos."))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 520, height: min(560, CGFloat(160 + picked.reduce(0) { $0 + min(220, $1.text.count / 2 + 40) })))
    }
}

/// A read-only, selectable block of prompt text.
struct PromptText: View {
    let text: String
    var body: some View {
        ScrollView {
            Text(text.isEmpty ? L("No prompt blocks picked.", "Keine Prompt-Bausteine gewählt.") : text)
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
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
