// Deploy Center — Settings > Deploy & guard: every automatic part with its switch, so nothing has to be done by hand in a
// launchd file or a JSON file. The automatic deploy (off, every 15/30/60 minutes, or daily at a time) reads
// `deploys schedule status --json`; the list of background jobs reads `deploys jobs --json` and switches one with
// `deploys jobs <name> on|off`. All of them are off until turned on here or in the terminal; this view only calls the script.

import SwiftUI
import AppKit

/// One row of `deploys jobs --json`. Every field but the name is optional, so an older or newer script still decodes.
struct BackgroundJob: Decodable, Identifiable, Equatable {
    let name: String
    let enabled: Bool?
    let deploys: Bool?
    let merges: Bool?
    let what: String?
    /// When the job's log was written last (seconds since 1970) and its last error line.
    var lastOutput: Double? = nil
    var lastError: String? = nil
    /// The log's last line: what the job did last (masked by the script).
    var lastLine: String? = nil
    var id: String { name }

    /// Jobs with a command that does one run at once. None of them deploys or merges.
    static let runNow = ["guard": ["guard"], "morning": ["morning"], "evening": ["evening"]]

    /// Whole days since a switched-on job wrote anything, from 7 on (a job that runs and says nothing for a week is probably stuck); else nil.
    func silentDays(now: Date = Date()) -> Int? {
        guard enabled == true, let t = lastOutput else { return nil }
        let days = Int((now.timeIntervalSince1970 - t) / 86_400)
        return days >= 7 ? days : nil
    }

    /// Which group a job is listed under in Settings: (sort order, title). A job this app does not know yet goes to "Other".
    var group: (order: Int, title: String) {
        switch name {
        case "deploy-every", "deploy-daily", "prepare", "autoship", "speed", "todo-auto", "loadguard", "guard", "env-diff":
            return (0, L("Deploy", "Deploy"))
        case let n where n.hasPrefix("deploy-daily-"):
            return (0, L("Deploy", "Deploy"))
        case "prs", "prs-cloud", "autofix", "autofix-persist", "live-errors-fix":
            return (1, L("Pull requests and fixes", "Pull Requests und Fixes"))
        case "repos", "repos-clean", "rescue", "clean", "clean-worktrees", "disk", "disk-daily", "settings-backup":
            return (2, L("Cleanup and backup", "Aufräumen und Sichern"))
        case "morning", "evening", "nightly", "tasks", "perf", "warn-archive", "night-queue", "logins-watch", "balances-watch", "live-errors", "site-walk":
            return (3, L("Reports and checks", "Berichte und Prüfungen"))
        case "cloud-move", "opus-saver", "claude-auto", "idle-archive", "wake", "codex", "dispatch":
            return (4, "Claude")
        default:
            return (5, L("Other", "Weitere"))
        }
    }

    /// The jobs by group, groups in a fixed order, each keeping the order of the list.
    static func grouped(_ jobs: [BackgroundJob]) -> [BackgroundJobGroup] {
        let orders = Set(jobs.map { $0.group.order }).sorted()
        return orders.compactMap { o in
            let mine = jobs.filter { $0.group.order == o }
            return mine.first.map { BackgroundJobGroup(title: $0.group.title, jobs: mine) }
        }
    }

    var lastRunText: String? {
        lastOutput.map { L("Last output ", "Letzte Ausgabe ") + uiDate(Date(timeIntervalSince1970: $0), date: .abbreviated, time: .shortened) }
    }

