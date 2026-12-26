// Deploy Center — Shortcuts, Spotlight and Siri on the Mac (App Intents). Reading is free; a deploy asks in
// Shortcuts first and then goes the window's usual way (deploy window, typed names, the undo time), so nothing
// starts without a click. The texts come from IntentText.swift; the German titles from
// app/Localizable/de.lproj/Localizable.strings. build.sh writes the metadata (scripts/intents-metadata.sh).

import AppIntents
import AppKit

/// An answer the action shows as its error: Shortcuts stops there, an automation does not go on.
struct IntentMessage: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: text) }
}

extension Store {
    /// The app's one store (set in boot), for the Shortcuts actions, which run outside any view.
    static weak var current: Store?
}

@MainActor enum IntentStore {
    /// The app's store once every platform it reads has been read (a saved copy or a failed read counts), so no
    /// answer is given from half the list. "Reads" is Store.canLoad, the rule of Store.start: connected and not
    /// switched off in Settings. The app may have been started by the action itself: this waits up to 20 s.
    static func ready(timeout: Double = 20) async throws -> Store {
        let end = Date().addingTimeInterval(timeout)
        var nothing = false
        while true {
            if let s = Store.current, s.doctor != nil {
                let read = Platform.allCases.filter { s.canLoad($0) }
                // Empty may only mean the list of platforms is not loaded yet: said at the end, not at once.
                nothing = read.isEmpty
                if !read.isEmpty, read.allSatisfy({ s.listState($0) != .notLoaded || s.lastLoadError[$0] != nil }) { return s }
            }
            if Date() > end {
                throw IntentMessage(text: nothing
                    ? L("Nothing is connected yet: open Deploy Center and connect an account.",
                        "Noch nichts verbunden: Öffne Deploy Center und verbinde ein Konto.")
                    : L("Deploy Center has not read all your projects yet. Try again in a moment.",
                        "Deploy Center hat noch nicht alle Projekte gelesen. Versuche es gleich noch einmal."))
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// " As of 10:42." when the oldest list an answer comes from is older than a front window would accept; else empty.
    static func asOf(_ read: [Date], now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let oldest = read.min(), now.timeIntervalSince(oldest) > Timing.frontRefreshAfter else { return "" }
        // A saved copy from another day names the day too.
        let when = uiDate(oldest, date: calendar.isDate(oldest, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        return L(" As of \(when).", " Stand \(when).")
    }
    static func asOf(_ s: Store, _ platforms: [Platform] = Platform.allCases) -> String {
        asOf(platforms.filter { s.canLoad($0) }.compactMap { s.loadedAt[$0] })
    }

    /// The main window in front; it opens when it was closed.
    static func showWindow(_ s: Store) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        else { s.windowRequest += 1 }
    }

    /// Waits (up to 3 s) until the main window is there, so what is handed to it is not set before it listens.
    static func windowOpen() async {
        for _ in 0..<15 {
            if NSApp.windows.contains(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }) { break }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }
}

// MARK: - Projects as Shortcuts knows them

struct ProjectEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = ProjectQuery()
    /// Store.key: "vercel/name" or "render/srv-…".
    var id: String
    var name: String
    var platform: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(platform)") }

    @MainActor init(_ i: Item) { id = Store.key(i); name = Demo.mask(i.name); platform = i.platform.rawValue }
}

struct ProjectQuery: EntityStringQuery {
    @MainActor private func rows(_ text: String = "") async -> [ProjectEntity] {
        // A cold app that has not read every platform yet offers what it has (a saved copy), not an empty picker.
        let ready = try? await IntentStore.ready(timeout: 10)
        guard let s = ready ?? Store.current else { return [] }
        return IntentText.matching(text, in: s.allItems, hidden: { s.isHidden($0) }).map(ProjectEntity.init)
    }
    func entities(for identifiers: [String]) async throws -> [ProjectEntity] { await rows().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [ProjectEntity] { await rows(string) }
    func suggestedEntities() async throws -> [ProjectEntity] { await rows() }
}

// MARK: - Reading

struct WaitingIntent: AppIntent {
    static let title: LocalizedStringResource = "What waits to go live"
    static let description = IntentDescription("The projects with merged changes that are not live yet. Gives the number of projects.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let s = try await IntentStore.ready()
        let rows = s.allItems.filter { s.isWaiting($0) }.sorted { ($0.pendingCommits ?? 0) > ($1.pendingCommits ?? 0) }
        return .result(value: rows.count, dialog: IntentDialog(stringLiteral: IntentText.waiting(rows, doubt: s.liveDoubt(dated: false)) + IntentStore.asOf(s)))
    }
}

struct FailedIntent: AppIntent {
    static let title: LocalizedStringResource = "Failed deploys"
    static let description = IntentDescription("The projects whose newest deploy failed. Gives the number of projects.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let s = try await IntentStore.ready()
        // The menu bar's rule and list (a failed first deploy included), so both say the same number.
        let rows = MenuBarSummary.failed(s.allItems, hidden: { s.isHidden($0) })
        let text = IntentText.failed(rows, doubt: s.failureDoubt())
        return .result(value: rows.count, dialog: IntentDialog(stringLiteral: text + IntentStore.asOf(s)))
    }
}

struct ProjectStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Status of a project"
    static let description = IntentDescription("Whether a project is live, waiting, deploying or failed.")
    @Parameter(title: "Project") var project: ProjectEntity
    static var parameterSummary: some ParameterSummary { Summary("Status of \(\.$project)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await IntentStore.ready()
        guard let i = s.item(key: project.id) else {
            throw IntentMessage(text: L("\(project.name) is not in Deploy Center's list any more.", "\(project.name) ist nicht mehr in der Liste von Deploy Center."))
        }
        let text = IntentText.status(i)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text + IntentStore.asOf(s, [i.platform])))
    }
}

/// Free disk space and when it would run out, from the history the perf agent records.
struct DiskFreeIntent: AppIntent {
    static let title: LocalizedStringResource = "Free disk space"
    static let description = IntentDescription("How much space is free on this Mac and, from the recorded history, when it would be full. Gives the free gigabytes.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let d = DiskModel.shared
        d.poll()
        await d.loadHistory()
        guard let free = d.freeBytes else { throw IntentMessage(text: L("The free space could not be read.", "Der freie Platz ließ sich nicht lesen.")) }
        let gb = Double(free) / 1_073_741_824
        let text = L("\(d.freeText) free", "\(d.freeText) frei") + (d.forecastText.map { ", " + $0 } ?? "") + "."
        return .result(value: gb, dialog: IntentDialog(stringLiteral: text))
    }
}

/// This week's Vercel build costs (the last 7 days of the billing data) and the month's estimate.
struct CostsWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Costs this week"
    static let description = IntentDescription("The build costs of the last 7 days and what the month comes to at this pace. Gives the week's costs in dollars.")
    /// Not for a locked Mac.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let s = try await IntentStore.ready()
        guard let c = s.costs else { throw IntentMessage(text: L("No cost data yet. Open the costs once, then try again.", "Noch keine Kostendaten. Öffne einmal die Kosten und versuche es erneut.")) }
        let usd = FloatingPointFormatStyle<Double>.Currency(code: CostMoney.base).locale(uiLocale)
        var text = L("Last 7 days: \(c.weekTotal.formatted(usd))", "Letzte 7 Tage: \(c.weekTotal.formatted(usd))")
        if let m = CostForecast.monthEstimate(c.days, today: CostsSheet.today()) {
            text += L(", this month ≈ \(m.formatted(usd)).", ", diesen Monat ≈ \(m.formatted(usd)).")
        } else { text += "." }
        return .result(value: c.weekTotal, dialog: IntentDialog(stringLiteral: text))
    }
}

