// Deploy Center — Settings > Deploy & guard > Autoship: deploy by itself, but only when every waiting
// commit matches one of your patterns. The settings are ~/.config/deploys/autoship.json; the checks and
// the deploys are `deploys autoship` (lib/autoship.sh) with its launchd job. Auto-deploy at the host
// stays off. Off until switched on; with no patterns nothing is deployed.

import SwiftUI

/// One line of `deploys autoship run --dry-run --json`.
struct AutoshipDryRow: Decodable, Identifiable, Equatable {
    let project: String
    let deploy: Bool
    let code: String
    let reason: String
    var id: String { project }

    /// The JSON lines of the output, in order; lines that are not a project's answer are left out.
    static func parse(_ text: String) -> [AutoshipDryRow] {
        text.split(whereSeparator: \.isNewline).compactMap { try? JSONDecoder().decode(AutoshipDryRow.self, from: Data($0.utf8)) }
    }
}

struct AutoshipConfig: Equatable {
    var projects: [String] = []        // "vercel/<name>"
    var patterns: [String] = []        // regular expressions on the full commit message
    var intervalMinutes = 15
    var quietMinutes = 10
    var maxPerDay = 3
    var notify = true

    static var url: URL {
        let dir = ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
        return dir.appendingPathComponent("autoship.json")
    }

    /// One pattern per line; empty lines are dropped (an empty pattern would match every commit).
    static func lines(_ s: String) -> [String] {
        s.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Why this cannot be saved, or nil.
    var problem: String? {
        for p in patterns where (try? NSRegularExpression(pattern: p)) == nil {
            return L("Not a valid regular expression: \(p)", "Kein gültiger regulärer Ausdruck: \(p)")
        }
        // The script tests with jq, which does not know the inline flag w.
        for p in patterns where Self.hasWordFlag(p) {
            return L("The deploys script does not know the flag (?w): \(p)", "Das deploys-Skript kennt das Flag (?w) nicht: \(p)")
        }
        return nil
    }

    /// Valid here and for jq, but read differently there: \h, \R and \N{…} stand for themselves in the script.
    var warning: String? {
        for p in patterns where Self.approvesEverything(p) {
            return L("This pattern approves every commit: \(p)", "Dieses Muster gibt jeden Commit frei: \(p)")
        }
        for p in patterns {
            // Escaped backslashes are taken out first, so "\\h" does not count.
            let plain = p.replacingOccurrences(of: "\\\\", with: "")
            for escape in ["\\h"] where plain.contains(escape) {
                return L("The deploys script reads \(escape) as a plain letter: \(p)", "Das deploys-Skript liest \(escape) als gewöhnlichen Buchstaben: \(p)")
            }
        }
        return nil
    }

    /// A pattern that matches the empty text and a few unlike ones ("." , ".*", "^"): it would approve every commit.
    static func approvesEverything(_ p: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) else { return false }  // jq (Oniguruma): ^ and $ are line anchors
        return ["a", "fix: typo in README", "Zq 7!\u{00E4}\n--"].allSatisfy {
            re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
        }
    }