    /// The job in the app's language; a job this app does not know yet keeps the script's English text.
    var title: String {
        switch name {
        case "deploy-every": return L("Deploy changes every 15 min to 24 h", "Änderungen alle 15 Min. bis 24 Std. deployen")
        case "deploy-daily": return L("Deploy changes once a day", "Änderungen einmal am Tag deployen")
        case "prepare": return L("Prepare a deploy every morning", "Jeden Morgen einen Deploy vorbereiten")
        case "autoship": return L("Autoship (deploy matching commits by itself)", "Autoship (passende Commits selbst deployen)")
        case "speed": return L("Speed mode (parallel PR rounds, then deploy)", "Speed-Modus (parallele PR-Runden, dann deployen)")
        case "prs": return L("Pull requests: resolve and merge every 5 minutes", "Pull Requests: alle 5 Minuten lösen und mergen")
        case "autofix": return L("Autofix: hand failed builds to Claude", "Autofix: fehlgeschlagene Builds an Claude geben")
        case "tasks": return L("Scheduled Claude tasks", "Geplante Claude-Aufgaben")
        case "todo-auto": return L("Auto Claude: work through your open points", "Auto Claude: offene Punkte abarbeiten")
        case "live-errors": return L("Read the live errors every 15 minutes", "Live-Fehler alle 15 Minuten lesen")
        case "live-errors-fix": return L("Hand open live errors to Claude every hour", "Offene Live-Fehler jede Stunde an Claude geben")
        case "site-walk": return L("Walk every live site once a day", "Jede Live-Seite einmal am Tag durchgehen")
        case "guard": return L("Auto-deploy guard every 30 minutes", "Auto-Deploy-Wächter alle 30 Minuten")
        case "nightly": return L("Nightly check of every repo", "Nächtliche Prüfung aller Repos")
        case "morning": return L("Morning report", "Morgenbericht")
        case "evening": return L("Evening report", "Abendbericht")
        case "repos": return L("Keep checkouts on top of main", "Checkouts auf dem Stand von main halten")
        case "repos-clean": return L("Weekly cleanup of merged worktrees", "Wöchentliches Aufräumen gemergter Worktrees")
        case "rescue": return L("Rescue left-behind work to draft pull requests", "Liegengebliebene Arbeit in Entwurfs-PRs retten")
        case "clean": return L("Delete build folders when the disk is low", "Build-Ordner löschen, wenn die Platte voll wird")
        case "cloud-move": return L("Ask sessions that do not need this Mac to continue in the cloud", "Sitzungen, die den Mac nicht brauchen, bitten, in der Cloud weiterzumachen")
        case "opus-saver": return L("Ask Opus sessions to use Sonnet while the week's usage runs ahead", "Opus-Sitzungen um Sonnet bitten, solange der Wochenverbrauch zu hoch ist")
        case "claude-auto": return L("Switch Claude accounts by itself", "Claude-Konto selbst wechseln")
        case "idle-archive": return L("End waiting Claude sessions and queue them for archiving", "Wartende Claude-Sitzungen beenden und zum Archivieren vormerken")
        case "clean-worktrees": return L("Remove merged worktrees automatically", "Gemergte Worktrees automatisch entfernen")
        case "perf": return L("Perf agent (Mac status every minute)", "Perf-Agent (Mac-Status jede Minute)")
        case "disk": return L("Free caches when the disk is low", "Caches freigeben, wenn die Platte voll wird")
        case "disk-daily": return L("Daily cleanup of old Claude things", "Tägliches Aufräumen alter Claude-Dateien")
        case "wake": return L("Leave a \"weiter\" for stopped Claude sessions after the limit resets (does not start them)", "Stehen gebliebenen Claude-Sitzungen nach dem Limit-Reset ein „weiter“ hinterlegen (startet sie nicht)")
        case "env-diff": return L("Before a deploy: name differing production and preview variables", "Vor dem Deploy: abweichende Production- und Preview-Variablen nennen")
        case "warn-archive": return L("Warn when auto-archive is off in a Claude account", "Warnen, wenn Auto-Archiv in einem Claude-Konto aus ist")
        case "settings-backup": return L("Back up the settings every day", "Einstellungen täglich sichern")
        case "local-apps": return L("Update your own Mac apps after a merge", "Eigene Mac-Apps nach einem Merge aktualisieren")
        case "dispatch": return L("Hand out backlog items to Claude sessions", "Aufgaben aus dem Backlog an Claude-Sitzungen verteilen")
        case "night-queue": return L("Night queue (queued tasks at full load)", "Nacht-Warteschlange (Aufgaben mit voller Last)")
        case "logins-watch": return L("Warn before a sign-in runs out", "Warnen, bevor eine Anmeldung abläuft")
        case "balances-watch": return L("Warn when credit runs low", "Warnen, wenn Guthaben knapp wird")
        case let n where n.hasPrefix("deploy-daily-"):
            let own = String(n.dropFirst("deploy-daily-".count))
            return L("Daily deploy “\(own)”", "Täglicher Deploy „\(own)“")
        default: return what ?? name
        }
    }
}

