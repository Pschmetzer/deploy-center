// Deploy Center — Info Center: one Codex finding with what can be done about it, the list of a repo or of all repos, and
// the tidy-up mode that goes through them one by one. Each button is one `deploys codex …` command.

import SwiftUI

struct InfoBadge: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(color).background(color.opacity(0.14), in: Capsule())
    }
    static func color(_ severity: String?) -> Color { severity == "high" ? .dangerText : severity == "medium" ? .warningText : .secondary }
}

/// Opens a file at its line in the editor that is installed; without one the file's own app.
enum InfoOpen {
    @MainActor static func editor(folder: String, file: String, line: Int) {
        let path = (folder as NSString).appendingPathComponent(file)
        guard !file.split(separator: "/").contains(".."), FileManager.default.fileExists(atPath: path) else { NSSound.beep(); return }
        for (app, scheme) in [("com.microsoft.VSCode", "vscode"), ("com.todesktop.230313mzl4w4u92", "cursor"), ("dev.zed.Zed", "zed")] where NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil {
            if let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let u = URL(string: "\(scheme)://file\(p):\(line)") { NSWorkspace.shared.open(u); return }
        }
        // Shown, not opened: a script would otherwise run in Terminal.
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

struct InfoFindingRow: View {
    enum Fate { case open, pending, later, settled }
    let finding: CodexScanResult.Finding
    let repo: Overview.Repo
    let fate: Fate
    @ObservedObject var actions: InfoActions
    var showRepo = false
    var marked: Binding<Bool>?
    let changed: () async -> Void
    @State private var expanded = false
    @State private var code: Code?
    @State private var sheet: Sheet?
    @State private var text = ""
    @State private var until = Date().addingTimeInterval(14 * 86400)

    struct Code: Decodable { struct Line: Decodable { let n: Int; let text: String? }; let line: Int; let lines: [Line] }
    enum Sheet: String, Identifiable { case note, ask, accept, notABug, later; var id: String { rawValue } }

    private var id: String { finding.id ?? "" }
    private var place: String { "\(finding.file ?? "?"):\(finding.line ?? 0)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let marked { Toggle(L("Select", "Auswählen"), isOn: marked).labelsHidden() }
                InfoBadge(text: CodexScanText.severity(finding.severity), color: InfoBadge.color(finding.severity))
                if let c = InfoText.category(finding.category) { InfoBadge(text: c) }
                if finding.confirmed == true { InfoBadge(text: L("confirmed", "bestätigt"), color: .good).help(finding.opinion ?? "") }
                if finding.confirmed == false { InfoBadge(text: L("doubtful", "zweifelhaft"), color: .warningText).help(finding.opinion ?? "") }
                if finding.confirmed == nil, finding.confidence == "low" { InfoBadge(text: L("unsure", "unsicher")) }
                Text(verbatim: LogTools.maskSecrets(finding.title ?? "")).font(.callout).textSelection(.enabled)
                Spacer(minLength: 4)
                if let a = InfoText.age(finding.first) { Text(a).font(.caption).foregroundStyle(.secondary) }
                menu
            }
            HStack(spacing: 8) {
                if showRepo { Text(Demo.mask(repo.title)).font(.caption.weight(.semibold)) }
                Button(place) { if let p = repo.path, let f = finding.file { InfoOpen.editor(folder: p, file: f, line: finding.line ?? 1) } }
                    .buttonStyle(.link).font(.caption.monospaced()).disabled(repo.path == nil)
                    .help(L("Open in the editor", "Im Editor öffnen"))
                if let gh = repo.repo, let c = finding.commit, let f = finding.file, let u = MigrationFile.url(repo: gh, at: c, file: f) {
                    Link(L("On GitHub", "Auf GitHub"), destination: URL(string: "\(u.absoluteString)#L\(finding.line ?? 1)") ?? u).font(.caption)
                }
                if let p = finding.pr.flatMap(URL.init(string:)), p.scheme == "https" { Link(fate == .pending ? L("Fix PR, not merged yet", "Fix-PR, noch nicht gemergt") : L("Fix PR", "Fix-PR"), destination: p).font(.caption) }
                Button(expanded ? L("Less", "Weniger") : L("Details", "Details")) { expanded.toggle() }.buttonStyle(.link).font(.caption)
            }
            if let line = status { Text(verbatim: line).font(.caption).foregroundStyle(.secondary) }
            if let n = finding.note { Text(verbatim: L("Note: ", "Hinweis: ") + n).font(.caption).italic() }
            if expanded { details }
        }
        .padding(.vertical, 2)
        .sheet(item: $sheet) { s in form(s) }
    }

