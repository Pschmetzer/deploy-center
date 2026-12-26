// Deploy Center — "I have 10 minutes": one card, one action, then the next one (shared/TenMinutes.swift ranks them).
// Cards come from the open questions of your sessions, the failing builds, your list (`deploys todo`) and the projects
// that wait for your click. A deploy asks the same question as everywhere; nothing is sent or started by itself.

import SwiftUI

struct TenMinutesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var cards: [TenCard] = []
    @State private var done: Set<String> = []
    @State private var loading = true
    @State private var unread: [String] = []
    @State private var answer = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var asking: Item?
    @State private var confirmed = false

    private struct Questions: Decodable {
        struct Question: Decodable { let id: String; let title: String; let text: String; let waitingMin: Double? }
        let questions: [Question]
    }
    private struct Failing: Decodable {
        struct Project: Decodable { let name: String; let detail: String?; let sinceHours: Double? }
        let projects: [Project]
    }

    private var left: [TenCard] { TenCard.ranked(cards, done: done) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let c = left.first {
                Text(L("\(left.count) left", "Noch \(left.count)")).font(.caption).foregroundStyle(.secondary)
                card(c)
            } else if loading {
                ProgressView().accessibilityLabel(L("Loading", "Lädt"))
            } else {
                Text(L("Nothing more to do.", "Nichts mehr zu tun.")).font(.title2.bold())
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if !unread.isEmpty {
                Text(L("Could not be read: ", "Nicht lesbar: ") + unread.joined(separator: ", ")).font(.caption).foregroundStyle(Color.warningText)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(Color.warningText) }
        }
        .padding(24).frame(width: 520, alignment: .leading)
        .task { await load() }
        .sheet(item: $asking, onDismiss: {
            // Only after the question's own "Go live".
            guard confirmed else { return }
            confirmed = false
            if let c = left.first, let i = item(c.key) {
                Store.current?.deployOne(i, preview: false); next(c)
                openWindow(id: "main")   // the row there says how it goes
            }
        }) { i in
            if let store = Store.current {
                DeployConfirmSheet(items: [i], platforms: true, costNote: store.costNote(for:), marks: store.confirmMarks,
                                   onDeploy: { confirmed = true }, atHead: true, onLater: { store.deployLater($0) }, critical: { store.isCritical($0) })
            }
        }
    }

    private func item(_ key: String) -> Item? { Store.current?.allItems.first { Store.key($0) == key } }
    private func next(_ c: TenCard) { done.insert(c.id); answer = ""; problem = nil }

    @ViewBuilder private func card(_ c: TenCard) -> some View {
        Text(Self.heading(c.kind)).font(.caption.bold()).foregroundStyle(.secondary)
        Text(Demo.mask(c.title)).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
        if !c.detail.isEmpty, !Demo.on { Text(c.detail).textSelection(.enabled).lineLimit(12).fixedSize(horizontal: false, vertical: true) }
        if c.kind == .question {
            TextField(L("Your answer", "Deine Antwort"), text: $answer, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
        }
        HStack {
            action(c)
            Spacer()
            Button(L("Next", "Weiter")) { next(c) }
        }
    }

    @ViewBuilder private func action(_ c: TenCard) -> some View {
        let url = c.url.flatMap(URL.init(string:)).flatMap { SafeLink.ok($0) ? $0 : nil }
        switch c.kind {
        case .question:
            Button(L("Send answer", "Antwort senden")) { send(c) }
                .buttonStyle(.borderedProminent).disabled(busy || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        case .deploy:
            Button(L("Review and go live …", "Ansehen und live schalten …")) { asking = item(c.key) }
                .buttonStyle(.borderedProminent).disabled(Store.current?.observer != false || item(c.key) == nil)
        case .broken, .review, .todo:
            if let url {
                Button(c.kind == .review ? L("View the pull request", "Pull Request ansehen") : L("Open", "Öffnen")) { SafeLink.open(url); next(c) }
                    .buttonStyle(.borderedProminent)
            } else if c.kind == .broken {
                Button(L("Copy the log command", "Log-Befehl kopieren")) { Pasteboard.copy("deploys logs \(c.title)"); next(c) }.buttonStyle(.borderedProminent)
            } else {
                Button(L("Tick off", "Abhaken")) { Task { await TodoStore.shared.run(["tick", c.key]); next(c) } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private static func heading(_ k: TenCard.Kind) -> String {
        switch k {
        case .question: L("A session asks you", "Eine Sitzung fragt dich")
        case .broken: L("A build is red", "Ein Build ist rot")
        case .todo: L("On your list", "Auf deiner Liste")
        case .review: L("Waits for your review", "Wartet auf dein Review")
        case .deploy: L("Waits to go live", "Wartet aufs Live-Schalten")
        }
    }

    /// The answer is kept for the session and put on the clipboard (`deploys questions --answer`).
    private func send(_ c: TenCard) {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // It goes on the command line: a key never does.
        guard !SessionControlText.looksSecret(text) else {
            problem = L("This looks like a key or password; type it in the session itself.", "Das sieht nach Schlüssel oder Passwort aus; gib es in der Sitzung selbst ein."); return
        }
        busy = true
        Task {
            do { _ = try await Tool.run(["questions", "--answer", c.key, text, "--yes"], timeout: 60); next(c) }
            catch { problem = LogTools.maskSecrets(error.localizedDescription) }
            busy = false
        }
    }

    private func load() async {
        loading = true
        var out: [TenCard] = [], missed: [String] = []
        if let q = try? await Tool.json(["questions", "--json"], as: Questions.self, timeout: 60) {
            out += q.questions.map { TenCard(kind: .question, key: $0.id, title: $0.title, detail: $0.text, waited: $0.waitingMin ?? 0) }
        } else { missed.append(L("questions", "Fragen")) }
        cards = out
        if let f = try? await Tool.json(["failing", "--json"], as: Failing.self, timeout: 120) {
            out += f.projects.map { p in
                TenCard(kind: .broken, key: p.name, title: p.name, detail: p.detail ?? "",
                        url: Store.current?.allItems.first { $0.name == p.name }?.link, waited: p.sinceHours ?? 0)
            }
        } else { missed.append(L("failing builds", "rote Builds")) }
        await TodoStore.shared.load()
        if let list = TodoStore.shared.list {
            out += list.items.filter { $0.done == nil }.map { t in
                TenCard(kind: t.kind == "review" ? .review : .todo, key: t.id, title: t.text, detail: t.note ?? "", url: t.url,
                        waited: Date().timeIntervalSince1970 - t.at)
            }
        } else if !Demo.on { missed.append(L("your list", "deine Liste")) }
        if let store = Store.current {
            out += store.allItems.filter { store.isWaiting($0) && $0.deployable && !$0.state.isActive }.map { i in
                TenCard(kind: .deploy, key: Store.key(i), title: i.name, detail: Row.waitingText(i),
                        waited: i.headAt.map { Date().timeIntervalSince($0) } ?? 0)
            }
        } else { missed.append(L("projects", "Projekte")) }
        cards = out; unread = missed; loading = false
    }
}
