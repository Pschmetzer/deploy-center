// Deploy Center — the person's own "before you deploy" points (checklists.json, `deploys checklist`) as tick
// boxes in the confirmation sheet, added and removed there too, so the app and the CLI keep one list.
// A reminder, never a gate: no tick is asked for and Deploy stays enabled.

import SwiftUI

/// `deploys checklist <project> --json`. `n`: the number `deploys checklist remove` takes.
struct ChecklistReport: Decodable, Equatable {
    struct Point: Decodable, Equatable { let scope: String; var n: Int? = nil; let text: String }
    let project: String
    let points: [Point]
}

/// Reminders that earlier versions kept in the app's settings only, by row key (`Store.key`). They move into
/// checklists.json; one the CLI does not take (a name with a space, observer mode) stays here and stays listed.
enum DeployReminders {
    static let key = "deployReminders"
    /// The reminders that count for every project.
    static let everyProject = "*"
    static func all(_ d: UserDefaults = .standard) -> [String: [String]] { (d.dictionary(forKey: key) as? [String: [String]]) ?? [:] }
    static func remove(_ text: String, from project: String, defaults d: UserDefaults = .standard) {
        var m = all(d)
        m[project]?.removeAll { $0 == text }
        if m[project]?.isEmpty == true { m[project] = nil }
        d.set(m, forKey: key)
    }
}

/// Pure: the rows of the sheet. A point for every project is shown once, not once per project.
enum DeployChecklistRows {
    struct Row: Equatable, Identifiable {
        let id: String; let project: String?; let text: String
        var n: Int? = nil
        /// Set for a reminder that is not in checklists.json yet: its key in `DeployReminders`.
        var appKey: String? = nil
    }

    /// `old` and `names` (row key to project name): the app's own reminders of these projects, after the file's points.
    static func rows(_ reports: [ChecklistReport], old: [String: [String]] = [:], names: [String: String] = [:]) -> [Row] {
        var seen = Set<String>(), shared: [Row] = [], own: [Row] = []
        func add(_ row: Row) {
            guard seen.insert(row.id).inserted else { return }
            if row.project == nil { shared.append(row) } else { own.append(row) }
        }
        for r in reports {
            for p in r.points {
                let every = p.scope == "*"
                add(Row(id: (every ? "*" : p.scope) + "\n" + p.text, project: every ? nil : p.scope, text: p.text, n: p.n))
            }
        }
        for (key, texts) in old.sorted(by: { $0.key < $1.key }) {
            let every = key == DeployReminders.everyProject
            guard let name = every ? "*" : names[key] else { continue }
            for t in texts { add(Row(id: name + "\n" + t, project: every ? nil : name, text: t, appKey: key)) }
        }
        return shared + own
    }

    struct Move: Equatable { let key: String; let project: String; let text: String; let there: Bool }

    /// Which app reminders go into the file now; `there`: the file has the point already. A project whose list
    /// could not be read waits, so nothing is added twice.
    static func moves(_ old: [String: [String]], names: [String: String], reports: [String: ChecklistReport]) -> [Move] {
        old.sorted { $0.key < $1.key }.flatMap { key, texts -> [Move] in
            let every = key == DeployReminders.everyProject
            guard let name = every ? "*" : names[key], let report = every ? reports.values.first : reports[name] else { return [] }
            return texts.map { t in
                Move(key: key, project: name, text: t, there: report.points.contains { $0.scope == name && $0.text == t })
            }
        }
    }
}

struct DeployChecklist: View {
    let items: [Item]
    @State private var reports: [String: ChecklistReport] = [:]
    @State private var old = DeployReminders.all()
    @State private var ticked: Set<String> = []
    @State private var open = false
    @State private var newText = ""
    @State private var target = ""
    @State private var failed: String?
    @State private var busy = false

