// Deploy Center — turn off auto-deploy on Vercel and Render, then deploy by hand from one window.
// All the work is done by the `deploys` script bundled with the app; the app only calls it.
// Built by build.sh (swiftc over app/*.swift, Swift 5 mode, no Xcode project needed).
// This file: Settings, the app, and the menu bar.

import SwiftUI
import AppKit
import Charts
import UserNotifications
import ServiceManagement
import Combine
import CoreSpotlight
#if SWIFT_PACKAGE   // Package.swift splits off the rest of the app as a library; build.sh compiles all as one module
@testable import DeployCenterCore
#endif

// MARK: - Settings (⌘,)

/// Without a Dock icon there is no app menu: a waiting or failed update is said in the menu bar too.
private struct UpdateMenuSection: View {
    @ObservedObject private var updates = SoftwareUpdate.shared
    var body: some View {
        if let since = updates.waitingSince {
            Divider()
            Text(L("Update ready – waits for running deploys", "Update bereit – wartet auf laufende Deploys"))
            if Date().timeIntervalSince(since) >= SoftwareUpdate.patience {
                Button(L("Install anyway", "Jetzt trotzdem installieren")) { SoftwareUpdate.shared.installAnyway() }
            }
        }
        if let why = updates.failure {
            Divider()
            Text(why)
            Button(L("Update failed – try again", "Update fehlgeschlagen – erneut versuchen")) { SoftwareUpdate.shared.check() }
        }
    }
}

struct SettingsView: View {
    /// What "Show all" brought back, for its Undo.
    @State private var shownAgain: Set<String>?
    @State private var hiddenFilter = ""
    @ObservedObject var store: Store
    @AppStorage("refreshMinutes") private var refreshMinutes = 15
    @State private var language = AppLanguage.chosen
    @AppStorage("maxParallel") private var maxParallel = 3
    @AppStorage(Preflight.globalKey) private var preflightURL = ""
    @AppStorage("reminderHour") private var reminderHour = 0
    @AppStorage("reminderWeekdays") private var reminderWeekdays = false
    @AppStorage("summaryHour") private var summaryHour = 0
    @AppStorage("weeklySummary") private var weeklySummary = false
    @AppStorage(WeekReportFile.enabledKey) private var weeklyReportFile = false
    @AppStorage(Speech.resultsKey) private var speakResults = false
    @AppStorage("quietFrom") private var quietFrom = 0
    @AppStorage(FocusRule.defaultsKey) private var focusRuleData: Data?
    @AppStorage("quietTo") private var quietTo = 0
    @AppStorage(SessionControlText.quietFromKey) private var sessionQuietFrom = SessionControlText.quietHours().from
    @AppStorage(SessionControlText.quietToKey) private var sessionQuietTo = SessionControlText.quietHours().to
    @AppStorage("remindFailures") private var remindFailures = false
    @AppStorage("remindFailuresMinutes") private var remindFailuresMinutes = 30
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("perfIndicator") private var perfIndicator = true
    @AppStorage("perfMenuNumber") private var perfNumber = false
    @AppStorage(LocalSessionsMonitor.key) private var localSessionsIndicator = true
    @AppStorage("hideDock") private var hideDock = false
    @AppStorage("notifications") private var notifications = true
    @AppStorage("checkUpdates") private var checkUpdates = true
    @ObservedObject private var updates = SoftwareUpdate.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage("demoMode") private var demoMode = false
    @AppStorage(Color.colorBlindKey) private var colorBlind = false
    @AppStorage("compactRows") private var compactRows = false
    @AppStorage("longToasts") private var longToasts = false
    @AppStorage(Tips.key) private var tipOn = true
    @AppStorage(Spotlight.key) private var spotlight = false
    @AppStorage(Notify.soundsKey) private var resultSounds = false
    @AppStorage("loadLogos") private var loadLogos = true
    @AppStorage("undoSeconds") private var undoSeconds = 8
    @AppStorage("staleDays") private var staleDays = 0
    @AppStorage("monthlyBudget") private var monthlyBudget = 0.0
    @AppStorage("includedCredit") private var includedCredit = 0.0
    /// The checkbox of the deploy confirmation, here too, so the remembered state can be seen.
    @AppStorage(OwnerCheck.key) private var ownerCheck = false
    @AppStorage(OwnerCheck.everyLiveKey) private var ownerCheckEveryLive = false
    @AppStorage("neutralNotifications") private var neutralNotifications = false
    @AppStorage("watchMinutes") private var watchMinutes = 0
    @AppStorage(Store.siteCheckKey) private var siteCheckMinutes = 0
    @AppStorage(MigrationCheck.key) private var migrationCheck = true
    @AppStorage("confirmSingleDeploy") private var confirmSingle = true
    @AppStorage("ignoredTriggers") private var ignoredTriggers = ""
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    @State private var loginError: String?
    @State private var notificationsDenied = false
    @State private var providerError: String?
    /// The last switch that failed, for "Try again".
    @State private var failedSwitch: (id: String, on: Bool)?
    @State private var switchResult: String?
    @State private var switching: String?
    @State private var resetTab: SettingsTab?
    @State private var clearMarks: ProjectMarks?

