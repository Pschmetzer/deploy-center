// Deploy Center for iPhone — The page "Waiting for your approval": the open pull requests that ask me (by name or through
// a team), each with its change class, and the filter "only my clients and teams". Only GET requests; a tap opens the pull
// request on GitHub, where the review is written. The count goes to the widget (shared/ApprovalCount.swift).

import SwiftUI
import WidgetKit

/// What the last read found.
struct ApprovalInboxState: Equatable {
    var entries: [ApprovalInbox.Entry] = []
    var at: Date?
    var loading = false
    /// No GitHub token: nothing can be asked.
    var noToken = false
    /// Why the list may be incomplete; empty when everything was read.
    var problems: [String] = []
}

extension PhoneStore {
    static let approvalsOnlyMineKey = "approvalsOnlyMine"
    static let approvalsMyClientsKey = "approvalsMyClients"

    /// The waiting pull requests with the login's teams, over the repositories of the listed projects. <files>: also the
    /// change class of each (one more request per pull request); the widget's count needs none.
    func readInbox(files: Bool) async -> ApprovalInboxState {
        var out = ApprovalInboxState()
        let token = token(.github) ?? ""
        guard !token.isEmpty else { out.noToken = true; return out }
        let gh = GitHub(token: token)
        func offlineText() -> String { L("This iPhone is offline.", "Dieses iPhone ist offline.") }
        if offline { out.problems = [offlineText()]; return out }
        let (me, why) = await ApprovalFetch.me(gh)
        guard let me else {
            out.problems = [L("GitHub did not say who you are (\(why.map(ApprovalFetch.why) ?? "?")).",
                              "GitHub hat nicht gesagt, wer du bist (\(why.map(ApprovalFetch.why) ?? "?")).")]
            return out
        }
        var teams: [String] = []
        if case .ok(let any) = await gh.userTeams(), let t = ApprovalInbox.teams(any) { teams = t }
        else {
            out.problems.append(L("Your teams could not be read (the token needs read:org), so only requests by name show.",
                                  "Deine Teams konnten nicht gelesen werden (der Token braucht read:org), deshalb erscheinen nur Anfragen an dich persönlich."))
        }
        let byRepo = Dictionary(grouping: projects.filter { !$0.foreignRepo && $0.repo != nil }, by: { $0.repo!.lowercased() })
        // Without a list of projects nothing was asked: never a "0".
        if byRepo.isEmpty && loadedAt == nil {
            out.problems.append(L("The projects are not loaded yet.", "Die Projekte sind noch nicht geladen."))
            return out
        }
        var pulls: [Approvals.PullRequest] = []
        var asked = 0, unread = 0
        for (_, list) in byRepo.sorted(by: { $0.key < $1.key }) {
            guard let repo = list.first?.repo, ManagedConfig.current.repoAllowed(repo) else { continue }
            asked += 1
            if case .ok(let any) = await gh.openPullRequests(repo: repo), let p = ApprovalInbox.pulls(any, repo: repo) { pulls += p }
            else { unread += 1 }
        }
        if unread > 0 {
            out.problems.append(L("Repositories that could not be read: \(unread).", "Nicht lesbare Repositorys: \(unread)."))
        }
        let labels = Tenants.labels()
        // The team file of each repository once, for its own "changeClasses" limits.
        var teamFiles: [String: Data?] = [:]
        var unreadRules = false
        for w in Approvals.waitingFor(me, myTeams: teams, in: pulls) {
            let own = byRepo[w.pull.repo.lowercased()] ?? []
            var changed: [ApprovalInbox.File]? = nil
            if files, case .ok(let any) = await gh.pullFiles(repo: w.pull.repo, number: w.pull.number) { changed = ApprovalInbox.files(any) }
            var limits: ChangeClass.Thresholds? = nil
            if files {
                let key = w.pull.repo.lowercased()
                if teamFiles[key] == nil {
                    do { teamFiles[key] = .some(try await gh.teamFile(repo: ManagedConfig.current.teamFileRepo ?? w.pull.repo)) }
                    catch { teamFiles[key] = .some(nil); unreadRules = true }
                }
                if let data = teamFiles[key] ?? nil {
                    limits = .strictest(own.map { ChangeClass.Thresholds.read(data, project: $0.name) })
                    if own.isEmpty { limits = .read(data, project: "") }
                }
            }
            out.entries.append(.init(waiting: w, changeClass: ApprovalInbox.changeClass(title: w.pull.title, files: changed, thresholds: limits),
                                     projects: own.map(\.shownName),
                                     clients: Array(Set(own.compactMap { client($0, labels: labels) })).sorted()))
        }
        if unreadRules {
            out.problems.append(L("A team file could not be read: its change classes use the default limits.",
                                  "Eine Team-Datei war nicht lesbar: ihre Change-Klassen nutzen die Standardgrenzen."))
        }
        // Not one repository answered: nothing is known.
        if asked == 0 || unread < asked { out.at = Date() }
        return out
    }