    /// Names the script would read as an option are left out.
    private var names: [String] { Array(Set(items.map(\.name))).filter { Store.safeArg($0) }.sorted() }
    private var byKey: [String: String] { Dictionary(items.map { (Store.key($0), $0.name) }, uniquingKeysWith: { a, _ in a }) }
    private var targetName: String { target == "*" || names.contains(target) ? target : (names.first ?? "*") }

    var body: some View {
        let rows = DeployChecklistRows.rows(names.compactMap { reports[$0] }, old: old, names: byKey)
        VStack(alignment: .leading, spacing: 4) {
            // The points name things freely: nothing of them is shown in demo mode.
            if !Demo.on, !items.isEmpty {
                DisclosureGroup(rows.isEmpty ? L("Before deploying", "Vor dem Deploy") : L("Before deploying (\(rows.count))", "Vor dem Deploy (\(rows.count))"), isExpanded: $open) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !rows.isEmpty {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 4) { ForEach(rows) { row($0) } }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 120)
                        }
                        HStack {
                            Picker(L("Project", "Projekt"), selection: Binding(get: { targetName }, set: { target = $0 })) {
                                ForEach(names, id: \.self) { Text($0).tag($0) }
                                Text(L("All projects", "Alle Projekte")).tag("*")
                            }
                            .labelsHidden().frame(maxWidth: 130)
                            TextField(L("e.g. run the migration first", "z. B. erst die Migration ausführen"), text: $newText)
                                .onSubmit(add)
                            Button(L("Add", "Hinzufügen"), action: add).disabled(busy || newText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if let failed { Text(failed).foregroundStyle(Color.warningText).textSelection(.enabled) }
                        Text(L("Your checklist, also in deploys checklist. A reminder: Deploy does not wait for it.",
                               "Deine Checkliste, auch in deploys checklist. Eine Erinnerung: Deploy wartet nicht darauf."))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
                .font(.callout)
            }
        }
        .task(id: names) {
            guard !Demo.on else { return }
            await load()
            await move()
            if !DeployChecklistRows.rows(names.compactMap { reports[$0] }, old: old, names: byKey).isEmpty { open = true }
        }
    }

    private func row(_ r: DeployChecklistRows.Row) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { ticked.contains(r.id) }, set: { if $0 { ticked.insert(r.id) } else { ticked.remove(r.id) } })) {
                Text((r.project.map { $0 + ": " } ?? "") + r.text).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox)
            Spacer()
            Button { remove(r) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).disabled(busy).accessibilityLabel(L("Delete this reminder", "Diese Erinnerung löschen"))
        }
    }

    private func load() async {
        for n in names {
            if let r = try? await Tool.json(["checklist", n, "--json"], as: ChecklistReport.self, timeout: 30) { reports[n] = r }
        }
    }

    /// Once per reminder: after this it lives in checklists.json only.
    private func move() async {
        var added = false
        for m in DeployChecklistRows.moves(old, names: byKey, reports: reports) {
            if !m.there {
                guard (try? await Tool.run(["checklist", "add", m.project, m.text], timeout: 30)) != nil else { continue }
                added = true
            }
            DeployReminders.remove(m.text, from: m.key)
        }
        if added { await load() }
        old = DeployReminders.all()
    }

    private func add() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines), project = targetName
        guard !text.isEmpty, !busy else { return }
        change(["checklist", "add", project, text]) { newText = "" }
    }

    private func remove(_ r: DeployChecklistRows.Row) {
        if let key = r.appKey { DeployReminders.remove(r.text, from: key); old = DeployReminders.all(); return }
        guard let n = r.n, !busy else { return }
        change(["checklist", "remove", r.project ?? "*", "\(n)"]) {}
    }

    /// The numbers move with every change: the lists are read again before the next one.
    private func change(_ args: [String], done: @escaping () -> Void) {
        busy = true; failed = nil
        Task {
            do { _ = try await Tool.run(args, timeout: 30); done() }
            catch { failed = Tool.shorten(error.localizedDescription) }
            await load()
            busy = false
        }
    }
}