    private static func hasWordFlag(_ p: String) -> Bool {
        p.replacingOccurrences(of: "\\\\", with: "").replacingOccurrences(of: "\\(", with: "")
            .range(of: #"\(\?[imsx-]*w"#, options: .regularExpression) != nil
    }

    /// True when `new` can deploy something `old` could not: saving that while autoship is on asks for the owner check.
    static func widens(from old: AutoshipConfig, to new: AutoshipConfig) -> Bool {
        !Set(new.projects).subtracting(old.projects).isEmpty || !Set(new.patterns).subtracting(old.patterns).isEmpty
            || new.maxPerDay > old.maxPerDay || new.quietMinutes < old.quietMinutes
    }

    static func parse(_ data: Data?) -> AutoshipConfig {
        var c = AutoshipConfig()
        guard let data, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return c }
        c.projects = (o["projects"] as? [Any])?.compactMap { $0 as? String } ?? []
        c.patterns = ((o["patterns"] as? [Any])?.compactMap { $0 as? String } ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        // The same limits as the script (autoship_config).
        func num(_ k: String, _ d: Int, _ lo: Int, _ hi: Int) -> Int { (o[k] as? NSNumber).map { min(max($0.intValue, lo), hi) } ?? d }
        c.intervalMinutes = num("intervalMinutes", 15, 5, 1440)
        c.quietMinutes = num("quietMinutes", 10, 0, 1440)
        c.maxPerDay = num("maxPerDay", 3, 0, 50)
        c.notify = o["notify"] as? Bool ?? true
        return c
    }

    /// The file's text; keys of `old` the app does not know are kept.
    func encoded(over old: Data?) throws -> Data {
        var o = old.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        o["projects"] = projects; o["patterns"] = patterns
        o["intervalMinutes"] = intervalMinutes; o["quietMinutes"] = quietMinutes; o["maxPerDay"] = maxPerDay
        o["notify"] = notify
        var d = try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        d.append(0x0A)
        return d
    }

    static func load() -> AutoshipConfig { parse(try? Data(contentsOf: url)) }
    /// The file exists but is no JSON object: the defaults on screen are not what is on disk.
    static var fileUnreadable: Bool { DeployWindowConfig.unreadable(try? Data(contentsOf: url)) }
    /// An error text when it failed; a file that is not valid JSON is never written over.
    func save() -> String? {
        if let p = problem { return p }
        let old = try? Data(contentsOf: Self.url)
        if DeployWindowConfig.unreadable(old) {
            return L("autoship.json is not valid JSON; nothing was changed. Fix it by hand first.",
                     "autoship.json ist kein gültiges JSON; es wurde nichts geändert. Erst von Hand korrigieren.")
        }
        do { try PrivateFile.write(try encoded(over: old), to: Self.url); return nil }
        catch { return error.localizedDescription }
    }
}

/// Type a commit title and see whether the patterns on screen approve it, tested by jq with the
/// expression the script uses (lib/autoship.sh): read the same way as at deploy time.
struct AutoshipPatternTest: View {
    let patterns: [String]
    @State private var title = ""
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(L("Try a commit title", "Commit-Titel ausprobieren"), text: $title).textFieldStyle(.roundedBorder)
            if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: title + "\n" + patterns.joined(separator: "\n")) {
            result = nil
            guard !title.isEmpty, !patterns.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            guard let jq = await ClaudeEnv.find("jq", overrideKey: "jqPath", candidates: ["/opt/homebrew/bin/jq", "/usr/local/bin/jq", "/usr/bin/jq"]) else {
                result = L("jq was not found.", "jq wurde nicht gefunden."); return
            }
            let answer = await Self.matches(jq: jq, message: title, patterns: patterns)
            if Task.isCancelled { return }
            switch answer {
            case true?: result = L("Approved: a pattern matches.", "Freigegeben: Ein Muster passt.")
            case false?: result = L("Not approved: no pattern matches.", "Nicht freigegeben: Kein Muster passt.")
            case nil: result = L("jq could not read a pattern.", "jq konnte ein Muster nicht lesen.")
            }
        }
    }

    /// Nil when jq did not answer (a pattern it cannot read).
    static func matches(jq: String, message: String, patterns: [String]) async -> Bool? {
        guard let list = try? JSONSerialization.data(withJSONObject: patterns) else { return nil }
        let json = String(decoding: list, as: UTF8.self)
        return await Task.detached(priority: .userInitiated) { () -> Bool? in
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: jq)
            p.arguments = ["-n", "--arg", "m", message, "--argjson", "pats", json, "[$pats[] as $p | $m | test($p)] | any"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return nil }
            // A pattern with endless backtracking must not hang this for good: jq is stopped after 5 seconds.
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        }.value
    }
}

struct AutoshipStatus: Decodable {
    let scheduled: Bool
    let runs: [Run]
    let pathMissing: [String]
    struct Run: Decodable, Identifiable {
        let at: Double
        let project: String
        let code: String
        let detail: String
        let reason: String
        var id: String { "\(project)-\(code)-\(at)" }

