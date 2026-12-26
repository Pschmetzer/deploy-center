// Deploy Center — "Your list": everything that waits for a person, to tick off (deploys todo, lib/x-todo.sh). A chip in the
// main window says how many are open.

import SwiftUI

struct TodoList: Decodable {
    struct Item: Decodable, Identifiable {
        let id: String
        let kind: String
        let text: String
        let project: String?
        let url: String?
        let note: String?
        /// The way there, one step each, and values to copy (`--step`, `--copy`; never a secret).
        struct Copy: Decodable { let label: String; let value: String }
        let steps: [String]?
        let copy: [Copy]?
        /// What waits for this point (`--blocks`); the CLI sorts the most blocking first.
        let blocks: [String]?
        let at: Double
        let done: Double?
        /// What Auto Claude made of it: running, solved, needs_you, failed.
        struct Claude: Decodable { let status: String; let note: String? }
        let claude: Claude?
    }
    struct Auto: Decodable { let on: Bool; let running: Bool }
    let auto: Auto?
    let refreshed: Double?
    let open: Int
    let items: [Item]
}

@MainActor final class TodoStore: ObservableObject {
    static let shared = TodoStore()
    @Published private(set) var list: TodoList?
    @Published private(set) var busy = false
    @Published var error: String?
    /// Ticked-off points too: only the window needs them, but the file is small.
    func load() async {
        guard !Demo.on else { return }
        do { list = try await Tool.json(["todo", "list", "--all", "--json"], as: TodoList.self, timeout: 20, background: true); error = nil }
        catch { self.error = LogTools.maskSecrets(error.localizedDescription) }
    }

    func run(_ args: [String], timeout: Double = 30) async {
        busy = true; defer { busy = false }
        var problem: String?
        do { _ = try await Tool.run(["todo"] + args, timeout: timeout) } catch { problem = LogTools.maskSecrets(error.localizedDescription) }
        await load()
        if let problem { error = problem }
    }

    /// The main window's round: reads the list, and looks for new points when the last look is over 15 minutes old.
    func watch() async {
        while !Task.isCancelled {
            await load()
            if !Demo.on, Date().timeIntervalSince1970 - (list?.refreshed ?? 0) > 900 { await run(["refresh"], timeout: 300) }
            try? await Task.sleep(nanoseconds: 120_000_000_000)
        }
    }
}

