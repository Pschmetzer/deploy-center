// Deploy Center — "New cloud session": project, saved Claude account and a bundle of tasks in one form. Terminal starts
// `claude --cloud` with that account's own sign-in, so claude.ai needs no second one. Claude Code reads its sign-in
// itself: no token is read here. It asks once per account and project whether the folder is trusted; the person answers.

import SwiftUI
import AppKit

enum NewCloudSession {
    /// One task per line; blank lines and leading list marks go.
    static func tasks(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map {
            $0.replacingOccurrences(of: "^\\s*([-*•]|\\d+[.)])\\s+", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    static func prompt(_ tasks: [String]) -> String {
        guard tasks.count > 1 else { return tasks.first ?? "" }
        let list = tasks.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return L("Work through these tasks one after the other in this session, one pull request per task. First check that none is built already.",
                 "Arbeite diese Aufgaben nacheinander in dieser Sitzung ab, je Aufgabe ein Pull Request. Prüfe vorher, dass keine schon gebaut ist.")
            + "\n\n" + list
    }

    static func validRepo(_ repo: String) -> Bool {
        repo.range(of: "^[A-Za-z0-9_][A-Za-z0-9_-]*/(?!\\.{1,2}$)[A-Za-z0-9_.-]+$", options: .regularExpression) != nil
    }

    /// The CLI folder of a saved account; nil for the CLI's own login.
    static func folder(_ profile: String, config: URL = QuitApps.configDir) -> String? {
        profile == "default" ? nil : config.appendingPathComponent("claude-profiles").appendingPathComponent(profile).path
    }

    /// The script Terminal runs. It starts from a small copy of the project of its own, so no branch or unsaved change
    /// in the person's folders goes along. When Claude says that too many sessions run, the next account gets the task.
    /// A sign-in can have been revoked although the CLI still lists it: then it signs in again and tries once more.
    static func script(repo: String, accounts: [String?], promptFile: String, copies: String, fullLog: String = NewCloudSession.fullLog.path) -> String {
        let q = ChatGPTHandover.quoted
        let dir = q(copies + "/" + repo), log = q(promptFile + ".log")
        // An empty word is the CLI's own login.
        let list = accounts.map { q($0 ?? "") }.joined(separator: " ")
        return """
        #!/bin/zsh -l
        if [ -d \(dir)/.git ]; then git -C \(dir) pull -q --ff-only
        else gh repo clone \(q(repo)) \(dir) -- -q --depth 1 --sparse || exit 1; fi
        cd \(dir) || exit 1
        umask 077
        for account in \(list); do
          if [ -n "$account" ]; then export CLAUDE_CONFIG_DIR="$account"; else unset CLAUDE_CONFIG_DIR; fi
          script -q \(log) claude --cloud "$(cat \(q(promptFile)))" && { rm -f \(log); exit 0; }
          grep -qiE '\(fullPattern)' \(log) || break
          print -r -- "$(date +%s)	$account" >> \(q(fullLog))
          echo; echo \(q(L("This account is full, trying the next one …", "Dieses Konto ist voll, das nächste wird versucht …")))
        done
        rm -f \(log)
        echo
        echo \(q(L("Not started. Return: sign in again and retry. Or close this window.",
                   "Nicht gestartet. Eingabetaste: neu anmelden und noch einmal versuchen. Oder Fenster schließen.")))
        read -r && claude auth login && exec claude --cloud "$(cat \(q(promptFile)))"

        """
    }
    /// How a full account is recognized in what Claude printed when it refused to start.
    static let fullPattern = "too many|concurrent|simultaneous|(session|usage|rate|weekly) limit|limit reached|zu viele"

    /// One line per refusal: seconds, tab, the account's CLI folder (empty: the CLI's own login).
    static var fullLog: URL { directory.appendingPathComponent("full.tsv") }
    /// The last refusal per CLI folder.
    static func refusals(_ text: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for l in text.split(separator: "\n") {
            let p = l.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            if p.count == 2, let t = Double(p[0]) { out[String(p[1])] = max(t, out[String(p[1])] ?? 0) }
        }
        return out
    }
    static var directory: URL { QuitApps.configDir.appendingPathComponent("cloud-start") }

    /// Starts the session in Terminal.
    static func launch(repo: String, accounts: [String], prompt: String) throws {
        let file = try ChatGPTHandover.write(prompt, name: ChatGPTHandover.stamp() + ".prompt", into: directory)
        try openTerminal(script(repo: repo, accounts: accounts.map { folder($0) }, promptFile: file.path, copies: directory.appendingPathComponent("repos").path))
    }

    static func openTerminal(_ script: String) throws {
        let file = try ChatGPTHandover.write(script, name: ChatGPTHandover.stamp() + ".command", into: directory, mode: 0o700)
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }

    /// Whether "Restore the last tasks" is offered: there are some, and nothing typed that they would replace.
    static func canRestore(draft: String, last: String) -> Bool {
        tasks(draft).isEmpty && !tasks(last).isEmpty
    }

    /// The signed-in account that was used here longest ago (never comes first).
    static func suggested(_ signedIn: [String], lastUsed: [String: Double]) -> String? {
        signedIn.min { (lastUsed[$0] ?? 0) < (lastUsed[$1] ?? 0) }
    }
}

struct NewCloudSessionView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newCloudSessionRepo") private var repo = ""
    @State private var repos: [String] = []
    @State private var account = ""
    /// Kept until Terminal opened: Esc or Cancel must not lose a long task list.
    @AppStorage("newCloudSessionDraft") private var text = ""
    /// What was handed to Terminal last. The script there can still fail (clone, full account, revoked sign-in), and the
    /// form does not hear of it: the list can be had back.
    @AppStorage("newCloudSessionLast") private var lastText = ""
    @State private var signedIn: [ClaudeProfile] = []
    @State private var loaded = false
    @State private var loadFailed: [String] = []
    @State private var failure: String?
    private static let usedKey = "newCloudSessionUsed"

    private var tasks: [String] { NewCloudSession.tasks(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New cloud session", "Neue Cloud-Sitzung")).font(.headline)
            if !loaded {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("Loading projects and accounts …", "Lade Projekte und Konten …")).font(.callout).foregroundStyle(.secondary) }
            }
            if loaded && !loadFailed.isEmpty {
                HStack {
                    Text(L("Could not load: ", "Konnte nicht geladen werden: ") + loadFailed.joined(separator: ", "))
                        .font(.callout).foregroundStyle(.red)
                    Spacer()
                    Button(L("Try again", "Nochmal versuchen")) { Task { await load() } }
                }
            }
            if loaded && loadFailed.isEmpty && signedIn.isEmpty {
                Text(L("No saved account is signed in. Add one under Claude account > Saved accounts.",
                       "Kein gespeichertes Konto ist angemeldet. Füge eins unter Claude-Konto > Gespeicherte Konten hinzu."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker(L("Project", "Projekt"), selection: $repo) {
                if !repos.contains(repo) { Text(repo.isEmpty ? L("Choose …", "Wählen …") : Demo.mask(repo)).tag(repo) }
                ForEach(repos, id: \.self) { Text(Demo.mask($0)).tag($0) }
            }
            Picker(L("Account", "Konto"), selection: $account) {
                ForEach(signedIn) { Text(Demo.mask($0.name)).tag($0.id) }
            }
            .disabled(signedIn.isEmpty)
            Text(L("Tasks, one per line. All of them run in one session.", "Aufgaben, eine pro Zeile. Alle laufen in einer Sitzung."))
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body).frame(minHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .accessibilityLabel(L("Tasks", "Aufgaben"))
            if NewCloudSession.canRestore(draft: text, last: lastText) {
                Button(L("Restore the last tasks", "Letzte Aufgaben wiederherstellen")) { text = lastText }
                    .buttonStyle(.link).font(.caption)
                    .help(L("The tasks of the last start, if it failed in Terminal", "Die Aufgaben des letzten Starts, falls er im Terminal gescheitert ist"))
            }
            Text(L("Starts right away in Terminal with the saved sign-in. The first time per account and project, Claude asks there whether you trust the folder.",
                   "Startet sofort im Terminal mit der gespeicherten Anmeldung. Beim ersten Mal je Konto und Projekt fragt Claude dort, ob du dem Ordner vertraust."))
                .font(.caption).foregroundStyle(.secondary)
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Start", "Starten")) { start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(tasks.isEmpty || !NewCloudSession.validRepo(repo) || !signedIn.contains { $0.id == account })
            }
        }
        .padding(20).frame(width: 520)
        .task { await load() }
    }

    /// A failed call is remembered and shown with "Try again": it must not look like "no account" or an empty list.
    private static func attempt<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    private func load() async {
        loaded = false; loadFailed = []
        async let list = Self.attempt { try await Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60) }
        async let saved = Self.attempt { try await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60) }
        let (l, s) = (await list, await saved)
        var failed: [String] = []
        switch s {
        case .success(let p): signedIn = p.filter { $0.loggedIn == true }
        case .failure: failed.append(L("accounts", "Konten"))
        }
        switch l {
        case .success(let r): repos = r
        case .failure: failed.append(L("projects", "Projekte"))
        }
        loadFailed = failed
        if !signedIn.contains(where: { $0.id == account }) {
            account = NewCloudSession.suggested(signedIn.map(\.id), lastUsed: used) ?? ""
        }
        loaded = true
    }

    private var used: [String: Double] { UserDefaults.standard.dictionary(forKey: Self.usedKey) as? [String: Double] ?? [:] }

    private func start() {
        do {
            try NewCloudSession.launch(repo: repo, accounts: [account], prompt: NewCloudSession.prompt(tasks))
            var u = used; u[account] = Date().timeIntervalSince1970
            UserDefaults.standard.set(u, forKey: Self.usedKey)
            lastText = text
            text = ""
            dismiss()
        } catch {
            failure = L("Could not start: ", "Start fehlgeschlagen: ") + error.localizedDescription
        }
    }
}