        /// What happened, or why it waits.
        var text: String {
            let waits = L("waiting because ", "wartet, weil ")
            switch code {
            case "deploy": return L("deploy started (approved commits: ", "Deploy gestartet (freigegebene Commits: ") + detail + ")"
            case "failed": return L("the deploy did not start (\(detail)); not tried again by itself", "der Deploy ist nicht gestartet (\(detail)); wird nicht von selbst wiederholt")
            case "nothing-waits": return L("nothing waits", "nichts wartet")
            case "building": return waits + L("a build is running", "ein Build läuft")
            case "no-patterns": return waits + L("no patterns are set", "keine Muster eingetragen sind")
            case "bad-pattern": return waits + L("this pattern is not a valid regular expression: \(detail)", "dieses Muster kein gültiger regulärer Ausdruck ist: \(detail)")
            case "blocked": return waits + L("the preview says no: \(detail)", "die Vorschau abrät: \(detail)")
            case "incomplete": return waits + L("not all waiting commits could be checked", "nicht alle wartenden Commits geprüft werden konnten")
            case "unmatched": return waits + L("a commit matches no pattern (\(detail))", "ein Commit auf kein Muster passt (\(detail))")
            case "quiet": return waits + L("of the quiet time (\(detail) min left)", "die Ruhezeit läuft (noch \(detail) Min)")
            case "already-tried": return waits + L("\(detail) was already started once", "\(detail) schon einmal gestartet wurde")
            case "rolled-back": return waits + L("\(detail) was rolled back", "\(detail) zurückgerollt wurde")
            case "limit": return waits + L("the limit of \(detail) deploys a day is reached", "die Grenze von \(detail) Deploys am Tag erreicht ist")
            case "not-checkable": return waits + L("it cannot be checked: ", "es nicht prüfbar ist: ") + reason
            case "error": return L("the check failed: ", "die Prüfung ist fehlgeschlagen: ") + reason
            default: return reason
            }
        }
    }
}

struct AutoshipSettings: View {
    @State private var showAllRuns = false
    @State private var projectFilter = ""
    /// The last "Check now", one row per project (nothing was deployed).
    @State private var dryRows: [AutoshipDryRow] = []
    @ObservedObject var store: Store
    @AppStorage("demoMode") private var demoMode = false
    // Read from the file when the pane appears (.task below), not on every init of the view.
    @State private var config = AutoshipConfig()
    @State private var saved = AutoshipConfig()
    @State private var patternText = ""
    @State private var status: AutoshipStatus?
    @State private var readError: String?
    @State private var fileBad = false
    @State private var saveError: String?
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false

    private var dirty: Bool { config != saved }

    /// The projects that can be chosen: those that can be deployed from a repo, plus any already in the file.
    private var choices: [String] {
        let known = Platform.allCases.flatMap { store.items[$0] ?? [] }
            .filter { $0.deployable && $0.repo != nil }.map { "\($0.platform.cli)/\($0.name)" }
        return Array(Set(known).union(config.projects)).sorted()
    }

    private func shown(_ key: String) -> String {
        guard Demo.on, let slash = key.firstIndex(of: "/") else { return key }
        return String(key[...slash]) + Demo.mask(String(key[key.index(after: slash)...]))
    }