struct TodoButton: View {
    @ObservedObject private var todo = TodoStore.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let n = todo.list?.open ?? 0
        Button { openWindow(id: "todo") } label: {
            HStack(spacing: 5) {
                Image(systemName: todo.list?.auto?.on == true ? "sparkles" : "checklist")
                Text(n == 0 ? L("Your list", "Deine Liste") : L("Your list: \(n)", "Deine Liste: \(n)")).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill((n == 0 ? Color.accentColor : .orange).opacity(0.18)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .help(L("What waits for you, to tick off.", "Was auf dich wartet, zum Abhaken."))
        .task { await todo.watch() }
    }
}

struct TodoView: View {
    @ObservedObject private var todo = TodoStore.shared
    @State private var new = ""
    @State private var showDone = false

    private func items(done: Bool) -> [TodoList.Item] { (todo.list?.items ?? []).filter { ($0.done != nil) == done } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(L("Add a point …", "Punkt hinzufügen …"), text: $new).textFieldStyle(.roundedBorder).onSubmit(add)
                Button(L("Add", "Hinzufügen"), action: add).disabled(trimmed.isEmpty || todo.busy)
                Button(L("Look again", "Neu suchen")) { Task { await todo.run(["refresh"], timeout: 300) } }.disabled(todo.busy)
                if todo.busy { ProgressView().controlSize(.small) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Toggle(L("Auto Claude", "Auto-Claude"), isOn: Binding(get: { todo.list?.auto?.on == true }, set: { on in Task { await todo.run(["auto", on ? "on" : "off"]) } }))
                    .toggleStyle(.switch).disabled(todo.busy || todo.list == nil)
                Text(autoText).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let e = todo.error { Text(verbatim: e).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            List {
                if items(done: false).isEmpty, todo.list != nil { Text(L("Nothing waits for you.", "Nichts wartet auf dich.")).foregroundStyle(.secondary) }
                ForEach(items(done: false)) { row($0) }
                if !items(done: true).isEmpty {
                    DisclosureGroup(L("Ticked off (\(items(done: true).count))", "Abgehakt (\(items(done: true).count))"), isExpanded: $showDone) {
                        ForEach(items(done: true)) { row($0) }
                    }
                }
            }
        }
        .padding(14).frame(minWidth: 460, minHeight: 320)
        .task {
            // The window follows a running session; the main window's round looks only every two minutes.
            while !Task.isCancelled { await todo.load(); try? await Task.sleep(nanoseconds: 15_000_000_000) }
        }
    }

    private var autoText: String {
        guard let a = todo.list?.auto, a.on || a.running else {
            return L("Claude tries every open point by itself and ticks off what it solved. What only you can do stays, with the next step.",
                     "Claude versucht jeden offenen Punkt selbst und hakt Gelöstes ab. Was nur du kannst, bleibt mit dem nächsten Schritt stehen.")
        }
        if !a.on { return L("Off. The running session finishes its points.", "Aus. Die laufende Sitzung macht ihre Punkte noch fertig.") }
        return a.running ? L("Claude is working on your list.", "Claude arbeitet an deiner Liste.") : L("On. Claude looks for new points every 10 minutes.", "An. Claude sieht alle 10 Minuten nach neuen Punkten.")
    }

    static func claude(_ c: TodoList.Item.Claude, running: Bool) -> String? {
        switch c.status {
        case "running": return running ? L("Claude is on it …", "Claude ist dran …") : nil
        case "solved": return L("Solved by Claude", "Von Claude gelöst") + (c.note.map { ": " + $0 } ?? "")
        case "failed": return L("Claude tries again in an hour", "Claude versucht es in einer Stunde erneut") + (c.note.map { ": " + $0 } ?? "")
        default: return L("Claude needs you", "Claude braucht dich") + (c.note.map { ": " + $0 } ?? "")
        }
    }

    private var trimmed: String { new.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func add() {
        let t = trimmed
        guard !t.isEmpty else { return }
        new = ""
        Task { await todo.run(["add", t]) }
    }

    static func kind(_ k: String) -> String? {
        switch k {
        case "live": return L("Live error", "Live-Fehler")
        case "review": return L("Review the pull request", "Pull Request freigeben")
        case "login": return L("Sign in again", "Neu anmelden")
        default: return nil
        }
    }

    private func row(_ i: TodoList.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Toggle(isOn: Binding(get: { i.done != nil }, set: { on in Task { await todo.run([on ? "tick" : "undo", i.id]) } })) { Text(verbatim: i.text) }
                .labelsHidden().toggleStyle(.checkbox).disabled(todo.busy)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: i.text).strikethrough(i.done != nil).foregroundStyle(i.done == nil ? .primary : .secondary).textSelection(.enabled)
                let about = [Self.kind(i.kind), i.project].compactMap { $0 }.joined(separator: " · ")
                if !about.isEmpty { Text(verbatim: about).font(.caption).foregroundStyle(.secondary) }
                if let b = i.blocks, !b.isEmpty, i.done == nil {
                    Label(b.count == 1 ? L("Holds up 1 task: \(b[0])", "Hält 1 Aufgabe auf: \(b[0])")
                                       : L("Holds up \(b.count) tasks: \(b.joined(separator: ", "))", "Hält \(b.count) Aufgaben auf: \(b.joined(separator: ", "))"),
                          systemImage: "hourglass").font(.caption).foregroundStyle(.orange)
                }
                if let n = i.note, i.done == nil { Text(verbatim: n).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                if i.done == nil {
                    ForEach(Array((i.steps ?? []).enumerated()), id: \.offset) { n, step in
                        Text(verbatim: "\(n + 1). \(step)").font(.callout).textSelection(.enabled)
                    }
                    ForEach(Array((i.copy ?? []).enumerated()), id: \.offset) { _, c in
                        Button { Pasteboard.copy(c.value) } label: { Label(L("Copy \(c.label): \(c.value)", "\(c.label) kopieren: \(c.value)"), systemImage: "doc.on.doc").lineLimit(1) }
                            .controlSize(.small)
                    }
                }
                if let c = i.claude.flatMap({ Self.claude($0, running: todo.list?.auto?.running == true) }) {
                    Label { Text(verbatim: c).textSelection(.enabled) } icon: { Image(systemName: "sparkles") }.font(.caption).foregroundStyle(Color.accentColor)
                }
            }
            Spacer(minLength: 0)
            if let u = i.url.flatMap(URL.init(string:)), u.scheme == "https" { Link(L("Open", "Öffnen"), destination: u) }
        }.padding(.vertical, 3)
    }
}
