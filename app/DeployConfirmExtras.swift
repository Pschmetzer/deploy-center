// Deploy Center — What the deploy question shows below its message (folded): the pull requests each project takes
// live, and the person's own "before deploying" list per project. Ticks there are only a help to remember: they
// never hold "Go live" back. "Tonight at 18:00" plans the deploy with `deploys deploy-at`.

import SwiftUI

/// The next run of "tonight": today while it is still before the hour, else tomorrow (as `deploy-at` reads HH:MM).
enum DeployLater {
    static let hour = 18
    static func next(now: Date = Date(), calendar: Calendar = .current) -> (time: String, tomorrow: Bool) {
        (String(format: "%02d:00", hour), calendar.component(.hour, from: now) >= hour)
    }
    /// `deploy-at`, held to the commit on screen: a branch that moved since is refused, not planned.
    static func arguments(_ project: String, time: String, seen: String?) -> [String] {
        let pin = seen.flatMap { $0.range(of: "^[0-9a-fA-F]{7,40}$", options: .regularExpression) == nil ? nil : ["--sha", $0] }
        return ["deploy-at", project, time, "--yes"] + (pin ?? [])
    }
}

extension Store {
    /// One `deploy-at` per project; the script pins the commit it sees now and starts nothing before the time.
    func deployLater(_ list: [Item]) { planDeploy(list, time: DeployLater.next().time) }

    /// `time`: "18:00" or "2026-12-24 18:00". `done` runs after the script has answered for every project.
    func planDeploy(_ list: [Item], time: String, done: (() -> Void)? = nil) {
        let items = list.filter(\.deployable)
        guard !observer, !items.isEmpty else { return }
        Task {
            // The sheet is closing: a typed-name question must not be lost behind it.
            try? await Task.sleep(nanoseconds: 500_000_000)
            // Planned deploys go live like started ones: the same owner check, then migrations and names.
            guard await OwnerCheck.confirmLive(items.count, critical: items.contains(where: isCritical)), confirmLater(items) else { return }
            var planned: [String] = [], failed: [String] = []
            for (n, i) in items.enumerated() {
                if items.count > 1 { show(Toast(text: L("Planning \(n + 1) of \(items.count) …", "Plane \(n + 1) von \(items.count) …"), ok: true)) }
                guard Self.safeArg(i.name) else { failed.append(Demo.mask(i.name)); continue }
                do { _ = try await Tool.run(DeployLater.arguments("\(i.platform.cli):\(i.name)", time: time, seen: i.headSha), timeout: 120); planned.append(Demo.mask(i.name)) }
                catch { failed.append(Demo.mask(i.name) + ": " + Tool.shorten(error.localizedDescription)) }
            }
            if failed.isEmpty {
                show(Toast(text: L("Planned for \(time): \(planned.joined(separator: ", "))", "Geplant für \(time): \(planned.joined(separator: ", "))"), ok: true))
            } else {
                show(Toast(text: L("Not planned: \(failed.joined(separator: "; "))", "Nicht geplant: \(failed.joined(separator: "; "))"), ok: false))
            }
            done?()
        }
    }
}

/// The person's own reminders per project, kept on this Mac.
enum DeployReminders {
    static let key = "deployReminders"
    /// The reminders that count for every project.
    static let everyProject = "*"
    static func all(_ d: UserDefaults = .standard) -> [String: [String]] { (d.dictionary(forKey: key) as? [String: [String]]) ?? [:] }
    static func add(_ text: String, to project: String, defaults d: UserDefaults = .standard) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var m = all(d)
        guard !t.isEmpty, !(m[project] ?? []).contains(t) else { return }
        m[project, default: []].append(t); d.set(m, forKey: key)
    }
    static func remove(_ text: String, from project: String, defaults d: UserDefaults = .standard) {
        var m = all(d)
        m[project]?.removeAll { $0 == text }
        if m[project]?.isEmpty == true { m[project] = nil }
        d.set(m, forKey: key)
    }
}

/// `deploys autofix main status --json`: what the preview builds of main say.
struct MainWatch: Decodable {
    struct Project: Decodable { var redSince: String?; var green: String?; var since: Double? }
    let on: Bool
    let projects: [String: Project]
}

