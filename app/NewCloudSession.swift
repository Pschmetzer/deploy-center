// Deploy Center — "New cloud session": project, Claude account and a bundle of tasks in one form. It opens claude.ai/code
// in the Claude browser, on that account's tab, with the words filled in through the address. The person reads it and
// sends it there: nothing is typed into the page or sent by itself.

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

    static func url(repo: String, prompt: String) -> URL? {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard !prompt.isEmpty, repo.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil,
              let p = prompt.addingPercentEncoding(withAllowedCharacters: safe), let r = repo.addingPercentEncoding(withAllowedCharacters: safe)
        else { return nil }
        return URL(string: "https://claude.ai/code?prompt=\(p)&repositories=\(r)")
    }

    /// The signed-in account that was opened here longest ago (never comes first).
    static func suggested(_ signedIn: [String], lastUsed: [String: Double]) -> String? {
        signedIn.min { (lastUsed[$0] ?? 0) < (lastUsed[$1] ?? 0) }
    }
}

struct NewCloudSessionView: View {
    @ObservedObject private var browser = ClaudeBrowser.shared
    @ObservedObject private var cleaner = CloudCleaner.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newCloudSessionRepo") private var repo = ""
    @State private var repos: [String] = []
    @State private var account = ""
    @State private var text = ""
    private static let usedKey = "newCloudSessionUsed"

    private var signedIn: [DesktopSessionsSnapshot.ClaudeAccount] { browser.accounts.filter { cleaner.signedIn($0.id) } }
    private var target: URL? { NewCloudSession.url(repo: repo, prompt: NewCloudSession.prompt(NewCloudSession.tasks(text))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New cloud session", "Neue Cloud-Sitzung")).font(.headline)
            if signedIn.isEmpty {
                Text(L("No account is signed in yet. Close this, pick an account at the top and sign in once.",
                       "Noch kein Konto angemeldet. Schließ das hier, wähle oben ein Konto und melde dich einmal an."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker(L("Project", "Projekt"), selection: $repo) {
                if !repos.contains(repo) { Text(repo.isEmpty ? L("Choose …", "Wählen …") : Demo.mask(repo)).tag(repo) }
                ForEach(repos, id: \.self) { Text(Demo.mask($0)).tag($0) }
            }
            Picker(L("Account", "Konto"), selection: $account) {
                ForEach(signedIn) { Text(Demo.mask($0.label)).tag($0.id) }
            }
            .disabled(signedIn.isEmpty)
            Text(L("Tasks, one per line. All of them run in one session.", "Aufgaben, eine pro Zeile. Alle laufen in einer Sitzung."))
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body).frame(minHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .accessibilityLabel(L("Tasks", "Aufgaben"))
            Text(L("Opens Claude with everything filled in; you send it there. The text is also on the clipboard.",
                   "Öffnet Claude fertig ausgefüllt; abgeschickt wird dort von dir. Der Text liegt auch in der Zwischenablage."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Open in Claude", "In Claude öffnen")) { start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(target == nil || !signedIn.contains { $0.id == account })
            }
        }
        .padding(20).frame(width: 520)
        .task {
            pick()
            repos = (try? await Tool.json(["tasks", "repos", "--json"], as: [String].self, timeout: 60)) ?? []
        }
        .onChange(of: signedIn.map(\.id)) { _ in pick() }
    }

    private var used: [String: Double] { UserDefaults.standard.dictionary(forKey: Self.usedKey) as? [String: Double] ?? [:] }

    private func pick() {
        let ids = signedIn.map(\.id)
        if !ids.contains(account) { account = NewCloudSession.suggested(ids, lastUsed: used) ?? "" }
    }

    private func start() {
        guard let target else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(NewCloudSession.prompt(NewCloudSession.tasks(text)), forType: .string)
        var u = used; u[account] = Date().timeIntervalSince1970
        UserDefaults.standard.set(u, forKey: Self.usedKey)
        browser.open(account: account)
        browser.view(account)?.load(URLRequest(url: target))
        dismiss()
    }
}