/// The weekly report as a PDF file for the next Shortcuts action (mail, save …). Reads the journal; sends nothing itself.
struct WeeklyReportPDFIntent: AppIntent {
    static let title: LocalizedStringResource = "Weekly report as PDF"
    static let description = IntentDescription("Makes the report of the last 7 days as a PDF file. Sends or saves nothing by itself.")
    /// The report names projects and costs: not for a locked Mac.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        // Only asks when the owner check is switched on in Settings.
        guard await OwnerCheck.confirm(L("make the weekly report", "den Wochenbericht erstellen")) else {
            throw IntentMessage(text: L("Not confirmed: no report was made.", "Nicht bestätigt: Es wurde kein Bericht erstellt."))
        }
        let ledger = SavingsModel.shared.ledger
        // A long history is read off the main thread; only the PDF is drawn on it.
        let entries = await Task.detached(priority: .userInitiated) { Journal.load(limit: .max) }.value
        let report = PeriodReport.make(entries, days: 7, ledger: ledger)
        guard let data = ReportPDF.make(report) else { throw IntentMessage(text: L("The PDF could not be made.", "Das PDF ließ sich nicht erstellen.")) }
        // Gregorian, whatever calendar the Mac uses: not "2569-12-14" on a Buddhist one.
        return .result(value: IntentFile(data: data, filename: "deploy-report-week-\(localDay()).pdf", type: .pdf))
    }
}