/// Under the deploy question: main of a project is red. Says since when and offers the last commit that built;
/// it never deploys by itself and "Go live" stays as it is.
struct MainRedNote: View {
    let items: [Item]
    var onLastGreen: ((Item, String) -> Void)? = nil
    @State private var watched: [String: MainWatch.Project] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items.filter { $0.platform == .vercel && watched[$0.name]?.redSince != nil }, id: \.id) { i in
                if let p = watched[i.name] { row(i, p) }
            }
        }
        .task {
            guard let w = try? await Tool.json(["autofix", "main", "status", "--json"], as: MainWatch.self, timeout: 20), w.on else { return }
            watched = w.projects
        }
    }

    @ViewBuilder private func row(_ i: Item, _ p: MainWatch.Project) -> some View {
        let when = p.since.map { uiDate(Date(timeIntervalSince1970: $0), date: .abbreviated, time: .shortened) } ?? String((p.redSince ?? "").prefix(7))
        Label(L("\(Demo.mask(i.name)): main red since \(when)", "\(Demo.mask(i.name)): main ist rot seit \(when)"), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red).font(.callout)
        if let green = p.green, let onLastGreen {
            let short = String(green.prefix(7))
            if let live = i.lastSha, !live.isEmpty, green.hasPrefix(live) || live.hasPrefix(green) {
                Text(L("The last green commit \(short) is already live.", "Der letzte grüne Commit \(short) ist schon live."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button(L("Go live with the last green \(short) instead", "Stattdessen den letzten grünen Stand \(short) live schalten")) { onLastGreen(i, green) }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }
}

struct ConfirmExtras: View {
    let items: [Item]
    let atHead: Bool
    @State private var showPRs = false
    @State private var showList = false
    @State private var reminders = DeployReminders.all()
    @State private var ticked: Set<String> = []
    @State private var newText = ""
    @State private var target = ""

    private var withPRs: [Item] { atHead ? items.filter { !($0.pendingList ?? []).isEmpty } : [] }
    private var shared: [String] { reminders[DeployReminders.everyProject] ?? [] }
    private var open: Int { shared.count + items.reduce(0) { $0 + (reminders[Store.key($1)]?.count ?? 0) } }
    private func title(_ s: String) -> String { Demo.on ? Demo.scrub(s, items: items) : s }
    private var chosen: Item? { items.first { Store.key($0) == target } ?? items.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !withPRs.isEmpty {
                DisclosureGroup(L("Pull requests", "Pull Requests"), isExpanded: $showPRs) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(withPRs, id: \.id) { i in
                                Text(Demo.mask(i.name)).font(.caption.weight(.semibold))
                                ForEach(i.pendingList ?? []) { p in Text(GitHost.prLabel(i.repo, p.n) + " " + title(p.title)).font(.caption).lineLimit(1) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                }
            }
            if !items.isEmpty {
                DisclosureGroup(open > 0 ? L("Before deploying (\(open))", "Vor dem Deploy (\(open))") : L("Before deploying", "Vor dem Deploy"), isExpanded: $showList) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(shared, id: \.self) { r in
                            reminderRow(r, project: DeployReminders.everyProject, label: L("All projects", "Alle Projekte"))
                        }
                        ForEach(items, id: \.id) { i in
                            ForEach(reminders[Store.key(i)] ?? [], id: \.self) { r in
                                reminderRow(r, project: Store.key(i), label: Demo.mask(i.name))
                            }
                        }
                        HStack {
                            Picker(L("Project", "Projekt"), selection: Binding(get: { targetKey }, set: { target = $0 })) {
                                ForEach(items, id: \.id) { Text(Demo.mask($0.name)).tag(Store.key($0)) }
                                Text(L("All projects", "Alle Projekte")).tag(DeployReminders.everyProject)
                            }
                            .labelsHidden().frame(maxWidth: 130)
                            TextField(L("e.g. run the migration first", "z. B. erst die Migration ausführen"), text: $newText)
                                .onSubmit(add)
                            Button(L("Add", "Hinzufügen"), action: add).disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .font(.caption)
                }
                .onAppear { if open > 0 { showList = true } }
            }
        }
        .font(.callout)
    }

    private var targetKey: String { target == DeployReminders.everyProject ? target : (chosen.map(Store.key) ?? "") }

    private func reminderRow(_ r: String, project: String, label: String) -> some View {
        let id = project + "\n" + r
        return HStack {
            Toggle(isOn: Binding(get: { ticked.contains(id) }, set: { if $0 { ticked.insert(id) } else { ticked.remove(id) } })) {
                Text(label + ": " + title(r))
            }
            .toggleStyle(.checkbox)
            Spacer()
            Button { DeployReminders.remove(r, from: project); reminders = DeployReminders.all() } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).accessibilityLabel(L("Delete this reminder", "Diese Erinnerung löschen"))
        }
    }

    private func add() {
        let key = targetKey
        guard !key.isEmpty else { return }
        DeployReminders.add(newText, to: key); newText = ""; reminders = DeployReminders.all()
    }
}
