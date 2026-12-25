// Deploy Center — Settings > Team: the shared deploy-center.json this Mac found, and the observer switch.
// The merge, the observer rule and the two-person rule are all in the script (lib/team.sh); this
// view shows `deploys config --json` and calls `deploys readonly on|off` and `deploys team add`.

import SwiftUI
import AppKit

/// The part of `deploys config --json` the app shows. A field the script does not send is nil.
struct TeamConfig: Decodable {
    /// `source`: "env", "file" or "team" (`from` is text for people and may change).
    struct Flag: Decodable { let value: Bool; let from: String; var source: String? = nil }
    struct Source: Decodable, Identifiable {
        let repo: String
        let path: String?
        let found: Bool
        let stale: Bool?
        let error: String?
        /// When the script last read the file from GitHub (Unix seconds).
        var fetchedAt: Double? = nil
        var id: String { repo }
    }
    struct Value: Decodable { let from: String }
    struct Approvals: Decodable { let value: Int; let from: String }
    struct Project: Decodable { let approvals: Approvals? }
    let me: String?
    let readonly: Flag
    let sources: [Source]
    let projects: [String: Project]?
    let groups: [String: Value]?
    /// Who only looks: the logins of every file, and per login where it is listed.
    struct Observers: Decodable { let value: [String]; var from: [String: String]? = nil }
    var observers: Observers? = nil

    /// Where the shared settings shown come from, one line each: "shop: deploy-center.json in acme/shop".
    var origins: [String] {
        let rules: [String] = guarded.compactMap { g -> String? in (projects?[g.name]?.approvals).map { "\(g.name): \($0.from)" } }
        let grouped: [String] = (groups ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.from)" }
        let watching: [String] = (observers?.value ?? []).compactMap { who -> String? in (observers?.from?[who]).map { "\(who): \($0)" } }
        return rules + grouped + watching
    }

    /// Projects that need someone else's approval before they go live.
    var guarded: [(name: String, approvals: Int)] {
        (projects ?? [:]).compactMap { e -> (name: String, approvals: Int)? in
            guard let n = e.value.approvals?.value, n > 0 else { return nil }
            return (name: e.key, approvals: n)
        }.sorted { $0.name < $1.name }
    }
}

/// The part of `deploys config --report --json` the app shows: where this Mac differs from the team's files.
struct TeamReport: Decodable {
    struct Difference: Decodable { let project: String?; let key: String; let files: [String] }
    let differences: [Difference]

    /// One line each: "shop · approvals: overrides.json".
    func lines(mask: (String) -> String = { $0 }) -> [String] {
        differences.map { d in
            (d.project.map(mask) ?? L("every project", "jedes Projekt")) + " · " + mask(d.key) + ": " + d.files.joined(separator: ", ")
        }
    }
}

struct TeamSettings: View {
    @ObservedObject var store: Store
    /// Read so the output redraws at once when demo mode is switched (⇧⌘D).
    @AppStorage("demoMode") private var demoMode = false
    @State private var config: TeamConfig?
    /// The repos added here (`deploys team list`): these can be removed again.
    @State private var added: [String] = []
    @State private var repo = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false
    @State private var readError = false
    @State private var removing: String?
    @State private var readAt: Date?
    @State private var report: TeamReport?

    /// The switch is this Mac's file; DEPLOYS_READONLY and the observers list are shown, not switched.
    private var fromFile: Bool { config?.readonly.source == "file" }
    private var forcedElsewhere: Bool { (config?.readonly.value ?? false) && !fromFile }