// MARK: - Showing and deploying

struct OpenProjectIntent: AppIntent {
    static let title: LocalizedStringResource = "Show a project"
    static let description = IntentDescription("Shows a project in Deploy Center's window. Starts nothing.")
    static let openAppWhenRun = true
    @Parameter(title: "Project") var project: ProjectEntity
    static var parameterSummary: some ParameterSummary { Summary("Show \(\.$project)") }

    @MainActor func perform() async throws -> some IntentResult {
        let s = try await IntentStore.ready()
        guard let i = s.item(key: project.id) else { return .result() }
        IntentStore.showWindow(s)
        await IntentStore.windowOpen()
        s.show(i)
        return .result()
    }
}

/// Asks in Shortcuts, then hands the project to the window like the palette does (Store.pendingDeploy): the deploy
/// window is checked, a typed name is asked where Settings want one, and the undo time runs before the build.
struct DeployProjectIntent: AppIntent {
    static let title: LocalizedStringResource = "Deploy a project"
    static let description = IntentDescription("Asks first, then deploys one project to production the way the window does: deploy window, typed names and the time to undo still apply.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Project") var project: ProjectEntity
    static var parameterSummary: some ParameterSummary { Summary("Deploy \(\.$project)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await IntentStore.ready()
        guard let i = s.item(key: project.id) else {
            throw IntentMessage(text: L("\(project.name) is not in Deploy Center's list any more.", "\(project.name) ist nicht mehr in der Liste von Deploy Center."))
        }
        if let why = IntentText.deployRefusal(i, observer: s.observer) { throw IntentMessage(text: why) }
        let advice = await Task.detached(priority: .userInitiated) { DeployAdvice.bestTimeLine(Journal.load(limit: .max)) }.value
        // Cancelling here throws: nothing is handed on.
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: IntentText.deployQuestion(i) + (advice.map { "\n" + $0 } ?? ""))),
                                      confirmationActionName: .go)
        IntentStore.showWindow(s)
        await IntentStore.windowOpen()
        // The question may have waited for minutes: the row as it is now, not as it was asked about.
        guard let now = s.item(key: project.id) else {
            throw IntentMessage(text: L("\(project.name) is not in Deploy Center's list any more.", "\(project.name) ist nicht mehr in der Liste von Deploy Center."))
        }
        if let why = IntentText.deployRefusal(now, observer: s.observer) { throw IntentMessage(text: why) }
        s.arm(now, .shortcut)
        s.pendingDeploy = now
        return .result(dialog: IntentDialog(stringLiteral: L("Handed to Deploy Center: \(Demo.mask(i.name)) starts after the usual checks.",
                                                             "An Deploy Center übergeben: \(Demo.mask(i.name)) startet nach den üblichen Prüfungen.")))
    }
}