    /// The page's read. The demo shows made-up requests and asks nothing.
    func loadApprovals() async {
        guard !inbox.loading else { return }
        inbox.loading = true
        let new = demo ? demoInbox() : await readInbox(files: true)
        inbox = new
        publishApprovalCount(new)
    }

    /// A read that missed something is marked, so the widget says "at least"; a read that got nothing changes nothing.
    private func publishApprovalCount(_ s: ApprovalInboxState) {
        if s.noToken { setApprovalCount(nil) }
        else if let at = s.at { setApprovalCount(ApprovalCount(count: s.entries.count, at: at, demo: demo, partial: !s.problems.isEmpty)) }
    }

    private func setApprovalCount(_ value: ApprovalCount?) {
        let old = ApprovalCount.read()
        guard old != value else { return }
        ApprovalCount.write(value)
        WidgetCenter.shared.reloadTimelines(ofKind: ApprovalCount.widgetKind)
    }

    /// After a load of the list (and the background refresh): the widget's number, read only while the widget is on a
    /// Home Screen, at most every 15 minutes.
    func refreshApprovalCount() async {
        if demo { publishApprovalCount(demoInbox()); return }
        guard token(.github) != nil else { setApprovalCount(nil); return }
        if let old = ApprovalCount.read(), !old.demo, Date().timeIntervalSince(old.at) < 15 * 60 { return }
        guard !offline, RateGate.until == nil, await Self.hasApprovalWidget() else { return }
        publishApprovalCount(await readInbox(files: false))
    }

    nonisolated private static func hasApprovalWidget() async -> Bool {
        await withCheckedContinuation { c in
            WidgetCenter.shared.getCurrentConfigurations { r in
                c.resume(returning: ((try? r.get()) ?? []).contains { $0.kind == ApprovalCount.widgetKind })
            }
        }
    }

    private func demoInbox() -> ApprovalInboxState {
        let now = Date(), iso = ISO8601DateFormatter()
        func entry(_ name: String, _ number: Int, _ title: String, _ why: Approvals.Why, hours: Double, _ cls: ChangeClass, client: String) -> ApprovalInbox.Entry {
            let p = Approvals.PullRequest(repo: "example/\(name.lowercased())", number: number, title: title, author: "dev-two",
                                          createdAt: iso.string(from: now.addingTimeInterval(-hours * 3600)))
            let own = projects.first { $0.repo == p.repo }
            return .init(waiting: .init(pull: p, why: why), changeClass: cls, projects: [own?.shownName ?? name],
                         clients: [own.flatMap { self.client($0, labels: Tenants.labels()) } ?? client])
        }
        return ApprovalInboxState(entries: [
            entry("Harbor", 41, "New pricing page with a database migration for the plans", .team("example/web"), hours: 50, .normal, client: "North"),
            entry("Cedar", 12, "Hotfix: the worker image fails to start", .named, hours: 3, .emergency, client: "South"),
            entry("Atlas", 88, "Bump dependencies", .named, hours: 1, .standard, client: "North"),
        ], at: now)
    }
}

extension ChangeClass {
    /// A shape of its own, so the class is told apart without colour.
    var symbol: String {
        switch self {
        case .emergency: "exclamationmark.octagon.fill"
        case .normal: "eye.fill"
        case .standard: "checkmark.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .emergency: .errorText
        case .normal: .warningText
        case .standard: .secondary
        }
    }
}