    var body: some View {
        Section {
            Text(L("A deploy-center.json in a repo gives everyone the same settings, without a server. This Mac's own settings win over it. Details: docs/TEAM.md.",
                   "Eine deploy-center.json im Repo gibt allen dieselben Einstellungen, ohne Server. Die Einstellungen dieses Macs gehen vor. Details: docs/TEAM.md."))
                .font(.caption).foregroundStyle(.secondary)

            Toggle(L("Observer (look, never deploy)", "Beobachter (nur ansehen, nie deployen)"), isOn: Binding(
                get: { config?.readonly.value ?? store.observer },
                set: { on in Task {
                    if !on, !(await OwnerCheck.confirm(L("leave observer mode", "den Beobachter-Modus verlassen"))) { return }
                    await run(["readonly", on ? "on" : "off"])
                } }))
                .disabled(busy || forcedElsewhere || config == nil)
            if forcedElsewhere, let from = config?.readonly.from {
                Text(L("Set by \(from).", "Gesetzt durch \(from).")).font(.caption).foregroundStyle(.secondary)
            }

            if let c = config {
                let found = c.sources.filter { $0.found }
                if found.isEmpty && added.isEmpty {
                    Text(L("No shared config found in the repos this Mac knows.", "In den Repos, die dieser Mac kennt, keine gemeinsame Konfiguration gefunden."))
                        .foregroundStyle(.secondary)
                }
                ForEach(found) { s in
                    LabeledContent(Demo.mask(s.repo)) {
                        HStack {
                            Text(s.path ?? "").foregroundStyle(.secondary)
                            if let at = s.fetchedAt {
                                Text(L("read \(Row.ago(Date(timeIntervalSince1970: at)))", "gelesen \(Row.ago(Date(timeIntervalSince1970: at)))"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if s.stale ?? false {
                                Label(L("saved copy", "gespeicherte Kopie"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
                            }
                            if added.contains(s.repo) { removeButton(s.repo) }
                        }
                    }
                }
                ForEach(added.filter { r in !found.contains { $0.repo == r } }, id: \.self) { r in
                    LabeledContent(Demo.mask(r)) {
                        HStack {
                            Text(L("added, no deploy-center.json", "hinzugefügt, keine deploy-center.json")).foregroundStyle(.secondary)
                            removeButton(r)
                        }
                    }
                }
                ForEach(c.sources.filter { $0.error != nil }) { s in
                    Label(Demo.mask(s.repo) + ": " + Demo.scrub(s.error ?? "", items: allItems), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Color.warningText)
                        .accessibilityLabel(L("Warning: ", "Warnung: ") + Demo.mask(s.repo) + ": " + Demo.scrub(s.error ?? "", items: allItems))
                }
                if !c.guarded.isEmpty {
                    LabeledContent(L("Two-person rule", "Vier-Augen-Prinzip")) {
                        Text(c.guarded.map { "\(Demo.mask($0.name)) (\($0.approvals))" }.joined(separator: ", "))
                            .foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                }
                if let g = c.groups, !g.isEmpty {
                    LabeledContent(L("Groups", "Gruppen")) { Text(g.keys.sorted().map { Demo.mask($0) }.joined(separator: ", ")).foregroundStyle(.secondary) }
                }
                whoAndWhere(c)
                differences
                if let me = c.me {
                    LabeledContent(L("You on GitHub", "Du auf GitHub")) { Text(Demo.person(me) ?? me).foregroundStyle(.secondary) }
                }
            }

            PolicyWhatIfButton(projects: (config?.projects?.keys.sorted()).flatMap { $0.isEmpty ? nil : $0 }
                                   ?? Array(Set(allItems.filter(\.deployable).map(\.name))).sorted(), items: allItems)

            HStack {
                TextField(L("Another repo", "Weiteres Repo"), text: $repo, prompt: Text("owner/repo"))
                    .onSubmit { if canAdd { add() } }
                Button(L("Add", "Hinzufügen")) { add() }
                    .disabled(!canAdd)
                Button(L("Read again", "Neu lesen")) { Task { await run(["team", "refresh"]) } }.disabled(busy)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let readAt { Text(L("Read at \(uiTime(readAt))", "Gelesen um \(uiTime(readAt))")).font(.caption).foregroundStyle(.secondary) }
            if let message {
                if failed { ErrorText(Demo.scrub(message, items: allItems)) }
                else { Text(Demo.scrub(message, items: allItems)).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary) }
            }
        } header: {
            Text(L("Team", "Team"))
        }
        .task { await reload() }
        // A file changed in Terminal or on GitHub shows when the app is looked at again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !busy { Task { await reload() } }
        }
        .confirmationDialog(L("Remove this repo from the team list?", "Dieses Repo aus der Team-Liste entfernen?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { r in
            Button(L("Remove \(Demo.mask(r))", "\(Demo.mask(r)) entfernen"), role: .destructive) {
                Task { await run(["team", "remove", r], show: true) }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { _ in
            Text(L("Only the entry in the list goes; the repo itself is not changed.", "Nur der Eintrag in der Liste verschwindet; das Repo selbst bleibt unverändert."))
        }
    }

    @ViewBuilder private func whoAndWhere(_ c: TeamConfig) -> some View {
        if let o = c.observers, !o.value.isEmpty {
            LabeledContent(L("Observers", "Beobachter")) {
                Text(o.value.map { Demo.person($0) ?? $0 }.joined(separator: ", ")).foregroundStyle(.secondary)
            }
        }
        // Not in demo mode: it names repos and projects.
        if !demoMode, !c.origins.isEmpty {
            DisclosureGroup(L("Where these settings come from", "Woher diese Einstellungen kommen")) {
                Text(c.origins.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    /// Not in demo mode: it names repos and projects.
    @ViewBuilder private var differences: some View {
        if !demoMode, let r = report, !r.differences.isEmpty {
            DisclosureGroup(L("This Mac differs from the team (\(r.differences.count))", "Dieser Mac weicht vom Team ab (\(r.differences.count))")) {
                Text(r.lines().joined(separator: "\n")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private var allItems: [Item] { store.allItems }
    private var canAdd: Bool { Self.ownerRepo(repo) != nil && !busy }

    private func removeButton(_ r: String) -> some View {
        Button { removing = r } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless).disabled(busy)
            .help(L("Remove from the list; the repo itself is not changed", "Aus der Liste entfernen; das Repo selbst bleibt unverändert"))
            .accessibilityLabel(L("Remove \(Demo.mask(r))", "\(Demo.mask(r)) entfernen"))
    }

    /// "owner/repo" from what people paste: the name itself, a github.com address or a git remote.
    static func ownerRepo(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "http://", "ssh://", "git@", "www."] where s.lowercased().hasPrefix(p) { s.removeFirst(p.count) }
        if s.lowercased().hasPrefix("github.com") { s.removeFirst("github.com".count); s = String(s.drop { $0 == "/" || $0 == ":" }) }
        if s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0], name = parts[1]
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        // GitHub owners have no dot: "gitlab.com/o/r" is another host, not an owner (IDEEN-11 179).
        guard !owner.isEmpty, !name.isEmpty, !owner.hasPrefix("-"), !owner.contains("."),
              owner.unicodeScalars.allSatisfy(ok.contains), name.unicodeScalars.allSatisfy(ok.contains) else { return nil }
        // A deeper path is a page of the repo (…/tree/main): the repo is the first two parts.
        return "\(owner)/\(name)"
    }

    /// The field empties only when the repo was added, so a typo can be fixed.
    private func add() {
        guard let r = Self.ownerRepo(repo) else { return }
        Task {
            await run(["team", "add", r], show: true)
            // The script adds it and says so when GitHub cannot read the repo: shown as an error, the typo stays editable.
            if message?.contains("(HTTP 404)") == true { failed = true }
            if !failed { repo = "" }
        }
    }

    private func reload() async {
        // A failed read keeps the last good config; the reason goes under the buttons.
        do {
            config = try await Tool.json(["config", "--json"], as: TeamConfig.self, timeout: 60)
            readAt = Date()
            // A read error of earlier stays on screen otherwise (IDEEN-11 180).
            if readError { message = nil; failed = false; readError = false }
        } catch {
            if message == nil { message = L("Could not read the team config: ", "Team-Konfiguration nicht lesbar: ") + error.localizedDescription; failed = true; readError = true }
        }
        report = try? await Tool.json(["config", "--report", "--json"], as: TeamReport.self, timeout: 60)
        if let list = try? await Tool.json(["team", "list", "--json"], as: [String].self, timeout: 30) { added = list }
        if let c = config { store.teamObserver = c.readonly.value; store.teamApprovals = Dictionary(c.guarded.map { ($0.name, $0.approvals) }, uniquingKeysWith: { a, _ in a }) }
    }

    private func run(_ args: [String], show: Bool = false) async {
        busy = true; defer { busy = false }
        do {
            let out = String(data: try await Tool.run(args, timeout: 60), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            message = show && !out.isEmpty ? LogTools.maskSecrets(out) : nil; failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await reload()
        // `reload` took the observer flag from `config --json`. The doctor (it starts jq, vercel, gh …) is only
        // read again when its own flag no longer agrees, as `Store.observer` counts either one.
        if readError || (store.doctor != nil && store.doctor?.readonly != config?.readonly.value),
           let d = try? await Tool.json(["doctor"], as: Doctor.self, timeout: 60) { store.doctor = d }
    }
}