/// Opens the same confirmation sheet as "Deploy everything with changes …" in the Dock menu; nothing starts from the shortcut.
struct DeployAllChangedIntent: AppIntent {
    static let title: LocalizedStringResource = "Deploy everything with changes"
    static let description = IntentDescription("Opens Deploy Center and asks before anything with changes is deployed.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await IntentStore.ready()
        if s.observer { throw IntentMessage(text: L("This Mac only watches: deploys are off here.", "Dieser Mac sieht nur zu: Deploys sind hier aus.")) }
        guard s.waiting.projects > 0 else { return .result(dialog: IntentDialog(stringLiteral: L("Nothing is waiting to deploy.", "Nichts wartet auf einen Deploy."))) }
        IntentStore.showWindow(s)
        await IntentStore.windowOpen()
        s.pendingDeployAll = true
        return .result(dialog: IntentDialog(stringLiteral: L("Check the list in Deploy Center and confirm.", "Prüfe die Liste in Deploy Center und bestätige.")))
    }
}

// MARK: - Speed mode

struct SpeedStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Speed mode status"
    static let description = IntentDescription("Whether the speed mode runs, the pull requests left and what was merged in the last hour. Gives the number left.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        await SpeedWatch.shared.refresh()
        guard let s = SpeedWatch.shared.status else { throw IntentMessage(text: L("The speed status could not be read.", "Der Speed-Status ließ sich nicht lesen.")) }
        return .result(value: s.backlog ?? 0, dialog: IntentDialog(stringLiteral: IntentText.speed(s)))
    }
}

/// Off runs at once. On goes the app's way: the owner check and its question, so nothing merges or deploys unattended.
struct SpeedSwitchIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch the speed mode"
    static let description = IntentDescription("Turns the speed mode on or off. Turning it on asks first in Deploy Center.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "On") var on: Bool
    static var parameterSummary: some ParameterSummary { Summary("Speed mode on: \(\.$on)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        await SpeedWatch.shared.refresh()
        await SpeedWatch.shared.run([on ? "on" : "off"])
        let s = SpeedWatch.shared.status
        return .result(dialog: IntentDialog(stringLiteral: s.map(IntentText.speed) ?? L("The speed status could not be read.", "Der Speed-Status ließ sich nicht lesen.")))
    }
}

/// Open Codex findings. Like the weekly report without a phrase of its own (macOS allows ten); it is in the Shortcuts app.
struct CodexFindingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Codex findings"
    static let description = IntentDescription("How many bugs Codex found that are still open. Gives the number of high ones.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        await InfoWatch.shared.refresh()
        guard let open = InfoWatch.shared.open else { throw IntentMessage(text: L("No Codex scan yet.", "Noch keine Codex-Prüfung.")) }
        let high = InfoWatch.shared.high ?? 0
        return .result(value: high, dialog: IntentDialog(stringLiteral: IntentText.codexFindings(open: open, high: high)))
    }
}

/// Starts or stops "Fix all" of the Info Center. It opens pull requests and deploys nothing.
struct CodexFixAllIntent: AppIntent {
    static let title: LocalizedStringResource = "Fix Codex findings"
    static let description = IntentDescription("Starts Fix all (Codex scans, Claude fixes, one pull request per repo) or stops it. Deploys nothing.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Stop instead", default: false) var stop: Bool

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        do { _ = try await Tool.run(["codex", "fix-all"] + (stop ? ["stop"] : []), timeout: 60) }
        catch { throw IntentMessage(text: (error as? ToolError)?.message ?? error.localizedDescription) }
        return .result(dialog: IntentDialog(stringLiteral: stop ? L("Stopped.", "Gestoppt.") : L("Started.", "Gestartet.")))
    }
}

// MARK: - Shortcuts and Spotlight