struct ApprovalInboxView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PhoneStore.approvalsOnlyMineKey) private var onlyMine = false
    /// The picked clients, one per line.
    @AppStorage(PhoneStore.approvalsMyClientsKey) private var myClientLines = ""

    private var myClients: [String] { myClientLines.split(separator: "\n").map(String.init) }
    private var state: ApprovalInboxState { store.inbox }
    private var shown: [ApprovalInbox.Entry] {
        ApprovalInbox.sorted(ApprovalInbox.filtered(state.entries, onlyMine: onlyMine, clients: myClients), now: state.at ?? Date())
    }
    private var knownClients: [String] {
        let labels = Tenants.labels()
        return Array(Set(store.projects.compactMap { store.client($0, labels: labels) } + state.entries.flatMap(\.clients) + myClients)).sorted()
    }

    var body: some View {
        List {
            if !state.noToken && (!state.entries.isEmpty || onlyMine) { filter }
            ForEach(state.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
            }
            ForEach(shown) { row($0) }
            if !shown.isEmpty {
                Text(L("A tap opens the pull request on GitHub: you approve there.", "Ein Tipp öffnet den Pull Request auf GitHub: Freigegeben wird dort."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .overlay { emptyState }
        .navigationTitle(L("Approvals", "Freigaben"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                Button { Task { await store.loadApprovals() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel(L("Reload", "Neu laden"))
                    .keyboardShortcut("r")
                    .disabled(state.loading)
            }
        }
        .refreshable { await store.loadApprovals() }
        .task { await store.loadApprovals() }
    }

    @ViewBuilder private var filter: some View {
        Toggle(L("Only my clients and teams", "Nur meine Kunden und Teams"), isOn: $onlyMine)
        if !knownClients.isEmpty {
            Menu {
                ForEach(knownClients, id: \.self) { c in
                    Toggle(c, isOn: Binding(get: { myClients.contains(c) }, set: { on in
                        myClientLines = (on ? myClients + [c] : myClients.filter { $0 != c }).joined(separator: "\n")
                    }))
                }
            } label: {
                Label(myClients.isEmpty ? L("Pick my clients", "Meine Kunden wählen")
                                        : L("My clients: \(myClients.joined(separator: ", "))", "Meine Kunden: \(myClients.joined(separator: ", "))"),
                      systemImage: "building.2")
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if state.loading && state.entries.isEmpty {
            ProgressView(L("Asking GitHub …", "Frage GitHub …"))
        } else if state.noToken {
            ContentUnavailableView(L("No GitHub token", "Kein GitHub-Token"), systemImage: "key",
                                   description: Text(L("Add one in Settings to see who asks for your approval.",
                                                       "Trag in den Einstellungen einen ein, um zu sehen, wer auf deine Freigabe wartet.")))
        } else if shown.isEmpty && state.at != nil && !state.entries.isEmpty {
            ContentUnavailableView {
                Label(L("Nothing from your clients or teams", "Nichts von deinen Kunden oder Teams"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(L("Others waiting for you: \(state.entries.count).", "Weitere, die auf dich warten: \(state.entries.count)."))
            } actions: {
                Button(L("Show all", "Alle zeigen")) { onlyMine = false }
            }
        } else if shown.isEmpty && state.at != nil {
            ContentUnavailableView(state.problems.isEmpty ? L("Nothing waits for you", "Nichts wartet auf dich") : L("Nothing found", "Nichts gefunden"),
                                   systemImage: "checkmark.seal",
                                   description: Text(L("Open pull requests of your projects that ask you or your team show here.",
                                                       "Hier erscheinen offene Pull Requests deiner Projekte, die dich oder dein Team anfragen.")))
        } else if state.entries.isEmpty && state.at == nil && !state.loading && !state.problems.isEmpty {
            ContentUnavailableView {
                Label(L("Not read", "Nicht gelesen"), systemImage: "wifi.exclamationmark")
            } actions: {
                Button(L("Try again", "Erneut versuchen")) { Task { await store.loadApprovals() } }
            }
        }
    }

    @ViewBuilder private func row(_ e: ApprovalInbox.Entry) -> some View {
        if let u = e.waiting.pull.url.flatMap(URL.init(string:)) {
            Link(destination: u) { content(e) }.tint(.primary)
                .accessibilityHint(L("Opens the pull request on GitHub", "Öffnet den Pull Request auf GitHub"))
        } else {
            content(e)
        }
    }

    private func content(_ e: ApprovalInbox.Entry) -> some View {
        let p = e.waiting.pull
        // Hidden names: the project's stand-in and the number only; a title or a repository would name it.
        let hidden = NameMask.on
        return VStack(alignment: .leading, spacing: 4) {
            Label(e.changeClass.label, systemImage: e.changeClass.symbol)
                .font(.caption.weight(.semibold)).foregroundStyle(e.changeClass.tint)
            Text(hidden ? "\(e.projects.joined(separator: ", ")) #\(p.number)" : (LogMask.mask(p.title) ?? "#\(p.number)"))
                .font(.body)
            Text(hidden ? p.author : "\(p.repo) #\(p.number) · \(p.author)").font(.footnote).foregroundStyle(.secondary)
            Text(detail(e)).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Asks you · 3 h ago · North"
    private func detail(_ e: ApprovalInbox.Entry) -> String {
        var parts: [String] = []
        switch e.waiting.why {
        case .named: parts.append(L("Asks you", "Fragt dich"))
        case .team(let t): parts.append(L("Asks your team \(t)", "Fragt dein Team \(t)"))
        }
        if let d = Approvals.date(e.waiting.pull.createdAt) {
            parts.append(TeamDaily.when(d, now: Date(), team: nil, german: appLanguage == "de", locale: appLocale))
        }
        parts += e.clients
        return parts.joined(separator: " · ")
    }
}