/// Pure: the choices of the automatic deploy and the command line of each.
enum AutoDeployChoice: Hashable {
    case off, every(Int), daily

    static let intervals = [15, 30, 60]

    /// The choice the status shows: the interval when one is set, else daily when a time is set, else off.
    static func from(everyMinutes: Int?, dailyAt: String?) -> AutoDeployChoice {
        if let m = everyMinutes { return .every(m) }
        return dailyAt == nil ? .off : .daily
    }

    /// The words after `deploys` for this choice. `options` and `weekdays` are those of the schedule that runs, also
    /// the ones set in the terminal (--only, --max ...): a new time or interval that dropped one would deploy more.
    func args(at: String, options: [String] = [], weekdays: Bool = false) -> [String] {
        switch self {
        case .off: return ["schedule", "off"]
        case .every(let m): return ["schedule", "every", m % 60 == 0 ? "\(m / 60)h" : "\(m)m"] + options
        case .daily: return ["schedule", "daily", at] + (weekdays ? ["--weekdays"] : []) + options
        }
    }
}

/// Pure: the intervals offered for autofix, with the one in use even when it is not one of them.
enum AutofixChoice {
    static func minutes(including m: Int?) -> [Int] {
        var all = [10, 15, 30, 60, 120]
        if let m, !all.contains(m) { all.append(m); all.sort() }
        return all
    }
}

/// A cap as a number (0 = no cap): typed, then set with the button, so a half-typed number is never sent.
struct CapRow: View {
    let title: String
    let value: Int?
    var fromEnv = false
    let busy: Bool
    let set: (Int) -> Void
    @State private var text = ""

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField("", text: $text, prompt: Text(value.map(String.init) ?? "–"))
                    .frame(width: 70).multilineTextAlignment(.trailing)
                    .onSubmit(commit)
                if let n = Int(text), n != value, (0...9999).contains(n) {
                    Button(L("Set", "Setzen"), action: commit)
                }
            }
        }
        .disabled(busy || value == nil)
        .help(fromEnv ? L("An environment variable sets this and wins over the setting.", "Eine Umgebungsvariable legt das fest und hat Vorrang.")
                      : L("0 = no limit.", "0 = keine Grenze."))
        .onAppear { text = value.map(String.init) ?? "" }
        .onChange(of: value) { _, v in text = v.map(String.init) ?? "" }
    }

    private func commit() {
        guard let n = Int(text), (0...9999).contains(n), n != value else { return }
        set(n)
    }
}

/// `deploys schedule status --json`, only what the picker needs.
struct ScheduleStatus: Decodable {
    struct Every: Decodable { let minutes: Int?; let args: [String]?; let scheduled: Bool? }
    let at: String?
    let args: [String]?
    let scheduled: Bool?
    let every: Every?
    var weekdays: Bool? = nil

    /// The options of the schedule that runs (the interval's when one is set, else the daily one's), with `flag`
    /// switched on or off when one is named.
    func options(set flag: String? = nil, on: Bool = false) -> [String] {
        let now = (every?.minutes != nil ? every?.args : args) ?? []
        guard let flag else { return now }
        return now.filter { $0 != flag } + (on ? [flag] : [])
    }
}

struct AutoDeploySettings: View {
    @State private var status: ScheduleStatus?
    @State private var busy = false
    @State private var readError: String?
    @State private var message: String?
    @State private var dailyTime = AutoDeploySettings.time("09:00")
    @State private var timeSave: Task<Void, Never>?

    private var choice: AutoDeployChoice { AutoDeployChoice.from(everyMinutes: status?.every?.minutes, dailyAt: status?.at) }
    /// An interval set in the terminal that the picker does not offer (2h, say): shown as it is.
    private var otherInterval: Int? {
        guard let m = status?.every?.minutes, !AutoDeployChoice.intervals.contains(m) else { return nil }
        return m
    }
    private func has(_ flag: String) -> Bool { status?.options().contains(flag) ?? false }

