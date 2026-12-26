// A cloud session as Deploy Center knows it without a sign-in at claude.ai: its tasks and what it wrote into its pull requests.

import SwiftUI

struct CloudReport: Decodable, Equatable {
    struct Job: Decodable, Equatable { let id: String; let text: String?; let state: String? }
    struct PR: Decodable, Equatable, Identifiable {
        let number: Int, title: String, url: String, body: String, state: String
        var id: Int { number }
    }
    let repo: String, model: String?, out: Bool, tasks: [Job], prs: [PR]

    /// The markers are for the machine, not for the reader. Pure.
    static func readable(_ body: String) -> String {
        body.replacingOccurrences(of: #"[ \t]*\[dc-task:[^\]\s]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct CloudSessionView: View {
    let s: HubSession
    @State private var report: CloudReport?
    @State private var failure: String?
    @State private var web = false

    var body: some View {
        if web, let page = ClaudeBrowser.shared.page(account: s.account, session: s.cloudURL?.lastPathComponent ?? "") {
            HStack {
                Button(L("Back", "Zurück")) { web = false }.controlSize(.small)
                Text(L("Only for writing to it: claude.ai asks for a sign-in once per account.", "Nur zum Schreiben nötig: claude.ai fragt je Konto einmal nach der Anmeldung."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }.padding(6)
            ClaudeBrowserWeb(view: page)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let r = report { content(r) }
                    else if let failure { ErrorText(Demo.scrub(failure, items: [])) }
                    else { ProgressView().accessibilityLabel(L("Loading", "Lädt")).frame(maxWidth: .infinity) }
                    if !s.account.isEmpty { Button(L("Write to this session", "Dieser Sitzung schreiben")) { web = true }.controlSize(.small) }
                }
                .padding(20).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
            }
            .task {
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
        }
    }

    @ViewBuilder private func content(_ r: CloudReport) -> some View {
        Text(r.out ? L("At work", "Arbeitet") : L("Finished or stopped", "Fertig oder beendet")).font(.title3)
        ForEach(Array(r.tasks.enumerated()), id: \.offset) { i, t in
            Label {
                Text(Demo.scrub(t.text ?? L("Task \(i + 1)", "Aufgabe \(i + 1)"), items: [])).textSelection(.enabled)
            } icon: {
                Image(systemName: t.state == "merged" ? "checkmark.circle.fill" : t.state == "open" ? "arrow.triangle.pull" : "circle")
                    .foregroundStyle(t.state == "merged" ? Color.successText : .secondary)
                    .accessibilityLabel(t.state == "merged" ? L("Built", "Gebaut") : t.state == "open" ? L("Pull request open", "Pull-Request offen") : L("No result yet", "Noch kein Ergebnis"))
            }
        }
        Divider()
        if r.prs.isEmpty { Text(L("Nothing on GitHub yet.", "Noch nichts auf GitHub.")).foregroundStyle(.secondary) }
        ForEach(r.prs) { p in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(Demo.scrub(p.title, items: [])).font(.headline).textSelection(.enabled)
                    Text(p.state == "merged" ? L("merged", "übernommen") : p.state == "open" ? L("open", "offen") : L("closed", "geschlossen")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let u = URL(string: p.url), u.host == "github.com" { Link("#\(p.number)", destination: u) }
                }
                MarkdownText(text: Demo.scrub(CloudReport.readable(p.body), items: []))
            }
            Divider()
        }
    }

    private func load() async {
        do {
            let r = try await Tool.json(["dispatch", "show", s.cloudURL?.lastPathComponent ?? "", "--json"], as: CloudReport.self, timeout: 60)
            if r != report { report = r }
            failure = nil
        } catch { if report == nil { failure = error.localizedDescription } }
    }
}
