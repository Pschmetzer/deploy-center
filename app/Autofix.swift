// Deploy Center — Settings > Autofix: set up and watch `deploys autofix` without a terminal.
// A failed build is handed to a Claude Code routine that opens a fix PR; after the merge the
// fix is announced; deploying it stays a click. All the work is in the script; this view only calls it.

import SwiftUI
import AppKit

struct AutofixSettings: View {
    @State private var showAllFires = false
    /// The rows read the same status: after a run here they are brought up to date at once.
    @ObservedObject var store: Store
    /// The projects, so demo mode can replace their names in the script's output.
    private var items: [Item] { store.allItems }
    /// Read so the output redraws at once when demo mode is switched (⇧⌘D).
    @AppStorage("demoMode") private var demoMode = false
    @State private var confirmRun = false
    /// The hand-over whose fix PR is about to be merged.
    @State private var mergeAsk: AutofixReport.Fire?
    @State private var status: AutofixReport?
    /// A failed read keeps the last good status on screen, with this under it.
    @State private var readError: String?
    @State private var routineId = ""
    @State private var token = ""
    @StateObject private var job = ScriptJob()
    private var busy: Bool { job.busy }

    private var ready: Bool { status?.ready == true }

    var body: some View {
        Section {
            Text(L("When a build fails, a Claude Code session in the cloud fixes it and opens a pull request. It never merges: after you merge, the fix is deployed once if the build is still failed.",
                   "Schlägt ein Build fehl, behebt eine Claude-Code-Sitzung in der Cloud den Fehler und öffnet einen Pull Request. Gemergt wird nie von selbst: Nach deinem Merge wird der Fix einmal deployt, wenn der Build noch rot ist."))
                .font(.caption).foregroundStyle(.secondary)

            // 1. The routine: created on claude.ai, with the prompt copied from here.
            LabeledContent(L("1. Routine", "1. Routine")) {
                HStack {
                    Button(L("Copy prompt", "Prompt kopieren")) { Task { await copyPrompt() } }
                    Button(L("Open Claude routines", "Claude-Routinen öffnen")) {
                        NSWorkspace.shared.open(URL(string: "https://claude.ai/code/routines")!)
                    }
                }
            }
            // The steps on claude.ai, on screen and not only in a tooltip.
            VStack(alignment: .leading, spacing: 2) {
                Text(L("a. New routine: attach your repos, paste the prompt.", "a. Neue Routine: Repos anhängen, Prompt einfügen."))
                Text(L("b. Trigger › + › API › Generate token.", "b. Unter Trigger › + › API: Generate token."))
                Text(L("c. Copy the routine ID and the token into the fields below.", "c. Routinen-ID und Token unten eintragen."))
            }
            .font(.caption).foregroundStyle(.secondary)

            // 2. Its id and API token. The token goes to the keychain through the script's stdin.
            HStack {
                TextField(L("Routine ID", "Routinen-ID"), text: $routineId, prompt: Text("trig_…"))
                Button(L("Save", "Speichern")) { Task { await saveRoutine() } }
                    .disabled(!Self.looksLikeRoutine(routineId) || busy)
                    .help(busy ? L("Wait for the running step.", "Auf den laufenden Schritt warten.")
                               : L("A routine ID starts with trig_ and has no spaces.", "Eine Routinen-ID beginnt mit trig_ und hat keine Leerzeichen."))
                check(status?.routine != nil)
            }
            if !routineId.isEmpty, !Self.looksLikeRoutine(routineId) {
                Text(L("A routine ID starts with trig_ and has no spaces.", "Eine Routinen-ID beginnt mit trig_ und hat keine Leerzeichen.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                SecureField(L("API token", "API-Token"), text: $token, prompt: Text("sk-ant-…"))
                Button(L("Save", "Speichern")) { Task { await saveToken() } }
                    .disabled(!Self.looksLikeToken(token) || busy)
                    .help(busy ? L("Wait for the running step.", "Auf den laufenden Schritt warten.")
                               : L("An API token starts with sk-ant- and has no spaces.", "Ein API-Token beginnt mit sk-ant- und hat keine Leerzeichen."))
                check(status?.token == true)
            }
            // A typed token does not wait in memory after the panel is closed.
            .onDisappear { token = "" }
            if !token.isEmpty, !Self.looksLikeToken(token) {
                Text(L("An API token starts with sk-ant- and has no spaces.", "Ein API-Token beginnt mit sk-ant- und hat keine Leerzeichen.")).font(.caption).foregroundStyle(.secondary)
            }

            // 3. Every 10 minutes through launchd, also while the app is closed.
            Toggle(L("3. Check automatically (every \(status?.everyMinutes ?? 10) minutes)", "3. Automatisch prüfen (alle \(status?.everyMinutes ?? 10) Minuten)"), isOn: Binding(
                get: { status?.scheduled ?? false },
                set: { on in Task {
                    // Every 10 minutes build logs may go to the cloud routine: the same check as "Run now".
                    let m = status?.everyMinutes ?? 10   // the interval picked below, not always 10
                    if on, !(await OwnerCheck.confirm(L("send build logs to your Claude routine every \(m) minutes", "Build-Logs alle \(m) Minuten an deine Claude-Routine senden"))) { return }
                    await run(["autofix", "schedule", on ? "on" : "off"]) } }))
                .disabled(!ready || busy)
            if let s = status, s.scheduled, !s.pathMissing.isEmpty {
                PathMissingLine(missing: s.pathMissing, busy: busy) { Task { await run(["autofix", "schedule", "on"]) } }
            }
            // How often, and the caps per 24 h: `deploys autofix schedule on <interval>` and `deploys autofix limits`.
            Picker(L("Check every", "Prüfen alle"), selection: Binding(
                get: { status?.everyMinutes ?? 10 },
                set: { m in Task { await run(["autofix", "schedule", "on", "\(m)m"]) } })) {
                ForEach(AutofixChoice.minutes(including: status?.everyMinutes), id: \.self) { m in
                    Text(m % 60 == 0 ? L("\(m / 60) h", "\(m / 60) Std.") : L("\(m) minutes", "\(m) Minuten")).tag(m)
                }
            }
            .disabled(busy || status?.scheduled != true)
            .help(L("Switch the check on first; the interval is kept in autofix-schedule.json.",
                    "Zuerst die Prüfung einschalten; das Intervall steht in autofix-schedule.json."))
            CapRow(title: L("Hand-overs per project and 24 h", "Übergaben pro Projekt und 24 h"), value: status?.limits?.perProject,
                   fromEnv: status?.limits?.perProjectFromEnv == true, busy: busy) { n in
                Task { await run(["autofix", "limits", "perProject", String(n)]) }
            }
            CapRow(title: L("Hand-overs per account and 24 h", "Übergaben pro Konto und 24 h"), value: status?.limits?.perDay,
                   fromEnv: status?.limits?.perDayFromEnv == true, busy: busy) { n in
                Task { await run(["autofix", "limits", "perDay", String(n)]) }
            }

            HStack {
                Button(L("Test (sends nothing)", "Testen (sendet nichts)")) { Task { await run(["autofix", "--dry-run"], show: true) } }
                    .disabled(busy)
                // One hand-over at a time: a row's "Fix with Claude" holds the script's lock too.
                Button(L("Run now", "Jetzt ausführen")) { confirmRun = true }
                    .disabled(!ready || busy || !store.autofixRunning.isEmpty)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let readError {
                ErrorText(L("Could not read the autofix status: ", "Autofix-Status nicht lesbar: ") + Demo.scrub(readError, items: items))
            }
            if let message = job.message {
                if job.failed { ErrorText(Demo.scrub(message, items: items)) }
                else { Text(Demo.scrub(message, items: items)).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary) }
            }

            if let fires = status?.fires, !fires.isEmpty {
                // The last ten only, newest first; the title says so.
                let shown = min(fires.count, 10)
                DisclosureGroup(shown < fires.count ? L("Last hand-overs (\(shown) of \(fires.count))", "Letzte Übergaben (\(shown) von \(fires.count))")
                                                    : L("Last hand-overs (\(fires.count))", "Letzte Übergaben (\(fires.count))")) {
                    if fires.count > 10 {
                        Button(showAllFires ? L("Show fewer", "Weniger zeigen") : L("Show all \(fires.count)", "Alle \(fires.count) zeigen")) { showAllFires.toggle() }.buttonStyle(.link)
                    }
                    ForEach(Self.newestFirst(fires, limit: showAllFires ? fires.count : 10)) { f in
                        HStack {
                            Text(uiRelative(Date(timeIntervalSince1970: f.at)))
                                .foregroundStyle(.secondary)
                                .help(uiDate(Date(timeIntervalSince1970: f.at), date: .abbreviated, time: .shortened))
                            Text(Demo.mask(f.project))
                            Spacer()
                            if f.status == "failed" { Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.dangerText).accessibilityHidden(true) }
                            if f.tries > 1 { Text(L("\(f.tries). try", "\(f.tries). Versuch")).foregroundStyle(.secondary) }
                            Text(Self.label(f)).foregroundStyle(f.status == "failed" ? Color.dangerText : Color.secondary)
                                .help(f.error.map { Demo.scrub(LogTools.maskSecrets($0), items: items) } ?? "")
                            if let n = f.prNumber, let s = f.prUrl, let url = URL(string: s), !Demo.on {
                                Button("PR #\(n)") { SafeLink.open(url) }.buttonStyle(.link)
                            }
                            if let args = Self.mergeArgs(f), !Demo.on {
                                MergeFixButton(args: args, busy: busy) { mergeAsk = f }
                            }
                            if let s = f.session, let url = URL(string: s), !Demo.on {
                                Button(L("Session", "Sitzung")) { SafeLink.open(url) }.buttonStyle(.link)
                            }
                        }
                        .font(.caption)
                        // One VoiceOver stop per handover; the PR and session links stay reachable as actions.
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        } header: {
            Text("Autofix")
        }
        .task {
            // While the settings are open: hand-overs that happen in the background show up without closing and opening again.
            while !Task.isCancelled {
                if !busy { await reload() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .confirmationDialog(L("Send build logs to your Claude routine?", "Build-Logs an deine Claude-Routine senden?"), isPresented: $confirmRun, titleVisibility: .visible) {
            Button(L("Run now", "Jetzt ausführen")) { Task {
                guard await OwnerCheck.confirm(L("send build logs to your Claude routine", "Build-Logs an deine Claude-Routine senden")) else { return }
                await run(["autofix"], show: true) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Failed builds' logs go to the cloud routine, which may open a pull request. Nothing is merged or deployed by it. Use Test to see which projects would be sent.",
                   "Die Logs fehlgeschlagener Builds gehen an die Cloud-Routine, die einen Pull Request öffnen kann. Gemergt oder deployt wird dadurch nichts. Mit Testen siehst du, welche Projekte gesendet würden.")
                 + Self.failedLine(items.filter(\.failed).map { Demo.mask($0.name) }))
        }
        .confirmationDialog(L("Merge fix PR #\(mergeAsk?.prNumber ?? 0)?", "Fix-PR #\(mergeAsk?.prNumber ?? 0) mergen?"),
                            isPresented: Binding(get: { mergeAsk != nil }, set: { if !$0 { mergeAsk = nil } }), titleVisibility: .visible, presenting: mergeAsk) { f in
            Button(L("Merge", "Mergen")) { Task {
                guard let args = Self.mergeArgs(f), await OwnerCheck.confirm(L("merge a fix pull request", "einen Fix-Pull-Request mergen")) else { return }
                await run(args + ["--yes"], show: true) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { f in
            Text(L("Its checks are green and it is small. If the build of \(f.project) is still failed after the merge, autofix deploys it.",
                   "Die Checks sind grün und die Änderung ist klein. Schlägt der Build von \(f.project) nach dem Merge noch fehl, deployt Autofix ihn."))
        }
    }

    /// `autofix merge` for a hand-over whose fix PR is open; the script checks green and small. Pure.
    static func mergeArgs(_ f: AutofixReport.Fire) -> [String]? {
        guard f.prState == "open", let n = f.prNumber, let p = f.platform else { return nil }
        return ["autofix", "merge", p, f.project, "--pr", String(n)]
    }

    private func check(_ ok: Bool) -> some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? Color.good : .secondary)
            .accessibilityLabel(Self.savedLabel(ok))
    }

    /// The projects whose build fails now, under the "Run now" question; empty without one.
    static func failedLine(_ names: [String]) -> String {
        guard !names.isEmpty else { return "" }
        let more = names.count > 8 ? L(" and \(names.count - 8) more", " und \(names.count - 8) weitere") : ""
        return "\n\n" + L("Failing now: ", "Gerade fehlgeschlagen: ") + names.prefix(8).joined(separator: ", ") + more
    }

    /// What VoiceOver says for the saved / not saved mark.
    static func savedLabel(_ ok: Bool) -> String { ok ? L("Saved", "Gespeichert") : L("Not saved", "Nicht gespeichert") }

    /// The newest `limit` hand-overs, newest first. The list usually comes in time order already: that is one pass, no sort.
    static func newestFirst(_ fires: [AutofixReport.Fire], limit: Int) -> [AutofixReport.Fire] {
        let asc = zip(fires, fires.dropFirst()).allSatisfy { $0.at <= $1.at }
        let ordered = asc ? Array(fires.reversed()) : fires.sorted { $0.at > $1.at }
        return Array(ordered.prefix(limit))
    }

    static func label(_ f: AutofixReport.Fire) -> String {
        if let r = f.redeployedSha { return L("fix deployed", "Fix deployt") + " (\(r.prefix(7)))" }
        if let r = f.mergedSha { return L("fix merged, ready to deploy", "Fix gemergt, bereit zum Deployen") + " (\(r.prefix(7)))" }
        // The PR's state says more than "session started".
        switch f.prState {
        case "open": return f.done ? L("green again, fix PR still open", "wieder grün, Fix-PR noch offen") : L("fix PR open", "Fix-PR offen")
        case "closed": return L("fix PR closed unmerged", "Fix-PR ungemergt geschlossen")
        default: break
        }
        if f.done { return L("green again", "wieder grün") }
        switch f.status {
        case "fired": return L("session started", "Sitzung gestartet")
        case "pending": return L("starting", "startet")
        case "unsupported": return L("not supported (GitHub only)", "nicht unterstützt (nur GitHub)")
        case "ratelimited": return L("waiting (rate limit)", "wartet (Rate-Limit)")
        case "skipped": return L("fix failed too", "Fix ebenfalls fehlgeschlagen")
        case "failed": return L("could not start", "Start fehlgeschlagen")
        default: return unknownCode(f.status, L("status", "Status"))
        }
    }

    private func reload() async {
        do {
            status = try await Tool.json(["autofix", "status"], as: AutofixReport.self, timeout: 20)
            readError = nil
        } catch { readError = LogTools.maskSecrets(error.localizedDescription) }
        if routineId.isEmpty, let r = status?.routine { routineId = r }
    }

    private func copyPrompt() async {
        let text: String
        do {
            guard let t = String(data: try await Tool.run(["autofix", "prompt"], timeout: 10), encoding: .utf8), !t.isEmpty else {
                job.say(L("The prompt came back empty.", "Der Prompt kam leer zurück."), failed: true); return
            }
            text = t
        } catch {
            job.say(L("Could not copy the prompt: ", "Prompt ließ sich nicht kopieren: ") + error.localizedDescription, failed: true); return
        }
        Pasteboard.copy(text)
        job.say(L("Prompt copied. Paste it into the new routine.", "Prompt kopiert. Füge ihn in die neue Routine ein."))
    }

    private func saveRoutine() async { await run(["autofix", "routine", routineId.trimmingCharacters(in: .whitespaces)]) }

    /// As `saveToken` sends it: a space or line break that came along with the paste does not count.
    static func looksLikeToken(_ s: String) -> Bool { shaped(s, after: "sk-ant-") }
    static func looksLikeRoutine(_ s: String) -> Bool { shaped(s, after: "trig_") }
    /// The prefix, then letters, digits, "-" and "_" only: a pasted sentence or half a line is not taken.
    private static func shaped(_ s: String, after prefix: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).range(of: "^" + prefix + "[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    private func saveToken() async {
        await job.run {
            _ = try await Tool.run(["autofix", "set-token"], stdin: token.trimmingCharacters(in: .whitespacesAndNewlines), timeout: 20)
            token = ""
            return L("Token saved in the keychain.", "Token im Schlüsselbund gespeichert.")
        } then: {
            await reload()
        }
    }

    /// A script call; with `show` its output is shown under the buttons.
    private func run(_ args: [String], show: Bool = false) async {
        // A real hand-over takes the script's lock: the rows wait for it (Store.autofixBusy).
        let handsOver = args == ["autofix"]
        if handsOver { store.autofixRunning.insert(Store.autofixAllKey) }
        defer { if handsOver { store.autofixRunning.remove(Store.autofixAllKey) } }
        await job.run {
            // A platform error may carry a token: masked before it is shown (IDEEN-11 213).
            let out = try await ScriptJob.output(args, timeout: 300)
            return show ? (out.isEmpty ? L("Nothing to do: no failed build.", "Nichts zu tun: kein fehlgeschlagener Build.") : out) : (out.isEmpty ? nil : out)
        } then: {
            await reload()
            // The rows show the new hand-over now, not at the next refresh (a dry run changes nothing).
            if !args.contains("--dry-run") { await store.loadAgentStatus() }
        }
    }
}

/// "Merge", shown only once the script's dry run says this PR is green and small.
private struct MergeFixButton: View {
    let args: [String]
    let busy: Bool
    let ask: () -> Void
    @State private var ready = false

    var body: some View {
        Group {
            if ready { Button(L("Merge", "Mergen"), action: ask).buttonStyle(.link).disabled(busy) }
            else { Color.clear.frame(width: 0, height: 0) }
        }
        .task(id: args) { ready = (try? await Tool.run(args + ["--dry-run"], timeout: 60)) != nil }
    }
}