    var body: some View {
        Section {
            Text(L("Off by default: you decide when changes go live. When on, deploy-changed --yes starts every project with new commits at these times, also while the app is closed.",
                   "Standardmäßig aus: Du entscheidest, wann Änderungen live gehen. Eingeschaltet startet deploy-changed --yes jedes Projekt mit neuen Commits zu diesen Zeiten, auch bei geschlossener App."))
                .font(.caption).foregroundStyle(.secondary)
            if let readError, status == nil {
                LabeledContent(L("Deploy changes automatically", "Änderungen automatisch deployen")) {
                    HStack {
                        Text(L("Status unknown (it may be on)", "Status unbekannt (kann an sein)")).foregroundStyle(Color.warningText)
                        Button(L("Try again", "Erneut versuchen")) { Task { await reload() } }
                    }
                }
                Text(readError).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            } else {
                Picker(L("Deploy changes automatically", "Änderungen automatisch deployen"), selection: Binding(
                    get: { choice },
                    set: { c in Task { await apply(c) } })) {
                    Text(L("Off", "Aus")).tag(AutoDeployChoice.off)
                    ForEach(AutoDeployChoice.intervals, id: \.self) { m in
                        Text(m % 60 == 0 ? L("Every \(m / 60) h", "Alle \(m / 60) Std.") : L("Every \(m) minutes", "Alle \(m) Minuten")).tag(AutoDeployChoice.every(m))
                    }
                    if let m = otherInterval {
                        Text(L("Every \(m) minutes", "Alle \(m) Minuten")).tag(AutoDeployChoice.every(m))
                    }
                    Text(L("Daily at a set time", "Täglich zu einer Uhrzeit")).tag(AutoDeployChoice.daily)
                }
                if choice == .daily {
                    DatePicker(L("Time", "Uhrzeit"), selection: $dailyTime, displayedComponents: .hourAndMinute)
                        .onChange(of: dailyTime) { _, _ in
                            timeSave?.cancel()
                            guard Self.text(dailyTime) != status?.at else { return }
                            // Waits for the typing or arrow keys to stop: one `schedule daily` call, not one per minute.
                            timeSave = Task {
                                try? await Task.sleep(for: .seconds(1))
                                if !Task.isCancelled { await apply(.daily) }
                            }
                        }
                }
                Toggle(L("Leave out projects whose last build failed at the same commit", "Projekte auslassen, deren letzter Build am selben Commit fehlschlug"), isOn: Binding(
                    get: { has("--skip-failed") },
                    set: { on in Task { await apply(choice, set: "--skip-failed", on: on) } }))
                    .disabled(choice == .off)
                Toggle(L("Only what a rule allows", "Nur was eine Regel freigibt"), isOn: Binding(
                    get: { has("--by-rules") },
                    set: { on in Task { await apply(choice, set: "--by-rules", on: on) } }))
                    .disabled(choice == .off)
                    .help(L("Only projects that a \"deploy it\" rule under Rules matches (--by-rules). With no rule switched on, nothing is deployed.",
                            "Nur Projekte, auf die unter Regeln eine Regel „deployen“ passt (--by-rules). Ist keine Regel eingeschaltet, wird nichts deployt."))
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text(L("Automatic deploy", "Automatischer Deploy"))
        }
        .disabled(busy)
        .task { await reload() }
    }

    private func reload() async {
        do {
            let s = try await Tool.json(["schedule", "status", "--json"], as: ScheduleStatus.self, timeout: 30)
            status = s; readError = nil
            if let at = s.at { dailyTime = Self.time(at) }
        } catch { readError = LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription) }
    }