    var body: some View {
        Section {
            Text(L("Deploys by itself, from this Mac, but only when every waiting commit matches one of your patterns, the preview says ok, nothing blocks it and the daily limit is not reached. Auto-deploy at the host stays off.",
                   "Deployt von selbst, von diesem Mac aus, aber nur wenn jeder wartende Commit auf eines deiner Muster passt, die Vorschau ok sagt, nichts blockiert und die Tagesgrenze nicht erreicht ist. Auto-Deploy beim Anbieter bleibt aus."))
                .font(.caption).foregroundStyle(.secondary)

            Toggle(L("Deploy when only approved commits wait", "Automatisch deployen, wenn nur freigegebene Commits warten"), isOn: Binding(
                get: { status?.scheduled ?? false },
                set: { on in Task {
                    if on, !(await OwnerCheck.confirm(L("let it deploy by itself", "es selbst deployen lassen"))) { return }
                    await run(["autoship", on ? "on" : "off"])
                } }))
                // Switching off always works; switching on waits until what is on screen is saved.
                .disabled(busy || status == nil || (dirty && status?.scheduled != true))
            if dirty && status?.scheduled != true {
                Text(L("Save first; then it can be switched on.", "Erst sichern, dann lässt es sich einschalten.")).font(.caption).foregroundStyle(.secondary)
            }
            if let s = status, s.scheduled, !s.pathMissing.isEmpty {
                PathMissingLine(missing: s.pathMissing, busy: busy) { Task { await run(["autoship", "on"]) } }
            }
            if saved.projects.isEmpty || saved.patterns.isEmpty {
                Text(L("Nothing is deployed until at least one project and one pattern are saved.",
                       "Deployt wird erst, wenn mindestens ein Projekt und ein Muster gespeichert sind."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }

            DisclosureGroup(L("Projects (\(config.projects.count) chosen)", "Projekte (\(config.projects.count) gewählt)")) {
                if choices.isEmpty {
                    Text(L("No project with a repo has been read yet.", "Noch kein Projekt mit Repo gelesen.")).font(.caption).foregroundStyle(.secondary)
                }
                if choices.count > 6 {
                    TextField(L("Search projects", "Projekte suchen"), text: $projectFilter).textFieldStyle(.roundedBorder)
                }
                let visible = projectFilter.isEmpty ? choices : choices.filter { shown($0).localizedCaseInsensitiveContains(projectFilter) }
                HStack {
                    // Only a selection on screen: nothing is deployed until it is saved (and, with the job on, the owner check passed).
                    Button(L("Choose all shown", "Alle angezeigten wählen")) { config.projects = Array(Set(config.projects).union(visible)).sorted() }
                        .disabled(visible.isEmpty)
                    Button(L("Choose none", "Keine wählen")) { config.projects = [] }.disabled(config.projects.isEmpty)
                }
                .buttonStyle(.link).font(.caption)
                ForEach(visible, id: \.self) { key in
                    Toggle(shown(key), isOn: Binding(
                        get: { config.projects.contains(key) },
                        set: { on in config.projects = on ? (config.projects + [key]).sorted() : config.projects.filter { $0 != key } }))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("Approved commit messages (one regular expression per line)", "Freigegebene Commit-Nachrichten (ein regulärer Ausdruck je Zeile)"))
                TextEditor(text: Binding(get: { patternText }, set: { patternText = $0; config.patterns = AutoshipConfig.lines($0) }))
                    .font(.body.monospaced()).frame(minHeight: 70)
                    .accessibilityLabel(L("Patterns for approved commit messages", "Muster für freigegebene Commit-Nachrichten"))
                Text(L("Tested on the whole message; ^ is its start. Examples: ^docs:   or   Approved-by: release-bot. No patterns: nothing is deployed.",
                       "Geprüft wird die ganze Nachricht; ^ ist ihr Anfang. Beispiele: ^docs:   oder   Approved-by: release-bot. Ohne Muster wird nichts deployt."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(L("Whoever can write a commit message can match a pattern: use this only where you trust everyone who can merge.",
                       "Wer eine Commit-Nachricht schreiben kann, kann ein Muster treffen: nur nutzen, wo du allen traust, die mergen dürfen."))
                    .font(.caption).foregroundStyle(.secondary)
                AutoshipPatternTest(patterns: config.patterns)
            }

            picker(L("Check every", "Prüfen alle"), [5, 10, 15, 30, 60], $config.intervalMinutes) { L("\($0) min", "\($0) Min") }
            picker(L("Quiet time after the last commit", "Ruhezeit nach dem letzten Commit"), [0, 5, 10, 20, 30, 60], $config.quietMinutes) { L("\($0) min", "\($0) Min") }
            picker(L("At most per project and day", "Höchstens je Projekt und Tag"), [0, 1, 2, 3, 5, 10], $config.maxPerDay) { $0 == 0 ? L("0 (never: nothing deploys)", "0 (nie: nichts wird deployt)") : "\($0)" }
            Toggle(L("Notify on a deploy or an error", "Mitteilung bei Deploy oder Fehler"), isOn: $config.notify)

            if fileBad {
                ErrorText(L("autoship.json is not valid JSON, so the values here are the defaults, not what is in the file. Fix it by hand first.",
                            "autoship.json ist kein gültiges JSON; die Werte hier sind die Standardwerte, nicht der Inhalt der Datei. Erst von Hand korrigieren."))
            }
            // The patterns are compiled once per redraw, not three times.
            let problem = config.problem
            if let p = problem { ErrorText(p) }
            else if let saveError { ErrorText(saveError) }
            if problem == nil, let w = config.warning { Text(w).font(.caption).foregroundStyle(Color.warningText) }
            HStack {
                Button(L("Save", "Sichern")) { Task { await save() } }.disabled(!dirty || problem != nil || busy)
                Button(L("Revert", "Zurücksetzen")) { config = saved; patternText = saved.patterns.joined(separator: "\n"); saveError = nil }.disabled(!dirty)
                Spacer()
                Button(L("Check now (deploys nothing)", "Jetzt prüfen (deployt nichts)")) { Task { await runDry() } }
                    .disabled(busy || dirty)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let readError {
                ErrorText(L("Could not read the autoship status: ", "Autoship-Status nicht lesbar: ") + Demo.scrub(readError, items: allItems))
            }
            if !dryRows.isEmpty {
                // One line per project: what the check says and why (a table, not the script's raw lines).
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(dryRows) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(shown(r.project)).font(.caption.weight(.semibold))
                            Text(r.deploy ? L("would deploy: ", "würde deployen: ") + Demo.scrub(r.reason, items: allItems) : Demo.scrub(r.reason, items: allItems))
                                .font(.caption).foregroundStyle(r.deploy ? Color.successText : (r.code == "error" ? Color.warningText : Color.secondary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let message {
                if failed { ErrorText(message) }
                else { Text(message).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary) }
            }

            if let runs = status?.runs, !runs.isEmpty {
                DisclosureGroup(L("Last runs", "Letzte Läufe")) {
                    if runs.count > 20 {
                        Button(showAllRuns ? L("Show fewer", "Weniger zeigen") : L("Show all \(runs.count)", "Alle \(runs.count) zeigen")) { showAllRuns.toggle() }.buttonStyle(.link)
                    }
                    ForEach(Array(runs.prefix(showAllRuns ? runs.count : 20).enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(shown(r.project) + " · " + uiDate(Date(timeIntervalSince1970: r.at), date: .abbreviated, time: .shortened))
                            Text(Demo.scrub(r.text, items: allItems)).foregroundStyle(r.code == "failed" || r.code == "error" ? Color.warningText : .secondary)
                        }
                        .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } header: {
            Text(L("Autoship", "Auto-Deploy für freigegebene Commits"))
        }
        .task {
            // Changed by hand or by the CLI while Settings stays open: read again, unless edits wait to be saved.
            await FileStamp.watch(AutoshipConfig.url) {
                if !dirty { let fresh = AutoshipConfig.load(); config = fresh; saved = fresh; patternText = fresh.patterns.joined(separator: "\n") }
            }
        }
        .task {
            // Changed by hand or by the CLI while Settings was closed: read again, unless edits wait to be saved.
            fileBad = AutoshipConfig.fileUnreadable
            if !dirty { let fresh = AutoshipConfig.load(); config = fresh; saved = fresh; patternText = fresh.patterns.joined(separator: "\n") }
            await reload()
        }
    }

    private var allItems: [Item] { Platform.allCases.flatMap { store.items[$0] ?? [] } }

    /// The fixed choices plus a value set by hand, so the picker never shows an empty selection.
    private func picker(_ title: String, _ base: [Int], _ value: Binding<Int>, _ label: @escaping (Int) -> String) -> some View {
        Picker(title, selection: value) {
            ForEach(Array(Set(base + [value.wrappedValue])).sorted(), id: \.self) { n in Text(label(n)).tag(n) }
        }
    }

    private func save() async {
        let on = status?.scheduled == true
        if on, AutoshipConfig.widens(from: saved, to: config),
           !(await OwnerCheck.confirm(L("let it deploy more by itself", "mehr selbst deployen lassen"))) { return }
        saveError = config.save()
        guard saveError == nil else { return }
        let newInterval = config.intervalMinutes != saved.intervalMinutes
        saved = config
        // The job holds the interval: written again when it changed.
        if on && newInterval { await run(["autoship", "on"]) }
    }

    private func reload() async {
        do {
            status = try await Tool.json(["autoship", "status", "--json"], as: AutoshipStatus.self, timeout: 20)
            readError = nil
        } catch { readError = error.localizedDescription }
    }

    /// `deploys autoship run --dry-run --json`: one JSON line per project. Anything that is not such a line is shown as text.
    private func runDry() async {
        busy = true; defer { busy = false }
        dryRows = []; message = nil
        do {
            let out = String(data: try await Tool.run(["autoship", "run", "--dry-run", "--json"], timeout: 300), encoding: .utf8) ?? ""
            dryRows = AutoshipDryRow.parse(out)
            if dryRows.isEmpty {
                let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
                message = t.isEmpty ? nil : Demo.scrub(LogTools.maskSecrets(t), items: allItems)
            }
            failed = false
        } catch { message = Demo.scrub(LogTools.maskSecrets(error.localizedDescription), items: allItems); failed = true }
        await reload()
    }

    private func run(_ args: [String], show: Bool = false) async {
        busy = true; defer { busy = false }
        dryRows = []
        do {
            let out = String(data: try await Tool.run(args, timeout: 300), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            message = show && !out.isEmpty ? Demo.scrub(LogTools.maskSecrets(out), items: allItems) : nil
            failed = false
        } catch { message = Demo.scrub(LogTools.maskSecrets(error.localizedDescription), items: allItems); failed = true }
        await reload()
    }
}