    /// Last opened tab; others (the autofix toast, a link) set it and an anchor before opening Settings.
    @AppStorage(SettingsNav.tabKey) private var tabRaw = SettingsTab.general.rawValue
    @AppStorage(SettingsNav.anchorKey) private var anchor = ""
    private var tab: Binding<SettingsTab> {
        Binding(get: { SettingsTab.resolve(tabRaw) }, set: { tabRaw = $0.rawValue })
    }

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    /// One tab: a form that scrolls to the anchor it was opened with, and "Reset to defaults" under it.
    private func page<C: View>(_ t: SettingsTab, @ViewBuilder _ content: @escaping (ScrollViewProxy) -> C) -> some View {
        ScrollViewReader { proxy in
            Form {
                content(proxy)
                if !t.defaultsKeys.isEmpty {
                    Section {
                        Button(L("Reset to defaults …", "Auf Standard zurücksetzen …")) { resetTab = t }
                    } footer: {
                        Text(L("Only the options on this tab; keys and project data stay.",
                               "Nur die Optionen auf diesem Tab; Schlüssel und Projektdaten bleiben."))
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { scroll(proxy, on: t) }
            .onChange(of: anchor) { _, _ in scroll(proxy, on: t) }
        }
        // A tab item cannot carry a red dot of its own: the title gets one.
        .tabItem {
            Label(t.title + (SettingsText.needsLook(t, platforms: store.enabledProviders.map(\.id), doctor: store.doctor, autofix: store.autofix,
                                                     notificationsDenied: notificationsDenied) ? " •" : ""),
                  systemImage: t.symbol)
        }.tag(t)
    }
    private func scroll(_ proxy: ScrollViewProxy, on t: SettingsTab) {
        guard !anchor.isEmpty, SettingsTab.resolve(tabRaw) == t else { return }
        let a = anchor
        DispatchQueue.main.async { withCalmAnimation { proxy.scrollTo(a, anchor: .top) }; anchor = "" }
    }

    var body: some View {
        TabView(selection: tab) {
            page(.general) { _ in generalSection.id("general"); notificationsSection.id("notifications"); updatesSection.id("updates"); CommandPaletteSettings(); HeadphoneTalkSettings(); StartupItemsCard(); SettingsTransferSection(store: store); if !store.observer && !Demo.on { PracticeSection(store: store) } }
            page(.platforms) { _ in platformsSection; HealthCard(store: store); CertificateList(store: store).id("certs"); HealthScoreCard(store: store); AccountsCard(store: store); FailureGroupsCard(store: store); StalePreviewsCard().id("previews"); EnvAgeCard(); DomainExpiryCard(); SiteChecksCard().id("siteChecks");RuntimesCard(); VulnsCard(); BotPRsCard(); RepoAgentsCard(); ScanAlertsCard(); ActionsSecretsCard(); BranchProtectionCard(); RepoHygieneCard(); ActionsAuditCard(); LoginsCard() }
            page(.projects) { _ in projectsSection; SiteShotSettings().id("siteShot") }
            page(.deploy) { _ in
                deploySection.id("deploy"); AutoDeploySettings().id("autoDeploy"); DeployWindowSettings().id("window"); RulesSettings(items: store.allItems).id("rules")
                AutoshipSettings(store: store).id("autoship"); GuardSettings(store: store).id("guard"); PRsSettingsSection().id("prs")
                ConflictPilotCard(); MainCheckCard(); CompanionSyncCard(); SpeedSettings().id("speed"); EveningReportSettings().id("evening"); BackgroundJobsSettings().id("jobs")
            }
            page(.costs) { _ in BalancesCard(); costsSection }
            page(.claude) { proxy in
                ClaudeSettings { withCalmAnimation { proxy.scrollTo("autofix", anchor: .top) } }
                ClaudeApprovalsSettings().id("approvals")
                DesktopSessionsSettings()
                SessionCleanupCard()
                AutoCompactCard()
                OverlapCard()
                ClaudeAISettings(items: allItems).id("claudeAI")
                PromptTemplateSettings()
                AutofixSettings(store: store).id("autofix")
                NightlySettings(store: store).id("nightly")
                CodexScanSettings().id("codex")
            }
            page(.tasks) { _ in TasksSettings() }
            page(.iphone) { _ in PhoneLinkSettings(); RemoteSettings(); AppleSetupSettings().id("apple") }
            page(.team) { _ in TeamSettings(store: store) }
            page(.help) { _ in PersonalStepsSection(store: store); SetupChecklistSection(); helpSection; shortcutsSection }
        }
        // Never taller than the screen (screen zoom): the form scrolls.
        .frame(minWidth: 560, minHeight: min(SettingsTab.resolve(tabRaw).height, Double(NSScreen.main?.visibleFrame.height ?? 900) - 80))
        .safeAreaInset(edge: .bottom, spacing: 0) { SettingsSearchBar() }
        // The window keeps its place (it covered the main window's banners when it always opened on top of it).
        .background(WindowAccessor { $0.setFrameAutosaveName("DeployCenterSettings") })
        .task {
            SettingsChoice.snapAll()
            // Fresh switches; a script without `deploys providers` was asked at start already.
            if store.providersFromScript { await store.loadProviders() }
            await readSystemState()
        }
        // Changed in System Settings while this window was open: read again on coming back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await readSystemState() }
        }
        .onChange(of: notifications) { _, _ in Task { await readSystemState() } }
        .confirmationDialog(L("Reset “\(resetTab?.title ?? "")” to the defaults?", "„\(resetTab?.title ?? "")“ auf Standard zurücksetzen?"),
                            isPresented: Binding(get: { resetTab != nil }, set: { if !$0 { resetTab = nil } })) {
            Button(L("Reset", "Zurücksetzen"), role: .destructive) { if let t = resetTab { reset(t) }; resetTab = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { resetTab = nil }
        } message: {
            Text(L("Keys, logins and project data are not touched.", "Schlüssel, Anmeldungen und Projektdaten bleiben unberührt."))
        }
        .confirmationDialog(clearMarks?.question ?? "", isPresented: Binding(get: { clearMarks != nil }, set: { if !$0 { clearMarks = nil } })) {
            Button(L("Reset", "Zurücksetzen"), role: .destructive) { if let m = clearMarks { clear(m) }; clearMarks = nil }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { clearMarks = nil }
        } message: {
            Text(L("Only on this Mac. It cannot be undone.", "Nur auf diesem Mac. Das lässt sich nicht rückgängig machen."))
        }
    }

    private var allItems: [Item] { store.allItems }

    private func readSystemState() async {
        let st = await UNUserNotificationCenter.current().notificationSettings()
        notificationsDenied = notifications && st.authorizationStatus == .denied
        let login = SMAppService.mainApp.status
        openAtLogin = login == .enabled || login == .requiresApproval
        loginNeedsApproval = login == .requiresApproval
    }

    private func reset(_ t: SettingsTab) {
        let d = UserDefaults.standard
        t.defaultsKeys.forEach { d.removeObject(forKey: $0) }
        if t == .general {
            NSApp.setActivationPolicy(.regular)
            SoftwareUpdate.shared.setAutomatic(true)
            _ = GlobalHotKey.palette.update()
            _ = GlobalHotKey.nextWaiting.update()
        }
    }

    // MARK: General

    @ViewBuilder private var generalSection: some View {
        Section(L("General", "Allgemein")) {
            Picker(L("Reload the lists every", "Listen neu laden alle"), selection: $refreshMinutes) {
                ForEach(SettingsChoice.refreshMinutes, id: \.self) { Text(L("\($0) minutes", "\($0) Minuten")).tag($0) }
            }
            Toggle(L("Show in the menu bar", "In der Menüleiste zeigen"), isOn: $showMenuBar)
                // Without the menu bar the Dock icon is the only way back in: it comes back.
                .onChange(of: showMenuBar) { _, on in
                    if !on && hideDock { hideDock = false }
                }
            Toggle(L("Show how full the Mac is (green, yellow, red dot)", "Auslastung des Macs zeigen (grüner, gelber, roter Punkt)"), isOn: $perfIndicator)
                .disabled(!showMenuBar)
                .help(L("From deploys perf status: memory pressure, swap, load and the biggest consumers.",
                        "Aus deploys perf status: Speicherdruck, Swap, Last und die größten Verbraucher."))
            Toggle(L("Menu bar: the load per core as a number instead of the dot", "Menüleiste: Last pro Kern als Zahl statt Punkt"), isOn: $perfNumber)
                .disabled(!showMenuBar || !perfIndicator)
                .help(L("1.0 means every core has work. A dash: no fresh reading.", "1,0 heißt: Jeder Kern hat Arbeit. Ein Strich: keine frische Messung."))
            QuitAppsSettings()
            SimGuardSettings()
            Toggle(L("Show the Claude Code sessions on this Mac", "Claude-Code-Sitzungen auf diesem Mac zeigen"), isOn: $localSessionsIndicator)
                .disabled(!showMenuBar)
                .help(L("From deploys local-sessions: tasks started together that belong in fewer sessions, the same task twice, idle ones. Ending one always asks first.",
                        "Aus deploys local-sessions: zusammen gestartete Aufgaben, die in weniger Sitzungen gehören, doppelte, untätige. Beenden fragt immer vorher."))
            Toggle(L("No Dock icon (menu bar only)", "Kein Dock-Symbol (nur Menüleiste)"), isOn: $hideDock)
                .disabled(!showMenuBar)
                .help(showMenuBar ? "" : L("Needs the menu bar icon: without both there is no way back in.",
                                           "Braucht das Menüleisten-Symbol: ohne beides gibt es keinen Weg zurück."))
                .onChange(of: hideDock) { _, on in
                    NSApp.setActivationPolicy(on ? .accessory : .regular)
                    if !on { NSApp.activate(ignoringOtherApps: true) }
                }
            if !showMenuBar {
                Text(L("“No Dock icon” needs the menu bar icon.", "„Kein Dock-Symbol“ braucht das Menüleisten-Symbol."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(L("Open at login", "Beim Anmelden öffnen"), isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    // Already so (also after a failed call put the switch back): nothing to register twice.
                    let st = SMAppService.mainApp.status
                    let registered = st == .enabled || st == .requiresApproval
                    guard on != registered else { loginNeedsApproval = st == .requiresApproval; return }
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil }
                    catch { loginError = error.localizedDescription }
                    let now = SMAppService.mainApp.status
                    loginNeedsApproval = now == .requiresApproval
                    let isOn = now == .enabled || now == .requiresApproval
                    if isOn != on { openAtLogin = isOn }
                }
            if loginNeedsApproval {
                HStack {
                    Text(L("macOS still has to allow this under Login Items.", "macOS muss das unter Anmeldeobjekte noch erlauben."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Open Login Items", "Anmeldeobjekte öffnen")) { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            if let loginError { ErrorText(loginError) }
            KeepAwakeToggles()
            Toggle(L("Demo mode (hide project names, for screenshots)", "Demo-Modus (Projektnamen verbergen, für Screenshots)"), isOn: $demoMode)
                .help(L("Also in the View menu: ⇧⌘D", "Auch im Menü Darstellung: ⇧⌘D"))
                .onChange(of: demoMode) { _, _ in Spotlight.update(store.allItems.filter { !store.isHidden($0) }) }
            Toggle(L("Find projects in Spotlight", "Projekte in Spotlight finden"), isOn: $spotlight)
                .help(L("Names, platforms, state, repo, domain and branch, kept on this Mac; never in demo mode.", "Namen, Plattformen, Stand, Repo, Domain und Branch, auf diesem Mac; nie im Demo-Modus."))
                .onChange(of: spotlight) { _, _ in Spotlight.update(store.allItems.filter { !store.isHidden($0) }) }
            Toggle(L("Tip of the day in the menu bar", "Tipp des Tages in der Menüleiste"), isOn: $tipOn)
            Toggle(L("Compact list and header (one line per project, tabs in the toolbar)", "Kompakte Liste und Kopfzeile (eine Zeile pro Projekt, Tabs in der Symbolleiste)"), isOn: $compactRows)
            Toggle(L("Colour-blind friendly (blue instead of green)", "Farbenblind-freundlich (Blau statt Grün)"), isOn: $colorBlind)
                .help(L("Live and merged show in blue, failures stay red; the symbols differ as well.",
                        "Live und Gemergt erscheinen blau, Fehler bleiben rot; die Symbole unterscheiden sich ebenfalls."))
            Toggle(L("Messages stay longer (30 s; errors until closed)", "Meldungen länger anzeigen (30 s; Fehler bis zum Schließen)"), isOn: $longToasts)
            Toggle(L("Load logos from the project sites", "Logos von den Projektseiten laden"), isOn: $loadLogos)
                .help(L("Off: no request goes to your sites; a letter stands in for the logo.",
                        "Aus: keine Anfrage geht an deine Seiten; ein Buchstabe ersetzt das Logo."))
            Text(L("Privacy: a logo is fetched from the project's own site with an ordinary web request (no cookies, nothing about you or your account), and kept for a week on this Mac.",
                   "Datenschutz: Ein Logo wird von der Seite des Projekts mit einer gewöhnlichen Web-Anfrage geholt (ohne Cookies, nichts über dich oder dein Konto) und eine Woche auf diesem Mac behalten."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker(L("Language", "Sprache") + (isGerman ? " · Language" : " · Sprache"), selection: $language) {
                ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: language) { _, l in l.save() }
            if language.resolved != AppLanguage.system.resolved {
                Text(L("Your Mac uses another language; this app has its own choice.", "Dein Mac nutzt eine andere Sprache; diese App hat ihre eigene Wahl."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if language.resolved != AppLanguage.running {
                HStack {
                    Text(L("Takes effect after a restart.", "Gilt nach einem Neustart."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Restart now", "Jetzt neu starten")) {
                        // relaunchApp asks itself; the quit check must not ask a second time.
                        AppDelegate.confirmed = true
                        relaunchApp(running: store.allItems.filter { $0.state.isActive }.count, rollbacks: store.rollbackCountdowns.count)
                        AppDelegate.confirmed = false
                    }
                }
            }
        }
    }

    @ViewBuilder private var notificationsSection: some View {
        Section(L("Notifications", "Mitteilungen")) {
            Toggle(L("Notify when a deploy ends", "Mitteilung, wenn ein Deploy fertig ist"), isOn: $notifications)
            Picker(L("Daily reminder to deploy", "Tägliche Erinnerung zum Deployen"), selection: $reminderHour) {
                Text(L("Off", "Aus")).tag(0)
                ForEach(1...23, id: \.self) { Text(L("from \(uiHour($0))", "ab \(uiHour($0)) Uhr")).tag($0) }
            }
            .onChange(of: reminderHour) { _, h in if h > 0 { Notify.ask() } }
            .help(L("Only a reminder, and only when something waits. Nothing is deployed by itself.",
                    "Nur eine Erinnerung, und nur wenn etwas wartet. Es wird nichts von selbst deployt."))
            if reminderHour > 0 {
                Toggle(L("Remind only Monday to Friday", "Nur Montag bis Freitag erinnern"), isOn: $reminderWeekdays)
            }
            Picker(L("Summary of the day", "Tagesabschluss"), selection: $summaryHour) {
                Text(L("Off", "Aus")).tag(0)
                ForEach(12...23, id: \.self) { Text(L("from \(uiHour($0))", "ab \(uiHour($0)) Uhr")).tag($0) }
            }
            .onChange(of: summaryHour) { _, h in if h > 0 { Notify.ask() } }
            .help(L("How many deploys ended today and how many failed, from the history. Only when something ended.",
                    "Wie viele Deploys heute fertig wurden und wie viele fehlschlugen, aus dem Verlauf. Nur wenn etwas fertig wurde."))
            Toggle(L("A sound per result (live, failed)", "Ein Klang je Ergebnis (live, fehlgeschlagen)"), isOn: $resultSounds)
                .help(L("Glass when it is live, Basso when it failed, Pop when you cancelled.",
                        "Glass bei live, Basso bei Fehler, Pop beim Abbrechen."))
            NotifySoundToggles()
            AchievementsToggle()
            NotifyPreview(neutral: neutralNotifications)
            SessionMuteList()
            Toggle(L("Say when a deploy ends", "Ansagen, wenn ein Deploy fertig ist"), isOn: $speakResults)
                .help(L("Spoken by VoiceOver when it is on, else by the Mac's voice.", "Mit VoiceOver von VoiceOver, sonst von der Stimme des Macs."))
            if speakResults { SpeechSettings() }
            Toggle(L("Week in review on Mondays", "Wochenrückblick am Montag"), isOn: $weeklySummary)
                .onChange(of: weeklySummary) { _, on in if on { Notify.ask() } }
            Toggle(L("Week report as a file on Mondays", "Wochenbericht als Datei am Montag"), isOn: $weeklyReportFile)
                .help(L("Costs and this month's history as Markdown in ~/.config/deploys/reports. It stays on this Mac.",
                        "Kosten und Verlauf des Monats als Markdown in ~/.config/deploys/reports. Bleibt auf diesem Mac."))
                .onChange(of: weeklyReportFile) { _, on in if on { Notify.ask(); store.weekReportFileIfDue() } }
            if weeklyReportFile {
                Button(L("Show the report files", "Berichtsdateien zeigen")) {
                    try? FileManager.default.createDirectory(at: WeekReportFile.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    NSWorkspace.shared.open(WeekReportFile.folder)
                }.buttonStyle(.link).font(.caption)
            }
            // An explicit switch for what the stored hours say (the same hour twice is "off"): off keeps the hours, on gives 22:00 to 07:00 when there were none.
            Toggle(L("Quiet hours", "Ruhezeit"), isOn: Binding(
                get: { quietFrom != quietTo },
                set: { on in
                    if on { if quietFrom == quietTo { quietFrom = 22; quietTo = 7 } }
                    else { quietTo = quietFrom }
                }))
            HStack {
                Spacer()
                Picker(L("from", "von"), selection: $quietFrom) { ForEach(0...23, id: \.self) { Text(uiHour($0)).tag($0) } }
                    .labelsHidden().frame(width: 90)
                Text(L("to", "bis"))
                Picker(L("to", "bis"), selection: $quietTo) { ForEach(0...23, id: \.self) { Text(uiHour($0)).tag($0) } }
                    .labelsHidden().frame(width: 90)
            }
            .disabled(quietFrom == quietTo)
            .help(L("Inside these hours only failures notify; the rest comes as one note when they end. The same hour twice: off. macOS Focus applies as well.",
                    "In diesen Stunden melden sich nur Fehler; alles andere kommt gebündelt, wenn sie enden. Zweimal dieselbe Stunde: aus. Der macOS-Fokus gilt zusätzlich."))
            Text(SettingsText.quietHint(from: quietFrom, to: quietTo)).font(.caption).foregroundStyle(.secondary)
                .onChange(of: quietTo) { Notify.rescheduleDigest() }
                .onChange(of: quietFrom) { Notify.rescheduleDigest() }
            HStack {
                Text(L("Claude Code sessions quiet", "Claude-Code-Sitzungen still"))
                Spacer()
                Picker(L("from", "von"), selection: $sessionQuietFrom) { ForEach(0...23, id: \.self) { Text(uiHour($0)).tag($0) } }.fixedSize()
                Picker(L("to", "bis"), selection: $sessionQuietTo) { ForEach(0...23, id: \.self) { Text(uiHour($0)).tag($0) } }.fixedSize()
            }
            // Both are stored together: one alone would drop the default of DEPLOYS_CONTROL_QUIET for the other.
            .onChange(of: sessionQuietFrom) { UserDefaults.standard.set(sessionQuietTo, forKey: SessionControlText.quietToKey) }
            .onChange(of: sessionQuietTo) { UserDefaults.standard.set(sessionQuietFrom, forKey: SessionControlText.quietFromKey) }
            Text(L("Equal times: off. A hang or a question that lasts is told afterwards. Starts with DEPLOYS_CONTROL_QUIET when that is set.",
                   "Gleiche Zeiten: aus. Ein anhaltendes Hängen oder eine offene Frage wird danach gemeldet. Beginnt mit DEPLOYS_CONTROL_QUIET, wenn gesetzt."))
                .font(.caption).foregroundStyle(.secondary)
            // A Focus filter is set in System Settings → Focus; here it is only named (FocusFilter.swift).
            if focusRuleData != nil, let rule = FocusRule.current() {
                Label(L("Focus filter on: \(rule.summary)", "Fokusfilter an: \(rule.summary)"),
                      systemImage: "moon.fill").font(.caption).foregroundStyle(.secondary)
            }
            Toggle(L("Remind again when a failure was not looked at", "Noch einmal erinnern, wenn ein Fehler nicht angesehen wurde"),
                   isOn: $remindFailures)
            if remindFailures {
                Picker(L("Remind after", "Erinnern nach"), selection: $remindFailuresMinutes) {
                    ForEach(SettingsChoice.remindFailuresMinutes, id: \.self) { Text(L("\($0) minutes", "\($0) Minuten")).tag($0) }
                }
            }
            if notificationsDenied {
                HStack {
                    Text(L("Notifications are turned off for Deploy Center in System Settings.",
                           "Mitteilungen sind für Deploy Center in den Systemeinstellungen aus."))
                        .font(.caption).foregroundStyle(Color.warningText)
                    Spacer()
                    Button(L("Open System Settings", "Systemeinstellungen öffnen")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                }
            }
        }
    }

    @ViewBuilder private var updatesSection: some View {
        Section(L("Updates", "Updates")) {
            if let why = updates.failure {
                Label(L("Update failed: ", "Update fehlgeschlagen: ") + why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
                HStack {
                    Button(L("Try again", "Erneut versuchen")) { SoftwareUpdate.shared.check() }.disabled(!updates.canCheck)
                    Button(L("Download by hand", "Von Hand laden")) { SafeLink.open(URL(string: "https://github.com/Pschmetzer/deploy-center/releases/latest")!) }
                }
            }
            Toggle(L("Check for updates automatically", "Automatisch nach Updates suchen"), isOn: $checkUpdates)
                .onChange(of: checkUpdates) { _, on in SoftwareUpdate.shared.setAutomatic(on) }
            HStack {
                Button(L("Check now …", "Jetzt suchen …")) { SoftwareUpdate.shared.check() }
                    .disabled(!updates.canCheck)
                Spacer()
                Text(L("You have \(version)", "Du hast \(version)")).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("Updates come from deploycenter.app and GitHub, signed (EdDSA) and notarized; they install when no deploy is running.",
                   "Updates kommen von deploycenter.app und GitHub, signiert (EdDSA) und notarisiert; sie werden installiert, wenn kein Deploy läuft."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Platforms

    /// Which platforms the main window shows. Vercel and Render are on; others are switched on here,
    /// once the `deploys` script knows them. The ones still to come are listed apart, without a switch.
    @ViewBuilder private var platformsSection: some View {
        let rows = ProviderInfo.settingsRows(TabOrder.apply(store.providers))
        Section(L("Platforms", "Plattformen")) {
            let on = store.enabledProviders.count
            ForEach(rows.filter(\.available)) { row in
                let info = row.info
                let isOn = store.enabledProviders.contains { $0.id == info.id }
                // The script knows it, the window cannot list it yet: it can be switched off, not on.
                let cliOnly = info.platform == nil
                let last = isOn && on <= 1
                Toggle(isOn: Binding(get: { isOn }, set: { want in switchProvider(info, on: want) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(info.label)
                            if switching == info.id { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                        }
                        if cliOnly {
                            Text(L("Command line only (deploys); the window cannot show it yet",
                                   "Nur in der Kommandozeile (deploys); das Fenster kann es noch nicht zeigen"))
                                .font(.caption).foregroundStyle(.secondary)
                        } else if isOn, let c = SettingsText.connection(info.id, doctor: store.doctor) {
                            Label(c.text, systemImage: c.ok ? "checkmark.circle" : "exclamationmark.circle")
                                .font(.caption).foregroundStyle(c.ok ? Color.secondary : Color.warningText)
                        }
                    }
                }
                // Switches need `deploys providers`; the last platform that is on stays on.
                .disabled(!store.providersFromScript || switching != nil || last || (cliOnly && !isOn))
                .help(last ? L("At least one platform stays on.", "Mindestens eine Plattform bleibt an.")
                           : L("Drag onto another platform to change the order of the tabs.", "Auf eine andere Plattform ziehen, um die Reihenfolge der Tabs zu ändern."))
                .draggable(info.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    store.moveTab(id, onto: info.id)
                    return true
                }
            }
            if !store.providersFromScript {
                Text(L("This version of the deploys script always shows Vercel and Render.",
                       "Diese Version des deploys-Skripts zeigt immer Vercel und Render."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let switchResult { Text(switchResult).font(.caption).foregroundStyle(.secondary) }
            if let providerError {
                HStack(alignment: .top) {
                    Text(providerError).font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled)
                    Spacer()
                    if let f = failedSwitch, let info = store.providers.first(where: { $0.id == f.id }) {
                        Button(L("Try again", "Nochmal")) { switchProvider(info, on: f.on) }.disabled(switching != nil)
                    }
                }
            }
        }
        let planned = rows.filter { !$0.available }
        if !planned.isEmpty {
            Section {
                DisclosureGroup(L("Planned (\(planned.count))", "Geplant (\(planned.count))")) {
                    ForEach(planned) { Text($0.info.label).foregroundStyle(.secondary) }
                }
            } footer: {
                Text(L("Not in the deploys script yet; they get a switch once it knows them.",
                       "Noch nicht im deploys-Skript; sie bekommen einen Schalter, sobald es sie kennt."))
            }
        }
    }

    private func switchProvider(_ info: ProviderInfo, on want: Bool) {
        switching = info.id; providerError = nil; switchResult = nil; failedSwitch = nil
        Task {
            if let e = await store.setProvider(info.id, on: want) {
                providerError = e; failedSwitch = (info.id, want)
            } else if want {
                let n = info.platform.map { store.items[$0]?.count ?? 0 }
                switchResult = n.map { L("\(info.label): on, \(plural($0, "project", "projects")) loaded", "\(info.label): eingeschaltet, \(plural($0, "Projekt", "Projekte")) geladen") }
                    ?? L("\(info.label): on", "\(info.label): eingeschaltet")
            } else {
                switchResult = L("\(info.label): off", "\(info.label): ausgeschaltet")
            }
            switching = nil
        }
    }

    // MARK: Projects

    /// What the person marked on projects, kept on this Mac; each with a way back to none.
    @ViewBuilder private var projectsSection: some View {
        Section(L("Hidden projects", "Ausgeblendete Projekte")) {
            if let before = shownAgain, store.hidden.isEmpty {
                Button(L("Undo: hide the \(before.count) again", "Rückgängig: die \(before.count) wieder ausblenden")) {
                    store.hidden = before; UserDefaults.standard.set(before.sorted(), forKey: "hidden"); shownAgain = nil
                }
            }
            if store.hidden.isEmpty {
                Text(L("None. Hide a project from its row menu.", "Keine. Ein Projekt blendest du über das Zeilenmenü aus."))
                    .foregroundStyle(.secondary)
            } else {
                DisclosureGroup(L("\(store.hidden.count) hidden", "\(store.hidden.count) ausgeblendet")) {
                    if store.hidden.count > 8 {
                        TextField(L("Search hidden projects", "Ausgeblendete Projekte suchen"), text: $hiddenFilter).textFieldStyle(.roundedBorder)
                    }
                    // By platform, then by name; the search looks at the name and the platform.
                    let rows = store.hidden.map { (key: $0, name: hiddenName($0), platform: hiddenPlatform($0)) }
                        .filter { hiddenFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(hiddenFilter) || $0.platform.localizedCaseInsensitiveContains(hiddenFilter) }
                        .sorted { ($0.platform, $0.name.lowercased(), $0.key) < ($1.platform, $1.name.lowercased(), $1.key) }
                    ForEach(rows, id: \.key) { r in
                        let k = r.key
                        HStack {
                            Text(Demo.mask(r.name))
                            Text(r.platform).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(L("Show", "Zeigen")) { store.unhide(k) }
                        }
                    }
                }
                // One write and one change, not one per project.
                Button(L("Show all", "Alle zeigen")) { shownAgain = store.hidden; store.hidden = []; UserDefaults.standard.set([String](), forKey: "hidden") }
            }
        }
        Section(L("Marks", "Markierungen")) {
            ForEach(ProjectMarks.allCases) { m in
                let n = m.count(store, ignoredTriggers: ignoredTriggers)
                HStack {
                    Text(m.title)
                    Spacer()
                    Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
                    Button(L("Reset …", "Zurücksetzen …")) { clearMarks = m }.disabled(n == 0)
                }
            }
        }
    }

    private func clear(_ m: ProjectMarks) {
        if m == .ignoredTriggers { ignoredTriggers = "" } else { store.clearMarks(m) }
    }

    /// The name of a hidden project: from the list when it is there (Render keys hold the service id).
    private func hiddenName(_ k: String) -> String {
        if let i = allItems.first(where: { Store.key($0) == k }) { return i.name }
        return String(k.split(separator: "/", maxSplits: 1).last ?? Substring(k))
    }
    private func hiddenPlatform(_ k: String) -> String {
        ProviderInfo.label(for: String(k.split(separator: "/").first ?? ""))
    }

    // MARK: Deploy and costs

    @ViewBuilder private var deploySection: some View {
        Section(L("Deploy", "Deploy")) {
            Picker(L("Builds at the same time", "Builds gleichzeitig"), selection: $maxParallel) {
                ForEach(SettingsChoice.maxParallel, id: \.self) { Text("\($0)").tag($0) }
            }
            PlatformLimitPickers()
            TextField(L("Check before a live deploy (address)", "Vorab-Prüfung vor dem Live-Deploy (Adresse)"), text: $preflightURL, prompt: Text(verbatim: "https://staging.example.com/health"))
                .help(L("Must answer 200, else the app asks before it deploys. Empty: no check. A project can have its own address (row menu, check after deploy).",
                        "Muss 200 liefern, sonst fragt die App vor dem Deploy. Leer: keine Prüfung. Ein Projekt kann eine eigene Adresse haben (Zeilenmenü, Prüfung nach dem Deploy)."))
            Picker(L("Wait before a deploy starts", "Warten, bevor ein Deploy startet"), selection: $undoSeconds) {
                Text(L("No wait", "Nicht warten")).tag(0)
                ForEach(SettingsChoice.undoSeconds.filter { $0 > 0 }, id: \.self) { Text(L("\($0) seconds (cancel possible)", "\($0) Sekunden (Abbrechen möglich)")).tag($0) }
            }
            Toggle(L("Ask before a single deploy (row menu and palette)", "Vor einem Einzel-Deploy fragen (Zeilenmenü und Palette)"), isOn: $confirmSingle)
                .help(L("Deploying several projects always asks.", "Mehrere Projekte zu deployen fragt immer."))
            Picker(L("Warn when commits wait longer than", "Warnen, wenn Commits länger warten als"), selection: $staleDays) {
                Text(L("Off", "Aus")).tag(0)
                ForEach(SettingsChoice.staleDays.filter { $0 > 0 }, id: \.self) { Text(L("\($0) days", "\($0) Tage")).tag($0) }
            }
            Picker(L("Watch the site after going live", "Seite nach dem Live-Gang beobachten"), selection: $watchMinutes) {
                Text(L("Check once", "Einmal prüfen")).tag(0)
                ForEach([5, 15, 30], id: \.self) { Text(L("\($0) minutes, every minute", "\($0) Minuten, jede Minute")).tag($0) }
            }
            .help(L("Two failed answers in a row warn, or roll back where the project rolls back by itself (its details).",
                    "Zwei fehlgeschlagene Antworten hintereinander warnen, oder rollen zurück, wo das Projekt selbst zurückrollt (seine Details)."))
            Picker(L("Check the sites regularly", "Seiten regelmäßig prüfen"), selection: $siteCheckMinutes) {
                Text(L("Off", "Aus")).tag(0)
                ForEach([5, 15], id: \.self) { Text(L("Every \($0) minutes", "Alle \($0) Minuten")).tag($0) }
            }
            .help(L("Only while this Mac is awake. Two failures in a row send a message, and one more when the site answers again. Nothing is rolled back.",
                    "Nur solange der Mac wach ist. Zwei Fehler hintereinander melden sich, und noch einmal, wenn die Seite wieder antwortet. Nichts wird zurückgerollt."))
            Toggle(L("Neutral notifications (no project names)", "Neutrale Mitteilungen (ohne Projektnamen)"), isOn: $neutralNotifications)
                .help(L("The lock screen shows that a deploy needs a look, not which project or why.", "Der Sperrbildschirm zeigt, dass ein Deploy einen Blick braucht, nicht welches Projekt oder warum."))
            Toggle(L("Ask for a tick before database migrations go live", "Vor dem Live-Gang von Datenbank-Migrationen ein Häkchen verlangen"), isOn: $migrationCheck)
                .help(L("When the waiting commits change migration files, every live deploy of them asks first.",
                        "Ändern die wartenden Commits Migrationsdateien, fragt jeder Live-Deploy davon erst nach."))
            Toggle(L("Ask for Touch ID or the password before risky steps", "Vor riskanten Schritten nach Touch ID oder dem Passwort fragen"), isOn: Binding(
                get: { ownerCheck },
                // Switching it off is itself a risky step: whoever reaches the unlocked Mac must not end the check with one click.
                set: { on in
                    if on { ownerCheck = true; return }
                    Task { if await OwnerCheck.confirm(L("switch the owner check off", "die Eigentümerprüfung ausschalten")) { ownerCheck = false } }
                }))
                .help(L("Deploying several projects at once, a rollback by hand, and allowing auto-deploy. The automatic rollback after a failed check does not wait.",
                        "Mehrere Projekte auf einmal deployen, ein Rollback von Hand und Auto-Deploy erlauben. Das automatische Zurückrollen nach einem fehlgeschlagenen Check wartet nicht."))
            if ownerCheck {
                Toggle(L("… and before every single live deploy", "… und vor jedem einzelnen Live-Deploy"), isOn: Binding(
                    get: { ownerCheckEveryLive },
                    set: { on in
                        if on { ownerCheckEveryLive = true; return }
                        Task { if await OwnerCheck.confirm(L("switch the check before every deploy off", "die Prüfung vor jedem Deploy ausschalten")) { ownerCheckEveryLive = false } }
                    }))
                    .help(L("From a row, the menu bar, the palette, Shortcuts, a retry and a planned deploy. Previews never ask.",
                            "Aus einer Zeile, der Menüleiste, der Palette, Kurzbefehlen, bei „Nochmal“ und beim Planen. Vorschauen fragen nie."))
            }
            if ownerCheck, !OwnerCheck.available {
                Text(L("This Mac cannot ask for Touch ID or a password, so nothing is asked.", "Dieser Mac kann nicht nach Touch ID oder Passwort fragen, daher wird nichts abgefragt."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
        }
    }

    @ViewBuilder private var costsSection: some View {
        Section(L("Budget", "Budget")) {
            HStack {
                Text(L("Monthly build budget (0 = off)", "Monatliches Build-Budget (0 = aus)"))
                Spacer()
                TextField("0", value: $monthlyBudget, format: .currency(code: CostMoney.base).precision(.fractionLength(0...2)).locale(uiLocale))
                    .frame(width: 90).multilineTextAlignment(.trailing)
                    .accessibilityLabel(L("Monthly build budget in dollars", "Monatliches Build-Budget in Dollar"))
                    // A budget below zero means nothing; it becomes "off".
                    .onChange(of: monthlyBudget) { _, v in if v < 0 || !v.isFinite { monthlyBudget = 0 } }
                Stepper("", value: $monthlyBudget, in: 0...100_000, step: 10).labelsHidden()
                    .accessibilityLabel(L("Change the budget by 10 dollars", "Budget um 10 Dollar ändern"))
            }
            Text(SettingsText.budgetHint(budget: monthlyBudget, pace: store.costs.flatMap { Store.monthPace($0.days, today: CostsSheet.today()) }))
                .font(.caption).foregroundStyle(.secondary)
            if let s = store.staleNote("costs") { Text(s).font(.caption).foregroundStyle(Color.warningText) }
            HStack {
                Text(L("Usage credit in your plan per month (0 = none)", "Guthaben im Tarif pro Monat (0 = keins)"))
                Spacer()
                TextField("0", value: $includedCredit, format: .currency(code: CostMoney.base).precision(.fractionLength(0...2)).locale(uiLocale))
                    .frame(width: 90).multilineTextAlignment(.trailing)
                    .accessibilityLabel(L("Included usage credit per month in dollars", "Inklusiv-Guthaben pro Monat in Dollar"))
                    .onChange(of: includedCredit) { _, v in if v < 0 || !v.isFinite { includedCredit = 0 } }
            }
            Text(L("Vercel Pro includes $20. The costs sheet then says what is left to pay after it (an estimate; the invoice counts).",
                   "Vercel Pro enthält 20 $. Die Kosten-Ansicht sagt dann, was darüber hinaus anfällt (Schätzung; es zählt die Rechnung)."))
                .font(.caption).foregroundStyle(.secondary)
        }
        GoalsSection(store: store)
        Section(L("Savings", "Ersparnis")) { SavingsLink() }
    }

    /// Counts and times only: no project names, no error texts (they can hold names).
    private func diagnosticsText() -> String {
        let counts: [String: Int] = Dictionary(uniqueKeysWithValues: Platform.allCases.map { ($0.cli, store.items[$0]?.count ?? 0) })
        let gitlab: Int = Set(allItems.compactMap(\.repo).filter { GitHost(repo: $0) != .github }).count
        let d: Doctor? = store.doctor
        let jobs: [String] = d?.jobsMissing ?? []
        let failures: [String] = Platform.allCases.compactMap { p in
            store.lastLoadError[p].map { "\(p.cli) failed \(uiDate($0.at, date: .numeric, time: .shortened))" }
        }
        let base: String = SettingsText.diagnostics(version: version, os: ProcessInfo.processInfo.operatingSystemVersionString,
                                                    doctor: d, providers: store.providers, counts: counts,
                                                    gitlabRepos: gitlab, autofix: store.autofix, script: store.scriptVersion)
        let perl: String = d?.perl.map { String($0) } ?? "?"
        let curl: String = d?.curl.map { String($0) } ?? "?"
        let extra: [String] = [
            "language \(AppLanguage.running.rawValue), observer \(store.observer)",
            "perl \(perl), curl \(curl)",
            "last load error: " + (failures.isEmpty ? "none" : failures.joined(separator: "; ")),
            "jobs missing tools: " + (jobs.isEmpty ? "none" : jobs.joined(separator: ", ")),
        ]
        // Never the group's id: it holds the team id.
        let widgets = DeploySnapshot.appGroup == nil ? "no app group" : DeploySnapshot.groupURL == nil ? "no container" : "ok"
        return base + "\n" + (extra + ["widgets: " + widgets, BuildStamp.current]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: Help

    @ViewBuilder private var helpSection: some View {
        Section(L("Help", "Hilfe")) {
            Button(L("Open the error log", "Fehlerprotokoll öffnen")) {
                Log.reveal()
            }
            CopyButton(title: L("Copy diagnostics", "Diagnose kopieren")) { diagnosticsText() }
            Button(L("Show the first-start guide again", "Erststart-Anleitung wieder zeigen")) {
                UserDefaults.standard.set(false, forKey: FirstStart.key)
                UserDefaults.standard.removeObject(forKey: FirstStartPlan.claudeKey)
                MainWindowFront.bringUp(openWindow)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { PaletteCenter.shared.ask("firstStart") }
            }
            Text(L("Diagnostics: versions and what is connected; no names, no keys.", "Diagnose: Versionen und was verbunden ist; keine Namen, keine Schlüssel."))
                .font(.caption).foregroundStyle(.secondary)
            Text(L("Version ", "Version ") + version
                 + L(" · no telemetry; GitHub, GitLab and every platform are asked with your own logins and keys",
                     " · keine Telemetrie; GitHub, GitLab und jede Plattform werden mit deinen eigenen Anmeldungen und Schlüsseln gefragt"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var shortcutsSection: some View {
        Section(L("Keyboard shortcuts", "Tastenkürzel")) {
            ForEach(SettingsText.shortcutGroups) { g in
                DisclosureGroup(g.name) {
                    ForEach(g.entries) { e in
                        LabeledContent(e.title) { Text(e.keys).monospaced().foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

@MainActor private func open(_ s: String) { if let u = URL(string: s) { SafeLink.open(u) } }

/// Every way out (⌘Q, the Dock's Quit, the menu bar, logging out) asks first while deploys run,
/// and the Dock badge follows the store even with the window closed.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: Store?
    /// Set once the person already said yes (the restart in Settings asks itself).
    static var confirmed = false
    private var badge: AnyCancellable?

    /// The Dock icon's menu: reload, and "deploy everything with changes", which opens the window
    /// at the usual confirmation (nothing starts from the Dock).
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: L("Reload", "Neu laden"), action: #selector(dockReload), keyEquivalent: "").target = self
        if let s = store { DockProjects.add(to: m, store: s, target: self, action: #selector(dockShow(_:))) }
        if let s = store, s.waiting.projects > 0, !s.observer {
            m.addItem(withTitle: L("Deploy everything with changes …", "Alles mit Änderungen deployen …"), action: #selector(dockDeployAll), keyEquivalent: "").target = self
        }
        return m
    }
    /// Like ⌘R in the window: the lists, then the costs and triggers when they are due.
    @objc private func dockReload() { Task { await store?.autoRefresh(); await store?.loadExtrasIfDue() } }
    @objc private func dockShow(_ sender: NSMenuItem) {
        guard let s = store, let key = sender.representedObject as? String, let i = s.allItems.first(where: { Store.key($0) == key }) else { return }
        NSApp.activate(ignoringOtherApps: true)
        s.show(i)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        else { s.windowRequest += 1 }
    }
    @objc private func dockDeployAll() {
        guard let s = store else { return }
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) { w.makeKeyAndOrderFront(nil) }
        else { s.windowRequest += 1 }
        s.pendingDeployAll = true
    }

    /// Nothing the person paused in "Relieve the Mac" stays frozen after Deploy Center (ReliefView.swift).
    func applicationWillTerminate(_ notification: Notification) { ReliefCenter.shared.resumeAll() }

    // Before the launch ends, so the click on a notification that started the app is not lost.
    func applicationWillFinishLaunching(_ notification: Notification) {
        if Notify.available { NotifyRouter.shared.install() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CrashLog.install()   // an uncaught exception leaves a line in DeployCenter.log
        // The login shell's PATH takes seconds: read on a thread of its own, not on one of the async pool.
        Thread.detachNewThread { _ = Tool.searchPath }
        FocusRule.scheduleExpiry()
        SessionsWatch.shared.start(); DesktopSessionsMonitor.shared.start(); CloudCleaner.shared.start(); PRsWatch.shared.start(); StatusAlertsWatch.shared.start(); StrandedMonitor.shared.start(); ReportAuto.start(); SelfWatch.start()
        ScheduledExports.shared.watch()
        KeepAwake.shared.start()
        HeadphoneTalk.shared.update()
    }

    func attach(_ s: Store) {
        guard store !== s else { return }
        store = s
        // After the change, not before it (objectWillChange fires first).
        // At most four times a second: every published change fires, and each count walks all rows.
        badge = s.objectWillChange.receive(on: RunLoop.main).throttle(for: .milliseconds(250), scheduler: RunLoop.main, latest: true).sink { [weak s] _ in
            guard let s else { return }
            let n = s.menuWaitingProjects
            // "!" for a failed deploy, so the badge does not look calm while something is broken.
            let broken = s.hasFailedDeploy && !MenuBarSummary.failed(s.allItems, hidden: { s.menuHidden($0) }).isEmpty
            let label = broken ? (n > 0 ? "\(n)!" : "!") : (n > 0 ? "\(n)" : nil)
            if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
        }
    }

    private var running: Int { store.map { $0.allItems.filter { $0.state.isActive }.count } ?? 0 }

    /// Asks while deploys run; true when it may go on.
    /// Queued rows count as running (their state is active); a rollback still counting down is asked about too.
    func confirmLeaving(restart: Bool = false) -> Bool { confirmQuit(running: running, rollbacks: store?.rollbackCountdowns.count ?? 0, restart: restart) }

    /// What is still held in memory or on a write queue goes to disk before the app ends.
    private func flushAll() { store?.flushSelectionSave(); Store.flushMessages(); Journal.flush(); Log.flush() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !Self.confirmed { guard confirmLeaving() else { return .terminateCancel } }
        flushAll()
        // A team agent would go on changing files with nobody reading its answer.
        AgentsStore.shared.stopAll()
        // Sleep with the lid closed that the app turned off goes back on first (asks for the password); quits either way.
        if KeepAwake.shared.lidNeedsRestore {
            KeepAwake.shared.restoreLidBeforeQuit { NSApp.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        return .terminateNow
    }
}

@main
struct DeployCenterApp: App {
    /// One store for the window and the menu bar, so both show the same counts.
    @StateObject private var store: Store
    @AppStorage(MenuBarSummary.Counter.key) private var menuCounter = "waiting"
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var updates = SoftwareUpdate.shared
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("demoMode") private var demoMode = false
    /// The performance guard's dot next to the icon (PerfGuard.swift), or the load per core as a number.
    @AppStorage("perfIndicator") private var perfIndicator = true
    @AppStorage("perfMenuNumber") private var perfNumber = false
    @ObservedObject private var perf = PerfMonitor.shared

    @Environment(\.openWindow) private var openWindow

    init() {
        let store = Store()
        _store = StateObject(wrappedValue: store)
        JournalRowActions.shared = JournalRowActions.make(store: store)
        // A speed round runs the script inside the app bundle: a restart waits for its end too.
        SoftwareUpdate.shared.isBusy = { [weak store] in (store?.deploysBusy ?? false) || SpeedWatch.shared.status?.now?.at != nil }
        // No menu bar and no Dock icon would leave the app without any way in.
        let d = UserDefaults.standard
        if d.object(forKey: "showMenuBar") as? Bool == false && d.bool(forKey: "hideDock") { d.set(false, forKey: "hideDock") }
    }

    var body: some Scene {
        WindowGroup("Deploy Center", id: "main") {
            ContentView(store: store)
                .panelHelp(.projects)
                .modifier(OpensSettingsOnRequest(store: store))
                .task { appDelegate.attach(store); await ClaudeNudge.refresh() }
                // deploycenter://select?project=name (or platform:name) shows exactly that project in the
                // window; deploycenter://settings/claude opens that tab of Settings. A link only shows:
                // it never ticks, queues or starts a build, since any web page could open one.
                .onOpenURL { url in
                    guard url.scheme == "deploycenter" else { return }
                    if let tab = SettingsNav.tab(from: url) { store.openSettings(tab); return }
                    if let info = DeepLink.info(url) { InfoWatch.shared.target = info; openWindow(id: "info"); NSApp.activate(ignoringOtherApps: true); return }
                    // deploycenter://agents?thread=<id>: the Agents window, on that thread (only shows).
                    if url.host?.lowercased() == "agents" {
                        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "thread" })?.value.flatMap { UUID(uuidString: $0) }
                        AgentsStore.shared.requested = id
                        openWindow(id: "agents"); NSApp.activate(ignoringOtherApps: true); return
                    }
                    if url.host?.lowercased() == "video" { openWindow(id: "video", value: DeepLink.videoPath(url) ?? ""); NSApp.activate(ignoringOtherApps: true); return }
                    if let panel = DeepLink.panel(url) {
                        switch panel {
                        case .disk: openWindow(id: "clean")
                        // Only the window with its filter and the live view: nothing is ticked or switched.
                        case .waiting: UserDefaults.standard.set(true, forKey: "showAll"); UserDefaults.standard.set(true, forKey: "onlyChanged"); TabFilter.reset(); store.windowRequest += 1
                        case .speed: openWindow(id: "speed")
                        case .sessions: openWindow(id: "sessions")
                        case .report(let days):
                            if let days { let r = DeepLink.reportSettings(days: days); UserDefaults.standard.set(r.choice, forKey: "reportDays"); UserDefaults.standard.set(r.custom, forKey: "reportCustomDays") }
                            openWindow(id: "report")
                        case .costs: store.openSettings(.costs); return
                        case .control: SessionControlStore.shared.marked = DeepLink.session(url); openWindow(id: "control")
                        case .hub: openWindow(id: "hub")
                        case .prs: store.openSettings(.deploy, anchor: "prs"); return
                        case .journal(let project):
                            // The history is a sheet of the main window: the link shows the project it names there.
                            if let project, let req = Store.showRequest(project, items: store.allItems) { store.pendingShow = req }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { PaletteCenter.shared.ask("journal") }
                        }
                        NSApp.activate(ignoringOtherApps: true)
                        return
                    }
                    guard let action = DeepLink.action(url), let req = Store.showRequest(action.project, items: store.allItems) else { return }
                    switch action.kind {
                    case .select: store.pendingShow = req
                    // deploycenter://log?project=name: the build log of that project, read only; with no single match the project is shown.
                    case .log:
                        if let key = req.key { store.pendingLogLine = action.line; store.pendingLog = key; store.windowRequest += 1 } else { store.pendingShow = req }
                    }
                }
                // A Spotlight hit: the project is found in the window, never deployed.
                .onContinueUserActivity(CSSearchableItemActionType) { a in
                    guard let key = a.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                    if let path = VideoProject.spotlightPath(key) { openWindow(id: "video", value: path); return }
                    guard let i = store.item(key: key) else { return }
                    store.show(i)
                }
                // A project handed off from the iPhone app: shown, never deployed.
                .onContinueUserActivity(Handoff.type) { a in
                    guard let key = a.userInfo?["project"] as? String,
                          let i = Handoff.item(for: key, in: store.allItems) else { return }
                    store.show(i)
                }
        }
            .windowResizability(.contentMinSize)
        .commands {
            WindowCommands()
            DiskCleanCommand()
            StartupItemsCommand()
            AppUpdatesCommand()
            RepoCareCommand()
            PresetManagerCommand()
            ReportCommand()
            SampleTourCommand()
            // Edit → Find (⌘F): the build log's find bar. In the main window ⌘F still goes to the search.
            TextEditingCommands()
            // View menu: demo mode without opening Settings (⌥⌘D is the system's Dock shortcut).
            CommandGroup(after: .toolbar) {
                Toggle(L("Demo Mode", "Demo-Modus"), isOn: $demoMode).keyboardShortcut("d", modifiers: [.command, .shift])
                Button(L("All Sessions …", "Alle Sitzungen …")) { openWindow(id: "hub") }
                Button(L("Project Table …", "Projekt-Tabelle …")) { openWindow(id: "projecttable") }
                Button(L("Claude Browser", "Claude-Browser")) { ClaudeBrowser.shared.open() }
                Button(L("New Cloud Session …", "Neue Cloud-Sitzung …")) { ClaudeBrowser.shared.open(); ClaudeBrowser.shared.composing = true }
                Button(L("Browser with Claude and ChatGPT", "Browser mit Claude und ChatGPT")) { AppBrowser.shared.open() }
                Button(L("Open failed builds", "Fehlgeschlagene Builds öffnen")) { AppBrowser.shared.open(); Task { await AppBrowser.shared.openFailedBuilds() } }
                Button(L("Video Editor …", "Video-Editor …")) { openWindow(id: "video") }.keyboardShortcut("v", modifiers: [.command, .control])
                Button(L("Performance of this Mac …", "Leistung dieses Macs …")) { openWindow(id: "performance") }.keyboardShortcut("p", modifiers: [.command, .option])
            }
            CommandGroup(after: .appInfo) {
                if let since = updates.waitingSince {
                    Text(L("Update ready – waits for running deploys", "Update bereit – wartet auf laufende Deploys"))
                    if Date().timeIntervalSince(since) >= SoftwareUpdate.patience {
                        Button(L("Install anyway", "Jetzt trotzdem installieren")) { SoftwareUpdate.shared.installAnyway() }
                    }
                }
                if let why = updates.failure {
                    Text(why)
                    Button(L("Update failed – try again", "Update fehlgeschlagen – erneut versuchen")) { SoftwareUpdate.shared.check() }
                }
                Button(L("Check for Updates …", "Nach Updates suchen …")) { SoftwareUpdate.shared.check() }
                    .disabled(!updates.canCheck)
            }
            CommandGroup(replacing: .help) {
                Button(L("Deploy Center on GitHub", "Deploy Center auf GitHub")) { open("https://github.com/\(Updater.repo)#readme") }
                Button(L("What's new", "Was ist neu")) { NotificationCenter.default.post(name: WhatsNew.show, object: nil) }
                Button(L("Report a problem …", "Problem melden …")) { open("https://github.com/\(Updater.repo)/issues/new/choose") }
                Divider()
                Button(L("Open the error log", "Fehlerprotokoll öffnen")) {
                    Log.reveal()
                }
            }
        }
        // One project in a window of its own (FEA-124), by Store.key; the main window stays as it is.
        WindowGroup(L("Project", "Projekt"), id: "project", for: String.self) { $key in
            ProjectWindow(store: store, key: key ?? "")
        }
        // A cut from OpenMontage (edit_decisions.json) to trim, reorder and export (app/VideoEditor.swift).
        WindowGroup(L("Video Editor", "Video-Editor"), id: "video", for: String.self) { $path in
            VideoEditorView(path: path ?? "")
        }
        .defaultSize(width: 1200, height: 860)
        // Claude Code cloud sessions on GitHub: done, waiting, stuck (app/Sessions.swift).
        Window(L("Cloud Sessions", "Cloud-Sitzungen"), id: "sessions") { SessionsView().panelHelp(.cloudSessions) }
        // Claude Code sessions on this Mac: message, stop, end a hung test (app/SessionControl.swift).
        Window(L("Claude Code Sessions", "Claude-Code-Sitzungen"), id: "control") { SessionControlView().panelHelp(.localSessions) }
        // The pull requests that need you: review asked, changes requested, new comments, conflicts (app/PRInbox.swift).
        Window(L("Review Inbox", "Review-Eingang"), id: "prinbox") { PRInboxView() }
        // Every session in one window, with the form for a new one (app/SessionsHub.swift).
        Window(L("All Sessions", "Alle Sitzungen"), id: "hub") { SessionsHubView() }
        // Agents: give a task to a Claude agent and chat with it, and with the running sessions (app/Agents.swift).
        Window(L("Agents", "Agents"), id: "agents") { AgentsView() }
        // What waits for a person, to tick off (app/Todo.swift).
        Window(L("Your list", "Deine Liste"), id: "todo") { TodoView() }.defaultSize(width: 620, height: 560)
        // Free disk space: a report of old worktrees, deleted only after a click and a confirmation.
        // What the checks found per repo and which fix pull requests followed (app/InfoCenter.swift).
        Window(L("Info Center", "Info-Center"), id: "info") { InfoCenterView(store: store) }
            .defaultSize(width: 1100, height: 700)
        Window(L("Speed Mode Live", "Speed-Modus live"), id: "speed") { SpeedLiveView(store: store) }
            .defaultSize(width: 760, height: 560)
        // How full this Mac was: large charts, the week, a table and an export (app/PerfWindow.swift).
        Window(L("Performance", "Leistung"), id: "performance") { PerfWindowView() }
            .defaultSize(width: 980, height: 820)
        Window(L("Project Table", "Projekt-Tabelle"), id: "projecttable") { ProjectTableView(store: store) }
            .defaultSize(width: 900, height: 520)
        Window(L("Startup Items", "Startdienste"), id: "startup") { StartupItemsView() }
        Window(L("App Updates", "App-Updates"), id: "updates") { AppUpdatesView() }
        Window(L("Free Disk Space", "Speicher freigeben"), id: "clean") { DiskCleanView().panelHelp(.disk) }
        // Local checkouts against origin/main: fast-forward and back to main, never a checkout with changes (app/RepoCare.swift).
        // Daily Claude tasks as a grid, repo by prompt block, with presets (app/PresetManager.swift).
        Window(L("Daily Tasks", "Tägliche Aufgaben"), id: "presets") { PresetManagerView(store: store) }
            .defaultSize(width: 900, height: 600)
        Window(L("Repo Upkeep", "Repo-Pflege"), id: "repos") { RepoCareView().panelHelp(.repos) }
        // The weekly and monthly report: deploys, failures, build minutes, savings; CSV and PDF (app/Report.swift).
        Window(L("Report", "Bericht"), id: "report") { ReportView().panelHelp(.report) }
        // Made-up projects and a four-step guide, for trying the app without an account; it never deploys (app/SampleTour.swift).
        Window(L("Sample Projects", "Beispielprojekte"), id: "sample") { SampleTourView(store: store) }
        // Every project as a large tile, for a screen on the wall; look only (app/WallDisplay.swift).
        Window(L("Wall Display", "Wandanzeige"), id: "wall") { WallDisplayView(store: store) }
            .defaultSize(width: 1100, height: 700)
        Settings { SettingsView(store: store) }
        // The number beside the menu bar icon: what "Menu bar shows" picked.
        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarContent(store: store)
        } label: {
            // Projects, as on the Dock badge and in the window's title.
            let n = store.menuWaitingProjects
            // No array of all items: this label is built on every change of the store.
            let active = store.items.values.contains { $0.contains { $0.isRunning } }
            let failed = !active && store.hasFailedDeploy && !MenuBarSummary.failed(store.allItems, hidden: { store.menuHidden($0) }).isEmpty   // a muted failure shows no warning
            // Over the monthly budget at this pace: a dollar sign, unless something more urgent shows.
            let budget = UserDefaults.standard.double(forKey: "monthlyBudget")
            let overBudget = budget > 0 && (store.monthPace ?? 0) > budget
            // What the icon shows beyond deploys, for VoiceOver: the dollar sign and the dot for this Mac's load.
            let spokenBudget: String = overBudget ? ", " + L("over budget", "über Budget") : ""
            let spokenLoad: String = perfIndicator && (perf.shown != nil || perf.tried) && perf.health != .level(.green) ? ", " + perf.health.text : ""
            // One image: the menu bar shows only the first image of the label, so the performance guard's dot is
            // drawn into the icon (PerfMonitor.icon) instead of standing next to it.
            Image(nsImage: PerfMonitor.icon(active ? "paperplane.fill" : (failed ? "exclamationmark.triangle.fill" : (overBudget ? "dollarsign.circle.fill" : "paperplane")),
                                            health: perfIndicator && (perf.shown != nil || perf.tried) ? perf.health : nil,
                                            number: perfNumber ? PerfPillText.menuNumber(perf.health, perf.shown) : nil))
                .task { appDelegate.attach(store); store.boot(); SpeedWatch.shared.start(); PerfMonitor.shared.start(); LocalSessionsMonitor.shared.start(); SessionControlStore.shared.start(); ClaudeUsageWatch.shared.start(); InfoWatch.shared.start(); GlobalHotKey.nextWaiting.update() }
                .modifier(OpensSettingsOnRequest(store: store))
                .accessibilityLabel("Deploy Center")
                .accessibilityValue((active ? L("deploying", "deployt gerade")
                    : failed ? L("a deploy failed", "ein Deploy ist fehlgeschlagen")
                    : MenuBarSummary.text(waiting: n, failed: MenuBarSummary.failed(store.allItems, hidden: { store.menuHidden($0) }).count)
                        ?? MenuBarSummary.muted(store.waiting.projects - n) ?? store.liveDoubt() ?? L("everything is live", "alles ist live")) + spokenBudget + spokenLoad)
            MenuCounterText(choice: MenuBarSummary.Counter(rawValue: menuCounter) ?? .waiting, waiting: n,
                            failed: MenuBarSummary.failed(store.allItems, hidden: { store.menuHidden($0) }).count,
                            critical: MenuBarSummary.failed(store.allItems, hidden: { store.menuHidden($0) }).filter { store.isCritical($0) }.count,
                            autoOn: store.allItems.contains { $0.auto && !store.isHidden($0) })
        }
    }
}

/// The number beside the menu bar icon, following the speed status and the disk as they change.
struct MenuCounterText: View {
    let choice: MenuBarSummary.Counter
    let waiting: Int
    let failed: Int
    /// Failed projects that are marked critical (the "critical" choice of the counter).
    var critical: Int = 0
    /// Auto-deploy is still on somewhere: a dot after the number, so it shows without opening the menu.
    var autoOn = false
    @ObservedObject private var speed = SpeedWatch.shared
    @ObservedObject private var disk = DiskModel.shared
    @ObservedObject private var awake = KeepAwake.shared
    @ObservedObject private var claude = ClaudeUsageWatch.shared
    @ObservedObject private var info = InfoWatch.shared
    var body: some View {
        // A sun while the Mac is kept awake (KeepAwake.swift), so it shows at a glance.
        let sun = awake.on ? "☀︎" : nil
        let t = MenuBarSummary.counter(choice, waiting: waiting, failed: failed, backlog: speed.status?.backlog, freeBytes: disk.freeBytes, critical: critical, claudeTokens: claude.today?.total.tokens, codexHigh: info.high)
        let line = [t, autoOn ? "•" : nil, sun].compactMap({ $0 }).joined(separator: " ")
        if !line.isEmpty { Text(line) }
    }
}

/// The menu bar: what waits to go live, and a way to the window. Deploying stays in the window,
/// where the confirmation is.
struct MenuBarContent: View {
    @ObservedObject var store: Store
    @AppStorage(Tips.key) private var tipOn = true
    @AppStorage(MenuBarSummary.Counter.key) private var menuCounter = "waiting"
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("demoMode") private var demoMode = false
    @AppStorage("onlyChanged") private var onlyChanged = false
    @AppStorage("showAll") private var showAll = false
    @AppStorage("perfIndicator") private var perfIndicator = true
    @AppStorage(LocalSessionsMonitor.key) private var localSessionsIndicator = true
    @ObservedObject private var sessions = SessionsWatch.shared
    @ObservedObject private var claudeUsage = ClaudeUsageWatch.shared

    private func openMain() { MainWindowFront.bringUp(openWindow) }

    var body: some View {
        let w = store.menuWaiting
        let all = store.waiting.projects   // muted ones included: they are still not live, and "deploy all" takes them
        // The same rule as the count (Store.isWaiting): hidden projects stay out.
        let changed = store.allItems.filter { store.isWaiting($0) && !store.isMenuMuted($0) }
            .sorted { ($0.pendingCommits ?? 0) > ($1.pendingCommits ?? 0) }
        let connected = Platform.allCases.filter { p in
            guard store.isEnabled(p), let d = store.doctor else { return false }
            return p == .vercel ? d.vercelLoggedIn : d.renderKey
        }
        let failedRows = MenuBarSummary.failed(store.allItems, hidden: { store.menuHidden($0) })
        let failed = connected.filter { store.lastLoadError[$0] != nil }
        let unread = connected.filter { store.listState($0) == .notLoaded }
        MenuStateLine(store: store, failedRows: failedRows, openMain: openMain)
        Divider()
        ChromeSignInTools()
        if store.doctor == nil, store.doctorError != nil {
            Text(L("Access check failed", "Zugangsprüfung fehlgeschlagen"))
            Button(L("Try again", "Nochmal")) { Task { await store.start() } }
        } else if store.doctor == nil {
            Text(L("Checking access …", "Prüfe Zugang …"))
        } else if connected.isEmpty {
            Text(L("Nothing connected yet", "Noch nichts verbunden"))
        }
        // The reason is in the window, with "Try again": the item opens it there.
        ForEach(failed, id: \.self) { p in
            Button {
                showAll = false; UserDefaults.standard.set(p.cli, forKey: "lastPlatform"); openMain()
            } label: {
                Label(L("\(p.rawValue) could not be loaded – show why …", "\(p.rawValue) konnte nicht geladen werden – Grund zeigen …"), systemImage: "exclamationmark.triangle")
            }
        }
        if !unread.isEmpty && failed.isEmpty && changed.count > 0 {
            Text(L("Not loaded yet: ", "Noch nicht geladen: ") + unread.map(\.rawValue).joined(separator: ", "))
        }
        if changed.count == 0 {
            // Only said when it is known: every list in use is connected, read and current; else what is missing.
            if let muted = MenuBarSummary.muted(all) {
                Button(muted + " …") { showAll = true; onlyChanged = true; openMain() }
            } else if !connected.isEmpty || !store.loadedAt.isEmpty {
                if let doubt = store.liveDoubt() { Label(doubt, systemImage: "questionmark.circle") }
                else { Label(L("Everything merged is live", "Alles Gemergte ist live"), systemImage: "checkmark.circle") }
            }
            // Nothing waits any more, but builds still run (the last waiting project was started).
            if let line = MenuBarSummary.text(waiting: 0, failed: 0, building: MenuBarSummary.building(store.allItems, hidden: { store.menuHidden($0) })) {
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(L(plural(changed.count, "project", "projects") + " waiting · " + plural(w.prs, "merged PR", "merged PRs") + " not live",
                   plural(changed.count, "Projekt wartet", "Projekte warten") + " · " + plural(w.prs, "gemergter PR", "gemergte PRs") + " nicht live"))
            if let line = MenuBarSummary.text(waiting: changed.count, failed: failedRows.count, building: MenuBarSummary.building(store.allItems, hidden: { store.menuHidden($0) })) { Text(line).font(.caption).foregroundStyle(.secondary) }
            Divider()
            // ⌘1 – ⌘9 while the menu is open: the first nine show their project in the window (never a deploy).
            ForEach(Array(changed.prefix(12).enumerated()), id: \.element.id) { n, i in
                Button("\(Demo.mask(i.name))  –  \(Row.waitingText(i))") {
                    store.show(i)
                    openMain()
                }
                .keyboardShortcut(MenuBarSummary.digit(n).map { KeyboardShortcut(KeyEquivalent($0), modifiers: .command) })
            }
            if changed.count > 12 {
                // Opens the window with everything that waits, not only the first twelve.
                Button(L("and \(changed.count - 12) more …", "und \(changed.count - 12) weitere …")) {
                    TabFilter.reset(); showAll = true; onlyChanged = true; openMain()
                }
            }
        }
        if let last = MenuBarSummary.lastLive(store.allItems, hidden: { store.menuHidden($0) }), let at = last.lastAt {
            let line = MenuBarSummary.lastLiveLine(Demo.mask(last.name), at: at)
            if let u = last.link.flatMap(URL.init(string:)) {
                Menu(line) { Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) } }
            } else { Text(line) }
        }
        if !failedRows.isEmpty {
            Divider()
            Text(L("Failed", "Fehlgeschlagen"))
            ForEach(failedRows.prefix(8)) { i in
                Button { store.show(i); openMain() } label: {
                    Label(Demo.mask(i.name), systemImage: "xmark.octagon")
                }
            }
            // ⌘L while the menu is open: the build log of the first failed project (only shows it).
            if let first = failedRows.first(where: { store.provider($0.platform)?.caps.logs != false }) {
                Button(L("Build log of \(Demo.mask(first.name)) …", "Build-Log von \(Demo.mask(first.name)) …")) {
                    store.pendingLog = Store.key(first); openMain()
                }
                .keyboardShortcut("l")
            }
            if failedRows.count > 8 {
                Button(L("and \(failedRows.count - 8) more …", "und \(failedRows.count - 8) weitere …")) {
                    TabFilter.reset(); showAll = true; onlyChanged = false; openMain()
                }
            }
            Divider()
        }
        MenuBarProjectActions(store: store, rows: changed + failedRows.filter { f in !changed.contains { $0.id == f.id && $0.platform == f.platform } }, openMain: openMain)
        if w.openPRs > 0 {
            Text(L("\(plural(w.openPRs, "PR", "PRs")) still open", "\(plural(w.openPRs, "PR", "PRs")) noch offen"))
        }
        let auto = Platform.allCases.reduce(0) { $0 + store.autoOn($1).count }
        if auto > 0 {
            Text(L("Auto-deploy is still on for \(auto) \(auto == 1 ? "project" : "projects") (costs build minutes)",
                   "Auto-Deploy ist noch an bei \(auto) \(auto == 1 ? "Projekt" : "Projekten") (kostet Build-Minuten)"))
        }
        AutofixMenuSection(store: store)
        ForEach(store.providerIssues, id: \.self) { Text("⚠︎ " + $0) }
        if perfIndicator { PerfMenuSection() }
        if localSessionsIndicator { LocalSessionsMenuSection() }
        if localSessionsIndicator { DesktopSessionsMenuSection() }
        if localSessionsIndicator { SessionFlowMenuSection() }
        if localSessionsIndicator { SessionControlMenuSection() }
        Button(L("All Sessions …", "Alle Sitzungen …")) { openWindow(id: "hub"); NSApp.activate(ignoringOtherApps: true) }
        Button(L("Agents …", "Agents …")) { openWindow(id: "agents"); NSApp.activate(ignoringOtherApps: true) }
        Button(L("Video Editor …", "Video-Editor …")) { openWindow(id: "video"); NSApp.activate(ignoringOtherApps: true) }
        StrandedMenuSection()
        PRsMenuSection()
        AppleSetupMenuSection()
        SpeedMenuSection()
        UpdateMenuSection()
        if tipOn {
            let week = Tips.firstWeek(start: UserDefaults.standard.object(forKey: Tips.firstDayKey) as? Date, hasCheckPath: store.healthPathCount > 0,
                                      hasBudget: UserDefaults.standard.double(forKey: "monthlyBudget") > 0, autoOn: store.allItems.filter(\.auto).count)
            let tip = Tips.entry(failed: failedRows.count, backlog: SpeedWatch.shared.status?.backlog ?? 0, speedOn: SpeedWatch.shared.status?.on == true, firstWeek: week)
            if let action = tip.action {
                // A tip about something the app can do shows it: the window opens and does it.
                Button(L("Tip: ", "Tipp: ") + tip.text) { openMain(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { Tips.run(action) } }
            } else {
                Text(L("Tip: ", "Tipp: ") + tip.text).foregroundStyle(.secondary)
            }
        }
        // Stopping needs no confirmation in the window either; it is the same cancel as the row's.
        let active = store.allItems.filter { $0.state.isActive }.sorted { $0.name < $1.name }
        if !active.isEmpty {
            Divider()
            ForEach(active.prefix(8)) { i in
                Button(L("Cancel \(Demo.mask(i.name))", "\(Demo.mask(i.name)) abbrechen")) { store.cancel(i) }
            }
            if active.count > 8 { Text(L("and \(active.count - 8) more", "und \(active.count - 8) weitere")) }
            if active.count > 1, !store.observer {
                Button(L("Cancel all \(active.count) deploys …", "Alle \(active.count) Deploys abbrechen …")) {
                    let a = NSAlert()
                    a.messageText = L("Cancel all \(active.count) deploys?", "Alle \(active.count) Deploys abbrechen?")
                    a.informativeText = active.map { Demo.mask($0.name) }.joined(separator: ", ")
                    // The safe answer is the default (Return); stopping is the second button.
                    a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
                    a.addButton(withTitle: L("Cancel deploys", "Deploys abbrechen")).hasDestructiveAction = true
                    NSApp.activate(ignoringOtherApps: true)
                    if a.runModal() == .alertSecondButtonReturn { store.cancelAll() }
                }
            }
        }
        Divider()
        Button(L("Open Deploy Center", "Deploy Center öffnen")) {
            openMain()
        }
        .keyboardShortcut("o")
        Button(sessions.menuTitle) { openWindow(id: "sessions"); NSApp.activate(ignoringOtherApps: true) }
        Button(L("Browser with Claude and ChatGPT …", "Browser mit Claude und ChatGPT …")) { AppBrowser.shared.open() }
        if all > 0 && !store.observer {
            Button(L("Deploy everything with changes …", "Alles mit Änderungen deployen …")) {
                openMain()
                store.pendingDeployAll = true
            }
            // Opens the window with the question; nothing starts from the key alone.
            .keyboardShortcut("d")
        }
        KeepAwakeMenu()
        Picker(L("Menu bar shows", "Menüleiste zeigt"), selection: $menuCounter) {
            ForEach(MenuBarSummary.Counter.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.menu)
        .onChange(of: menuCounter) { _, _ in Task { await ClaudeUsageWatch.shared.refresh() } }
        // Today's Claude Code tokens, while the menu bar is set to show them (lib/x-claude-usage.sh).
        if menuCounter == MenuBarSummary.Counter.claude.rawValue, let u = claudeUsage.today, u.total.tokens > 0 {
            Text(u.line)
        }
        Button(store.loading.isEmpty ? L("Reload", "Neu laden") : L("Loading …", "Lädt …")) { Task { await store.autoRefresh() } }
            .disabled(!store.loading.isEmpty)
            .keyboardShortcut("r")
        // Only the platforms in use: a switched-off one keeps its old list and must not age this line.
        if let at = connected.compactMap({ store.loadedAt[$0] }).min() {
            Text(L("As of ", "Stand ") + uiTime(at)
                 + (connected.contains(where: store.fromCache.contains) ? L(" (saved copy)", " (gespeicherte Kopie)") : ""))
        }
        if let n = store.saverNote { Text(n) }
        Button(L("Settings …", "Einstellungen …")) {
            // Menu bar only: without activating, the window opens behind the other apps.
            NSApp.activate(ignoringOtherApps: true); openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        // The app delegate asks while deploys run, as for ⌘Q and the Dock.
        Button(L("Quit", "Beenden")) { NSApp.terminate(nil) }
        .keyboardShortcut("q")
    }
}

/// Settings → Claude: the text of "Copy for Claude" (FEA-028). Empty = the built-in prompt.
struct PromptTemplateSettings: View {
    @AppStorage(LogTools.promptTemplateKey) private var template = ""

    var body: some View {
        Section(L("“Copy for Claude” prompt", "Prompt für „Für Claude kopieren“")) {
            TextEditor(text: $template).font(.callout.monospaced()).frame(minHeight: 80)
                .accessibilityLabel(L("Prompt template", "Prompt-Vorlage"))
            Text(L("Placeholders: {name} {repo} {ref} {sha} {status} {log} {files}. Empty = the built-in prompt. Secrets in the log stay masked.",
                   "Platzhalter: {name} {repo} {ref} {sha} {status} {log} {files}. Leer = der eingebaute Prompt. Geheimnisse im Log bleiben maskiert."))
                .font(.caption).foregroundStyle(.secondary)
            if !template.isEmpty, !template.contains("{log}") {
                Text(L("Without {log} the prompt has no build log.", "Ohne {log} hat der Prompt kein Build-Log."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
        }
    }
}

/// The details of one project, followed live from the store. Deploying a commit goes through the
/// same checks as in the sheet; observers only look.
struct ProjectWindow: View {
    @ObservedObject var store: Store
    let key: String

    var body: some View {
        if let i = store.item(key: key) {
            ProjectDetail(store: store, item: i, deployCommit: store.observer ? nil : { sha in store.deployOne(i, preview: false, sha: sha) },
                          previewCommit: store.observer ? nil : { sha in store.deployOne(i, preview: true, sha: sha) })
                .navigationTitle(Demo.mask(i.name))
        } else {
            Text(L("This project is not in the loaded lists (yet).", "Dieses Projekt ist (noch) nicht in den geladenen Listen."))
                .foregroundStyle(.secondary).padding(40)
        }
    }
}