    /// Turning it on deploys without asking from then on: the owner check and a question first, and again when the
    /// limit to the rules goes. Off, and any other change while it is on (another interval, another time), never ask.
    private func apply(_ c: AutoDeployChoice, set flag: String? = nil, on: Bool = false) async {
        if c != .off && (choice == .off || (flag == "--by-rules" && !on)) {
            guard await OwnerCheck.confirm(L("deploy changes automatically", "Änderungen automatisch deployen")) else { return }
            guard SafeAlert.confirm(L("Deploy by itself from now on?", "Ab jetzt selbst deployen?"),
                                    L("Every project with new commits is deployed to production at these times without asking again. Switch it off here at any time.",
                                      "Jedes Projekt mit neuen Commits wird zu diesen Zeiten ohne weitere Nachfrage in Produktion deployt. Hier jederzeit ausschaltbar."),
                                    action: L("Switch on", "Einschalten")) else { return }
        }
        busy = true; defer { busy = false }
        do {
            // Read right before writing: the terminal may have changed the options since this view loaded. When they
            // cannot be read, nothing is written.
            var now: ScheduleStatus?
            if c != .off { now = try await Tool.json(["schedule", "status", "--json"], as: ScheduleStatus.self, timeout: 30) }
            let out = try await Tool.run(c.args(at: Self.text(dailyTime), options: now?.options(set: flag, on: on) ?? [],
                                                weekdays: now?.weekdays ?? false), timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }

    static func time(_ hhmm: String) -> Date {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: p.first ?? 9, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date()
    }
    static func text(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0)
    }
}

struct BackgroundJobGroup: Identifiable {
    let title: String
    let jobs: [BackgroundJob]
    var id: String { title }
}

struct BackgroundJobsSettings: View {
    /// Only these jobs, without the rest of the section (the first start's last step).
    var only: Set<String>? = nil
    @AppStorage(StatusAlerts.enabledKey) private var statusAlerts = true
    @State private var jobs: [BackgroundJob] = []
    @State private var jobsError: String?
    @State private var unreadableJobs = 0
    /// The job whose switch is running (up to two minutes).
    @State private var switching: String?
    @State private var busy = false
    @State private var message: String?
    /// Titles of the job groups the person folded.
    @State private var collapsed: Set<String> = []
    /// Shown by the automatic deploy above (one picker for both).
    private static let shownAbove: Set<String> = ["deploy-every", "deploy-daily", "speed", "evening"]

