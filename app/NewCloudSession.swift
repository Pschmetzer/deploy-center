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
    /// in the person's folders goes along. A sign-in can have been revoked although the CLI still lists it: then it signs
    /// in again and tries once more.
    static func script(repo: String, account: String?, promptFile: String, copies: String) -> String {
        let q = ChatGPTHandover.quoted
        let dir = q(copies + "/" + repo)
        let env = account.map { "export CLAUDE_CONFIG_DIR=" + q($0) } ?? "unset CLAUDE_CONFIG_DIR"
        return """
        #!/bin/zsh -l
        \(env)
        if [ -d \(dir)/.git ]; then git -C \(dir) pull -q --ff-only
        else gh repo clone \(q(repo)) \(dir) -- -q --depth 1 --sparse || exit 1; fi
        cd \(dir) || exit 1
        claude --cloud "$(cat \(q(promptFile)))" && exit 0
        echo
        echo \(q(L("Not started. Return: sign in again and retry. Or close this window.",
                   "Nicht gestartet. Eingabetaste: neu anmelden und noch einmal versuchen. Oder Fenster schließen.")))
        read -r && claude auth login && exec claude --cloud "$(cat \(q(promptFile)))"

        """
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
    @State private var text = ""
    @State private var signedIn: [ClaudeProfile] = []
    @State private var loaded = false
    @State private var failure: String?
    private static let usedKey = "newCloudSessionUsed"

    private var tasks: [String] { NewCloudSession.tasks(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New cloud session", "Neue Cloud-Sitzung")).font(.headline)
            if loaded && signedIn.isEmpty {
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
        .task {
            async let list = try? Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60)
            async let saved = try? Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60)
            signedIn = (await saved ?? []).filter { $0.loggedIn == true }
            loaded = true
            account = NewCloudSession.suggested(signedIn.map(\.id), lastUsed: used) ?? ""
            repos = await list ?? []
        }
    }

    private var used: [String: Double] { UserDefaults.standard.dictionary(forKey: Self.usedKey) as? [String: Double] ?? [:] }

    private func start() {
        let dir = QuitApps.configDir.appendingPathComponent("cloud-start"), name = ChatGPTHandover.stamp()
        do {
            let prompt = try ChatGPTHandover.write(NewCloudSession.prompt(tasks), name: name + ".prompt", into: dir)
            let script = try ChatGPTHandover.write(
                NewCloudSession.script(repo: repo, account: NewCloudSession.folder(account), promptFile: prompt.path,
                                       copies: dir.appendingPathComponent("repos").path),
                name: name + ".command", into: dir, mode: 0o700)
            NSWorkspace.shared.open([script], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
            var u = used; u[account] = Date().timeIntervalSince1970
            UserDefaults.standard.set(u, forKey: Self.usedKey)
            dismiss()
        } catch {
            failure = L("Could not start: ", "Start fehlgeschlagen: ") + error.localizedDescription
        }
    }
}