    private var status: String? {
        switch fate {
        case .open:
            if finding.sentAt != nil { return L("Sent to a cloud session", "An eine Cloud-Sitzung übergeben") }
            return finding.result == "skipped" ? L("Claude needs you: ", "Claude braucht dich: ") + LogTools.maskSecrets(finding.reason ?? "") : nil
        case .pending: return nil
        case .later: return L("Put off until ", "Zurückgestellt bis ") + (finding.until ?? "?")
        case .settled:
            let word: String
            switch finding.result {
            case "fixed": word = L("Fixed", "Behoben")
            case "accepted": word = L("Accepted", "Akzeptiert")
            case "gone": word = L("No longer in the code", "Nicht mehr im Code")
            default: word = L("No bug", "Kein Bug")
            }
            return word + (finding.reason.map { $0.isEmpty ? "" : ": " + LogTools.maskSecrets($0) } ?? "")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: LogTools.maskSecrets(finding.detail ?? "")).font(.caption).textSelection(.enabled)
            if let o = finding.opinion { Text(verbatim: L("Claude: ", "Claude: ") + LogTools.maskSecrets(o)).font(.caption).foregroundStyle(.secondary) }
            if let code {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(code.lines, id: \.n) { l in
                        Text(verbatim: "\(l.n)  \(l.text ?? "")").font(.caption.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(l.n == code.line ? Color.accentColor.opacity(0.15) : Color.clear)
                    }
                }
                .textSelection(.enabled).padding(6).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .task { if !Demo.on, code == nil, !id.isEmpty { code = try? await Tool.json(["codex", "code", id, "--json"], as: Code.self, timeout: 20) } }
    }

    private func mark(_ verdict: [String], why: String = "") {
        actions.run(L("Saving …", "Sichere …"), ["codex", "mark", id] + verdict + (why.isEmpty ? [] : ["--why", why]), then: changed)
    }

    private var menu: some View {
        Menu {
            if fate == .open {
                Button(L("Fix this finding", "Diesen Fund beheben")) { actions.run(L("Starting …", "Starte …"), ["codex", "fix-all", "--id", id], then: changed) }
                    .disabled(repo.fixable == 0)
                Divider()
                Button(L("No bug …", "Kein Bug …")) { text = ""; sheet = .notABug }
                Button(L("Accept …", "Akzeptieren …")) { text = ""; sheet = .accept }
                Button(L("Later …", "Später …")) { sheet = .later }
            }
            if fate == .later || (fate == .settled && finding.result != "fixed") { Button(L("Open again", "Wieder öffnen")) { mark(["open"]) } }
            if fate == .settled, finding.result == "fixed", let p = finding.pr {
                Button(L("Take the fix back …", "Fix zurücknehmen …")) { revert(p) }
            }
            if let p = finding.pr { Button(L("Show the change", "Änderung zeigen")) { actions.run(L("Loading …", "Lade …"), ["codex", "diff", p], page: L("What the fix changed", "Was der Fix geändert hat")) } }
            Button(finding.note == nil ? L("Add a note for Claude …", "Hinweis für Claude …") : L("Change the note …", "Hinweis ändern …")) { text = finding.note ?? ""; sheet = .note }
            Divider()
            Button(L("Explain in plain words", "Einfach erklären")) {
                actions.run(L("Claude reads the code …", "Claude liest den Code …"), ["codex", "explain", id, isGerman ? "de" : "en"], page: finding.title ?? "", timeout: 900)
            }
            Button(L("Ask about it …", "Dazu fragen …")) { text = ""; sheet = .ask }
            Button(L("Look for the same mistake in all repos", "Gleichen Fehler in allen Repos suchen")) {
                actions.run(L("Codex reads all repos …", "Codex liest alle Repos …"), ["codex", "similar", id], timeout: 6 * 3600, then: changed)
            }
            Button(L("Which commit brought it?", "Welcher Commit brachte ihn?")) { actions.run(L("Loading …", "Lade …"), ["codex", "blame", id], page: L("The line was last changed by", "Zuletzt geändert von")) }
            Divider()
            Button(L("Copy as a task for Claude", "Als Auftrag für Claude kopieren")) { Pasteboard.copy(InfoText.prompt(finding, repo: repo.title)) }
            Button(L("Copy as an issue", "Als Issue kopieren")) { actions.run(L("Loading …", "Lade …"), ["codex", "issue", id], page: L("Text for an issue", "Text für ein Issue")) }
            Button(L("Copy a link to it", "Link darauf kopieren")) { Pasteboard.copy("deploycenter://info?finding=\(id)") }
        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel(L("What to do with it", "Was damit tun")) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(Demo.on || id.isEmpty || actions.marking(id))
    }

    private func revert(_ pr: String) {
        let a = NSAlert()
        a.messageText = L("Take this fix back?", "Diesen Fix zurücknehmen?")
        a.informativeText = L("A pull request that reverts it is opened. All findings it fixed are open again.", "Es wird ein Pull Request geöffnet, der ihn rückgängig macht. Alle Funde, die er behob, sind wieder offen.")
        a.addButton(withTitle: L("Open the pull request", "Pull Request öffnen")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        if a.runModal() == .alertFirstButtonReturn { actions.run(L("Opening …", "Öffne …"), ["codex", "revert", pr, "--yes"], then: changed) }
    }

    private func form(_ s: Sheet) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: LogTools.maskSecrets(finding.title ?? "")).font(.headline)
            switch s {
            case .later: DatePicker(L("Show again on", "Wieder zeigen am"), selection: $until, in: Date()..., displayedComponents: .date)
            case .note: TextField(L("What Claude should know for the fix", "Was Claude für den Fix wissen soll"), text: $text, axis: .vertical).lineLimit(3...6)
            case .ask: TextField(L("Your question", "Deine Frage"), text: $text, axis: .vertical).lineLimit(2...5)
            case .accept, .notABug: TextField(L("Reason (optional)", "Grund (optional)"), text: $text, axis: .vertical).lineLimit(2...4)
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { sheet = nil }.keyboardShortcut(.cancelAction)
                Button(L("OK", "OK")) { submit(s); sheet = nil }.keyboardShortcut(.defaultAction)
                    .disabled(s == .ask && text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16).frame(width: 420)
    }

    private func submit(_ s: Sheet) {
        // A text must not be read as an option.
        let t = text.trimmingCharacters(in: CharacterSet(charactersIn: "- \n\t"))
        switch s {
        case .later: mark(["later", InfoText.day(until)])
        case .note: actions.run(L("Saving …", "Sichere …"), ["codex", "note", id, t], then: changed)
        case .ask: actions.run(L("Claude reads the code …", "Claude liest den Code …"), ["codex", "ask", id, t], page: t, timeout: 900)
        case .accept: mark(["accepted"], why: t)
        case .notABug: mark(["not-a-bug"], why: t)
        }
    }
}

extension InfoText {
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}

/// One finding after the other: B fix, K no bug, S later (14 days), arrow right skips.
struct InfoTidyUp: View {
    /// As it was on opening: the window reloads meanwhile, and `at` would then jump over unseen findings.
    @State var list: [(repo: Overview.Repo, finding: CodexScanResult.Finding)]
    @ObservedObject var actions: InfoActions
    let changed: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var at = 0
    @State private var fix: [String] = []
    @State private var leaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if at < list.count {
                let e = list[at]
                HStack {
                    Text(L("\(at + 1) of \(list.count)", "\(at + 1) von \(list.count)")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    InfoBadge(text: CodexScanText.severity(e.finding.severity), color: InfoBadge.color(e.finding.severity))
                }
                Text(verbatim: LogTools.maskSecrets(e.finding.title ?? "")).font(.title3.weight(.semibold))
                Text(verbatim: "\(Demo.mask(e.repo.title)) · \(e.finding.file ?? "?"):\(e.finding.line ?? 0)").font(.caption.monospaced()).foregroundStyle(.secondary)
                ScrollView { Text(verbatim: LogTools.maskSecrets(e.finding.detail ?? "")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                if e.finding.result == "skipped", let r = e.finding.reason { Text(verbatim: L("Claude needs you: ", "Claude braucht dich: ") + LogTools.maskSecrets(r)).font(.callout) }
                HStack {
                    Button(L("Fix (B)", "Beheben (B)")) { if let id = e.finding.id { fix.append(id) }; at += 1 }.keyboardShortcut("b", modifiers: []).disabled(e.repo.fixable == 0)
                    Button(L("No bug (K)", "Kein Bug (K)")) { mark(e.finding, ["not-a-bug"]) }.keyboardShortcut("k", modifiers: [])
                    Button(L("In 14 days (S)", "In 14 Tagen (S)")) { mark(e.finding, ["later", InfoText.day(Date().addingTimeInterval(14 * 86400))]) }.keyboardShortcut("s", modifiers: [])
                    Button(L("Skip (→)", "Weiter (→)")) { at += 1 }.keyboardShortcut(.rightArrow, modifiers: [])
                }
                .disabled(actions.marking(e.finding.id ?? ""))
            } else {
                Text(L("That was the last one.", "Das war der letzte.")).font(.title3)
                Text(fix.isEmpty ? L("Nothing was picked to be fixed.", "Nichts zum Beheben ausgewählt.") : L("\(fix.count) picked to be fixed.", "\(fix.count) zum Beheben ausgewählt.")).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                if let m = actions.message, actions.failed { Text(m).font(.caption).foregroundStyle(Color.dangerText) }
                Spacer()
                Button(fix.isEmpty ? L("Close", "Schließen") : L("Fix \(fix.count) now", "\(fix.count) jetzt beheben")) {
                    if !fix.isEmpty { actions.run(L("Starting …", "Starte …"), ["codex", "fix-all", "--id", fix.joined(separator: ",")], then: changed) }
                    else { Task { await changed() } }
                    dismiss()
                }
                    // Return starts fixes only after the last finding, not in the middle of the pass.
                    .keyboardShortcut(fix.isEmpty || at >= list.count ? .defaultAction : nil)
                    // `run` does nothing while this very command runs; the picks would be lost.
                    .disabled(!fix.isEmpty && actions.busy(["codex", "fix-all", "--id", fix.joined(separator: ",")]))
            }
        }
        .padding(18).frame(width: 600, height: 380)
        .onExitCommand { if fix.isEmpty { close() } else { leaving = true } }
        .confirmationDialog(L("Close without fixing what you picked (\(fix.count))?", "Schließen, ohne das Ausgewählte (\(fix.count)) zu beheben?"),
                            isPresented: $leaving, titleVisibility: .visible) {
            Button(L("Close without fixing", "Ohne Beheben schließen"), role: .destructive) { close() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
    }

    /// Marks are saved already; the window behind reads them.
    private func close() {
        Task { await changed() }
        dismiss()
    }

    private func mark(_ f: CodexScanResult.Finding, _ verdict: [String]) {
        guard let id = f.id else { return }
        actions.run(L("Saving …", "Sichere …"), ["codex", "mark", id] + verdict) { at += 1 }
    }
}

/// In the project list, next to what the row says about a deploy: high Codex findings of the repo. A hint, never a gate.
struct CodexRowBadge: View {
    let repo: String
    @ObservedObject private var watch = InfoWatch.shared
    var body: some View {
        if let n = watch.highOf[repo.lowercased()] {
            Button { if let u = URL(string: "deploycenter://info?repo=\(repo)") { NSWorkspace.shared.open(u) } } label: {
                Label(L("\(n) high", "\(n) hoch"), systemImage: "ladybug").font(.caption2).foregroundStyle(Color.dangerText)
            }
            .buttonStyle(.plain).help(L("High Codex findings in this repo; opens the Info Center", "Hohe Codex-Funde in diesem Repo; öffnet das Info-Center"))
        }
    }
}