    var body: some View {
        Section {
            Text(L("Everything that runs by itself, also while the app is closed. All are off until switched on; deploys jobs in the terminal shows the same.",
                   "Alles, was von selbst läuft, auch bei geschlossener App. Alles ist aus, bis du es einschaltest; deploys jobs im Terminal zeigt dasselbe."))
                .font(.caption).foregroundStyle(.secondary)
            let shown = jobs.filter { only?.contains($0.name) ?? !Self.shownAbove.contains($0.name) }
            if only != nil || shown.count < 8 {
                ForEach(shown) { j in jobRow(j) }
            } else {
                // Many jobs: one folding group for each kind, all open until the person closes one.
                ForEach(BackgroundJob.grouped(shown)) { g in
                    DisclosureGroup(isExpanded: Binding(get: { !collapsed.contains(g.title) },
                                                        set: { open in if open { collapsed.remove(g.title) } else { collapsed.insert(g.title) } })) {
                        ForEach(g.jobs) { j in jobRow(j) }
                    } label: {
                        Text(g.title + " (\(g.jobs.count), " + L("\(g.jobs.filter { $0.enabled == true }.count) on", "\(g.jobs.filter { $0.enabled == true }.count) an") + ")")
                    }
                }
            }
            if only == nil {
                Toggle(L("Notify me when the guard or the nightly check fails", "Benachrichtigen, wenn der Wächter oder die nächtliche Prüfung scheitert"), isOn: $statusAlerts)
            }
            if let jobsError {
                HStack {
                    Text(L("Could not read the jobs: ", "Jobs nicht lesbar: ") + jobsError).font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled)
                    Button(L("Try again", "Erneut versuchen")) { Task { await reload() } }
                }
            } else if jobs.isEmpty { Text(L("Reading the jobs …", "Jobs werden gelesen …")).font(.caption).foregroundStyle(.secondary) }
            if unreadableJobs > 0 {
                Text(L("\(unreadableJobs) job(s) could not be read and are not shown (the app and the script may differ in version).",
                       "\(unreadableJobs) Job(s) ließen sich nicht lesen und werden nicht angezeigt (App und Skript haben vielleicht verschiedene Versionen)."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        } header: {
            Text(L("Background jobs", "Hintergrund-Jobs"))
        }
        .disabled(busy)
        .task { await reload() }
    }

    @ViewBuilder private func jobRow(_ j: BackgroundJob) -> some View {
            Toggle(isOn: Binding(get: { j.enabled ?? false }, set: { on in Task { await switchJob(j, on: on) } })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(j.title)
                    if j.deploys == true { Text(L("Can deploy", "Kann deployen")).font(.caption).foregroundStyle(.orange) }
                    else if j.merges == true { Text(L("Can merge", "Kann mergen")).font(.caption).foregroundStyle(.orange) }
                    if let t = j.lastRunText { Text(t).font(.caption).foregroundStyle(.secondary) }
                    if let l = j.lastLine, l != j.lastError {
                        Text(LogTools.maskSecrets(Demo.mask(l))).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                    }
                    if let n = j.silentDays() {
                        Text(L("On, but no output for \(n) days: check that it still runs.", "An, aber seit \(n) Tagen keine Ausgabe: prüfen, ob es noch läuft."))
                            .font(.caption).foregroundStyle(Color.warningText)
                    }
                    if j.enabled == true, let e = j.lastError {
                        Text(LogTools.maskSecrets(Demo.mask(e))).font(.caption).foregroundStyle(Color.dangerText).lineLimit(2).textSelection(.enabled)
                    }
                }
                if switching == j.name { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            .help(j.what ?? "")
            if BackgroundJob.runNow.keys.contains(j.name) {
                Button(L("Run “\(j.title)” now", "„\(j.title)“ jetzt ausführen")) { Task { await run(j) } }
                    .buttonStyle(.link).font(.caption).disabled(busy)
            }
    }

    private func reload() async {
        do {
            let all = try await Tool.json(["jobs", "--json"], as: [Lossy<BackgroundJob>].self, timeout: 30)
            jobs = all.compactMap(\.value)
            unreadableJobs = all.count - jobs.count
            jobsError = nil
        } catch { jobsError = LogTools.maskSecrets((error as? ToolError)?.message ?? error.localizedDescription) }
    }

    private func run(_ j: BackgroundJob) async {
        guard let args = BackgroundJob.runNow[j.name] else { return }
        busy = true; switching = j.name; defer { busy = false; switching = nil }
        do {
            let out = try await Tool.run(args, timeout: 600)
            // Reports name projects and repositories freely: nothing of it is shown in demo mode.
            message = Demo.on ? L("Done. The output is hidden in demo mode.", "Fertig. Die Ausgabe ist im Demo-Modus ausgeblendet.")
                : String(decoding: out, as: UTF8.self).split(separator: "\n").suffix(3).joined(separator: "\n")
        } catch {
            message = Demo.on ? L("It failed. The message is hidden in demo mode.", "Fehlgeschlagen. Die Meldung ist im Demo-Modus ausgeblendet.")
                : (error as? ToolError)?.message ?? error.localizedDescription
        }
        await reload()
    }

    /// A job that can deploy or merge asks first when switched on (owner check and a question); off never asks.
    private func switchJob(_ j: BackgroundJob, on: Bool) async {
        if on, j.deploys == true || j.merges == true {
            guard await OwnerCheck.confirm(L("switch on a job that runs by itself", "einen selbst laufenden Job einschalten")) else { return }
            let text = j.deploys == true
                ? L("It deploys to production without asking again.", "Er deployt ohne weitere Nachfrage in Produktion.")
                : L("It merges pull requests without asking again.", "Er mergt Pull Requests ohne weitere Nachfrage.")
            guard SafeAlert.confirm(L("Switch on “\(j.title)”?", "„\(j.title)“ einschalten?"), text,
                                    action: L("Switch on", "Einschalten")) else { return }
        }
        busy = true; switching = j.name; defer { busy = false; switching = nil }
        do {
            let out = try await Tool.run(["jobs", j.name, on ? "on" : "off"], timeout: 120)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }
}