struct DeployCenterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WaitingIntent(), phrases: ["What waits to go live in \(.applicationName)", "What is waiting in \(.applicationName)"],
                    shortTitle: "What waits", systemImageName: "tray.full")
        AppShortcut(intent: FailedIntent(), phrases: ["What failed in \(.applicationName)", "Failed deploys in \(.applicationName)"],
                    shortTitle: "Failed deploys", systemImageName: "xmark.octagon")
        AppShortcut(intent: ProjectStatusIntent(), phrases: ["Status of \(\.$project) in \(.applicationName)", "\(.applicationName) status"],
                    shortTitle: "Project status", systemImageName: "info.circle")
        AppShortcut(intent: OpenProjectIntent(), phrases: ["Show \(\.$project) in \(.applicationName)"],
                    shortTitle: "Show project", systemImageName: "macwindow")
        AppShortcut(intent: ShowLogIntent(), phrases: ["Show the build log of \(\.$project) in \(.applicationName)"],
                    shortTitle: "Build log", systemImageName: "text.alignleft")
        AppShortcut(intent: DeployProjectIntent(), phrases: ["Deploy \(\.$project) with \(.applicationName)"],
                    shortTitle: "Deploy project", systemImageName: "paperplane")
        AppShortcut(intent: DiskFreeIntent(), phrases: ["Free disk space in \(.applicationName)"],
                    shortTitle: "Free space", systemImageName: "internaldrive")
        AppShortcut(intent: CostsWeekIntent(), phrases: ["Costs this week in \(.applicationName)"],
                    shortTitle: "Costs this week", systemImageName: "dollarsign.circle")
        // The Mac itself (MacIntents.swift). macOS allows ten App Shortcuts: the weekly report and switching the
        // brake on again stay intents in the Shortcuts app, without a phrase.
        AppShortcut(intent: PauseBrakeIntent(), phrases: ["Pause the load brake in \(.applicationName)"],
                    shortTitle: "Pause load brake", systemImageName: "pause.circle")
        AppShortcut(intent: RelieveMacIntent(), phrases: ["Relieve the Mac with \(.applicationName)"],
                    shortTitle: "Relieve the Mac", systemImageName: "wind")
    }
}

// MARK: - How is it going?

/// One spoken sentence about the Mac, Claude, waiting sessions and red builds. Read only (app/StateLine.swift). Like the
/// weekly report it has no App Shortcut phrase (macOS allows ten); it shows in the Shortcuts app and in Spotlight actions.
struct HowIsItGoingIntent: AppIntent {
    static let title: LocalizedStringResource = "How is it going?"
    static let description = IntentDescription("Reads out the Mac's load light, the Claude limit, the sessions waiting on you and the red builds. Changes nothing. Gives the count of red builds.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        await ClaudeStateWatch.shared.refresh()
        let store = try await IntentStore.ready()
        let failed = MenuBarSummary.failed(store.allItems, hidden: { store.isHidden($0) }).count
        let s = StateSummary.current(failedBuilds: failed, unread: store.failureDoubt())
        return .result(value: failed, dialog: IntentDialog(stringLiteral: s.spoken))
    }
}

// MARK: - How busy is my Mac?

/// The Mac's load in a few spoken sentences (app/MacBusy.swift). Read only. No App Shortcut phrase either: all ten are
/// taken. Siri runs it by name once it is in a shortcut called "How busy is my Mac?".
struct HowBusyIntent: AppIntent {
    static let title: LocalizedStringResource = "How busy is my Mac?"
    static let description = IntentDescription("Reads out how full this Mac is: level, load, swap, temperature and the checks that wait. Changes nothing. Gives the level: green, yellow, red or unknown.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let perf = PerfMonitor.shared
        // A fresh reading first: the app may have just been started by this action.
        await perf.refresh()
        perf.refreshThermal()
        let waiting = await PerfQueue.read().count
        let level = PerfHealth.of(perf.status).known?.rawValue ?? "unknown"
        // Why, in front of the figures: the same sentence as on top of the performance window.
        let why = await PerfWhy.load().map { $0.sentence() + " " } ?? ""
        return .result(value: level, dialog: IntentDialog(stringLiteral: why + MacBusyText.spoken(perf.status, celsius: perf.cpuCelsius, waiting: waiting)))
    }
}
