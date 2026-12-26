// Settings: keys, the Mac link, alerts and privacy. The sections are in SettingsKeys.swift and SettingsSections.swift,
// small helpers in SettingsSupport.swift, the logic in SettingsLogic.swift.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @ObservedObject var store: PhoneStore
    /// A section to open at, for hints elsewhere that lead here (IDEEN-74 ui 1211).
    var jump: SettingsSection? = nil
    init(store: PhoneStore, jump: SettingsSection? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.jump = jump
    }
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.isSceneCaptured) var captured
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    typealias Key = PhoneStore.TokenKey
    /// Set by "Show tips again": TipKit forgets what it showed at the next start, before it is configured.
    static let resetTipsKey = "resetTipsOnLaunch"
    @State var fields: [Key: String] = [:]
    @State var saved: [Key: String] = [:]
    @State var loaded = false
    @AppStorage("showHealthCard") var showHealthCard = true
    @AppStorage("notify") var notify = false
    @AppStorage("lockOnOpen") var lockOnOpen = false
    @AppStorage("maskNames") var maskNames = false
    @AppStorage(LockGrace.key) var lockGrace = 0
    @AppStorage(SessionGuard.idleKey) var idleLock = SessionGuard.idleStandard
    @AppStorage(UndoWindow.key) var undoSeconds = 0
    @AppStorage(Haptics.offKey) var hapticsOff = false
    @AppStorage("swipeOff") var swipeOff = false
    @AppStorage("biometricsOnly") var biometricsOnly = false
    @AppStorage("noSpotlight") var noSpotlight = false
    @AppStorage(LogMask.ipsKey) var maskIPs = false
    @AppStorage(Retention.historyDaysKey) var historyDays = 30
    @AppStorage(PhoneStore.wifiOnlyKey) var backgroundWifiOnly = false
    @AppStorage(PrivacyShield.key) var alwaysCover = false
    @AppStorage(DetailOpenSection.inAppKey) var linksInApp = false
    @AppStorage(PrivacyMode.hideAuthorsKey) var hideAuthors = false
    @AppStorage(HistoryCache.noTitlesKey) var noCommitCache = false
    @AppStorage(Keychain.strictKey) var strictKeys = false
    @AppStorage("typeToConfirm") var typeToConfirm = false
    @AppStorage("holdToConfirm") var holdToConfirm = false
    @AppStorage(Roles.localKey) var roleLocal = ""
    @AppStorage("showTips") var showTips = true
    @AppStorage("costLine") var costLine = false
    @AppStorage(QuietHours.onKey) var quietOn = false
    @AppStorage(QuietHours.fromKey) var quietFrom = QuietHours.defaultFrom
    @AppStorage(QuietHours.toKey) var quietTo = QuietHours.defaultTo
    @AppStorage(QuietHours.weekendKey) var quietWeekend = false
    @AppStorage(MorningSummary.onKey) var summaryOn = false
    @AppStorage(MorningSummary.timeKey) var summaryTime = MorningSummary.defaultTime
    @AppStorage(EveningSummary.onKey) var eveningOn = false
    @AppStorage(EveningSummary.timeKey) var eveningTime = EveningSummary.defaultTime
    @AppStorage(LiveDeploy.autoKey) var liveForForeign = false
    @State var activitiesOn = LiveDeploy.enabled
    @State var liveErrorDismissed = false
    @State var connect = false
    @State var notesDenied = false
    /// iOS holds notes back for its scheduled summary; what the last test note found.
    @State var notesSummarized = false
    @State var noteCheck: [String] = []
    @State var asking = false
    @AppStorage(NoteChoice.failuresOnlyKey) var failuresOnly = false
    @AppStorage("badgeFailed") var badgeFailed = false
    @AppStorage(SettingsLogic.badgeOffKey) var badgeOff = false
    @AppStorage(SettingsLogic.badgeApprovalsKey) var badgeApprovals = false
    @State var mutedUntil: Date? = nil
    @State var testResults: [KeyTestResult] = []
    @State var testRun = 0
    @State var testing = false
    @State var teamChoices: [(id: String, name: String)] = []
    @State var typedScopes: [String]? = nil
    @State var saveFailed = false
    /// The failed write was the switch's (rewriteKeys): "Try again" repeats that one.
    @State var rewriteFailed = false
    @State var badKeys: [(name: String, why: String)] = []
    @State var badFocus: Key? = nil
    @State var refused: [String] = []
    @State var confirmRemove = false
    @State var confirmDemo = false
    @State var confirmDiscard = false
    @State var githubScopes: [String]? = nil
    @State var unreadNotes: Int? = 0
    @State var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State var refreshOn = true
    @State var cacheBytes = 0
    @State var example: String? = nil
    @State var tipsReset = false
    @State var search = ""
    /// Whether this visit saved a key: closing then says so.
    @State var savedThisVisit = false
    @FocusState var focus: Key?
    @AccessibilityFocusState var resultFocus: Int?

    /// Typed but not saved: swiping the sheet away must not throw it away silently.
    var dirty: Bool { Key.allCases.contains { (fields[$0] ?? "") != (saved[$0] ?? "") } }
    /// Scopes that can change repos, of the saved token and, after a test, of the typed one (IDEEN-74 ui 1083, 1205).
    var writeScopes: [String] { KeyHealth.writeScopes(typedScopes ?? githubScopes ?? []) }
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func field(_ k: Key) -> Binding<String> { Binding(get: { fields[k] ?? "" }, set: { fields[k] = $0 }) }
    /// Minutes of the day as the time a DatePicker shows: on a fixed day in UTC, so a daylight saving change cannot
    /// make 02:30 jump (IDEEN-74 ui 1247). The pickers show UTC too (`clockPicker`).
    func clock(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { SettingsLogic.clockDate(minutes: minutes.wrappedValue) }, set: { minutes.wrappedValue = SettingsLogic.minutes(of: $0) })
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if !search.isEmpty { searchResults(proxy) }
                    problemSection
                    macSection
                    keysSection
                    protectionSection
                    demoSection
                    notificationsSection
                    if notify { quietSection }
                    Section { NavigationLink { InsightsView(store: store) } label: { Label(L("Insights", "Einblicke"), systemImage: "chart.bar") } }
                    liveSection
                    helpSection
                    languageSection
                    removeSection
                    aboutSection
                }
                .scrollDismissesKeyboard(.interactively)    // IDEEN-74 ui 1206
                // iPad: a sheet as wide as the screen makes long lines; a readable width instead (IDEEN-74 ui 1208).
                .frame(maxWidth: isPad ? 700 : CGFloat.infinity)
                .frame(maxWidth: .infinity)
                .background(Color(.systemGroupedBackground))
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L("Search settings", "Einstellungen durchsuchen"))
                .onAppear {
                    // Also deploycenter://settings/keys and …/notifications, the welcome page and the note "key refused" (IDEEN-74 ui 1531, 1648).
                    let to = jump ?? store.settingsSection.flatMap { SettingsSection(rawValue: $0) }
                    store.settingsSection = nil
                    if let to {
                        Task {
                            try? await Task.sleep(for: .milliseconds(350)); withAnimation { proxy.scrollTo(to, anchor: .top) }
                            if to == .keys && store.ownToken(.vercel) == nil && store.ownToken(.render) == nil { focus = .vercel }
                        }
                    }
                }
            }
            .navigationTitle(L("Settings", "Einstellungen"))
            // At the largest text sizes the large title leaves no room for "Done" and "Cancel" (IDEEN-74 ui 1250).
            .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
            .toolbar { toolbar }
            // Swiping the sheet down would drop typed keys without a word: it asks instead (IDEEN-74 ui 1192).
            .interactiveDismissDisabled(dirty)
            .background(DismissAttempt { if dirty { confirmDiscard = true } })
            .alert(SettingsLogic.problemTitle(badKeys.map(\.name)), isPresented: Binding(get: { !badKeys.isEmpty }, set: { if !$0 { badKeys = [] } })) {
                Button("OK", role: .cancel) { focus = badFocus }    // straight into the field to fix (IDEEN-74 ui 1195)
            } message: { Text(SettingsLogic.problemMessage(badKeys)) }
            .modifier(RefusedKeysAlert(refused: $refused))
            .alert(L("Could not save every key", "Konnte nicht jeden Schlüssel sichern"), isPresented: $saveFailed) {
                // Nothing is typed after a failed rewrite, so save() would only close the page and leave the old protection.
                // In a Task: the alert is gone first, so a second failure can show it again.
                Button(L("Try again", "Erneut versuchen")) { if rewriteFailed { Task { rewriteKeys() } } else if save() { dismiss() } }    // IDEEN-74 ui 1201
                Button("OK", role: .cancel) {}
            } message: {
                Text([Keychain.lastFailure.map(Keychain.reason), L("The device's keychain refused it. The keys that were there before are kept.",
                       "Der Schlüsselbund des Geräts hat abgelehnt. Die vorherigen Schlüssel bleiben erhalten.")].compactMap { $0 }.joined(separator: " "))
            }
            .confirmationDialog(L("Discard the changed keys?", "Geänderte Schlüssel verwerfen?"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(L("Save", "Sichern")) { if save() { finish() } }
                Button(L("Discard", "Verwerfen"), role: .destructive) { cancel() }
                Button(L("Keep editing", "Weiter bearbeiten"), role: .cancel) {}
            }
            // Only the first time: coming back from a page below must not overwrite typed keys (IDEEN-74 ui 1203).
            .onAppear {
                if !loaded { loaded = true; loadFields() }
                readState()
                // From the list's empty state: straight to the Vercel team ID (IDEEN-74 ui 159).
                if SettingsJump.vercelTeam {
                    SettingsJump.vercelTeam = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focus = .vercelTeam }
                }
            }
            // Back from the history after "Mark all as read", or a new note: the number is right at once.
            .onReceive(NotificationCenter.default.publisher(for: .noteInboxChanged)) { _ in unreadNotes = NoteInbox.unreadIfReadable() }
            .task { await checkNotes() }
            // Back from the iOS Settings: everything that can change there (IDEEN-74 ui 1141).
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                readState(); Task { await checkNotes() }
            }
            // Low Power Mode is switched in Control Center while this page is open (IDEEN-74 ui 1145).
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .task(id: store.token(.github)) { githubScopes = await GitHub(token: store.token(.github)).scopes() }
            // Bound to the page: closing it ends the test, no request runs on after (IDEEN-74 ui 1218, 1219).
            .task(id: testRun) { if testRun > 0 { await test() } }
            // A QR code scanned from here writes the keychain: read again what it changed, keep what was typed (IDEEN-74 ui 1204).
            .sheet(isPresented: $connect, onDismiss: reloadChangedFields) {
                ConnectMacView(store: store).presentationSizing(.form)    // IDEEN-74 ui 1251
            }
            .confirmationDialog(L("Switch to demo data?", "Zu Demodaten wechseln?"), isPresented: $confirmDemo, titleVisibility: .visible) {
                Button(L("Show demo projects", "Demo-Projekte zeigen")) { store.demo = true }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(L("The list shows made-up projects until you switch it off. Your keys stay. Nothing real is deployed in the demo.",
                       "Die Liste zeigt erfundene Projekte, bis du es ausschaltest. Deine Schlüssel bleiben. In der Demo wird nichts Echtes deployt."))
            }
            .confirmationDialog(L("Remove all keys from this device?", "Alle Schlüssel von diesem Gerät entfernen?"),
                                isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(L("Remove", "Entfernen"), role: .destructive) { removeAll() }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { Text(removeScope) }    // IDEEN-74 ui 1180
            .alert(L("Example", "Beispiel"), isPresented: Binding(get: { example != nil }, set: { if !$0 { example = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(example ?? "") }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button(dirty ? L("Save", "Sichern") : L("Done", "Fertig")) { if save() { finish() } }
                .keyboardShortcut("s", modifiers: .command)
        }
        if dirty {
            ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { cancel() }.keyboardShortcut(.cancelAction) }
        }
        // Next and Done above the on-screen keyboard: on a small iPhone the next field is often under it (IDEEN-74 ui 1207).
        ToolbarItemGroup(placement: .keyboard) {
            if let f = focus, f != .github { Button(L("Next", "Weiter")) { next(after: f) } }
            Spacer()
            Button(L("Done", "Fertig")) { focus = nil }
        }
    }

    /// Closing after a save: said and felt when keys changed (IDEEN-74 ui 1217).
    func finish() {
        if savedThisVisit {
            Haptics.success()
            AccessibilityNotification.Announcement(L("Keys saved, loading the list", "Schlüssel gesichert, Liste wird geladen")).post()
        }
        dismiss()
    }

    /// Cancel with typed keys: a key pasted into a field must not wait on the clipboard either (IDEEN-74 ui 1193).
    func cancel() {
        clearPastedKey(Key.allCases.filter { fields[$0] != saved[$0] })
        dismiss()
    }

    /// The clipboard is emptied when it holds what one of these fields holds, also with the spaces or newline it was
    /// copied with (the field has them trimmed).
    func clearPastedKey(_ keys: [Key]) {
        guard let c = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty,
              keys.contains(where: { fields[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) == c }) else { return }
        UIPasteboard.general.items = []
    }

    /// A switch that protects: turning it ON is free, turning it OFF asks for Face ID, Touch ID or the code first.
    func guarded(_ b: Binding<Bool>, _ reason: String) -> Binding<Bool> {
        Binding(get: { b.wrappedValue }, set: { on in
            if on { b.wrappedValue = true; return }
            Task {
                if await store.authenticate(reason) { b.wrappedValue = false }
                // Cancelled: the switch jumps back, so say why. A lockout has said it already.
                else if store.lockout.remaining() == nil { store.say(L("Still on: it was not confirmed.", "Bleibt an: Es wurde nicht bestätigt.")) }
            }
        })
    }

    /// The protection of a key is set when it is written: write each one again.
    func rewriteKeys() {
        Keychain.lastFailure = nil
        let ok = Key.allCases.compactMap { k in store.ownToken(k).map { store.setOwnToken(k, $0) } }.allSatisfy { $0 }
        rewriteFailed = !ok
        if !ok { saveFailed = true; return }
        AuditTrail.record(.init(at: Date(), event: .keysRewritten, platform: "iPhone", name: "", detail: "strict key protection switched"))
    }

    func loadFields() {
        var f: [Key: String] = [:]
        for k in Key.allCases { f[k] = store.ownToken(k) ?? "" }
        fields = f; saved = f
    }
    /// After the Mac connection: only the keys whose keychain value changed are read again; typed ones stay.
    func reloadChangedFields() {
        for k in Key.allCases {
            let now = store.ownToken(k) ?? ""
            if now != (saved[k] ?? "") { fields[k] = now; saved[k] = now }
        }
    }

    /// What the page shows from outside: read on opening and on every return to the app.
    func readState() {
        activitiesOn = LiveDeploy.enabled
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        refreshOn = UIApplication.shared.backgroundRefreshStatus == .available
        mutedUntil = Notes.muted ? UserDefaults.standard.object(forKey: Notes.mutedKey) as? Date : nil
        unreadNotes = NoteInbox.unreadIfReadable()
        cacheBytes = Diagnostics.bytes(of: [Background.lastURL, LogCache.url]) + HistoryCache.bytes
    }

    func checkNotes() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        notesDenied = s.authorizationStatus == .denied
        notesSummarized = s.scheduledDeliverySetting == .enabled
    }

    func testNote() async {
        await Notes.askOnce()
        let words = L("Test notification from Deploy Center.", "Test-Mitteilung von Deploy Center.")
        await Notes.post(words, project: nil, id: "test", inbox: false, hiddenBody: words)
        let s = await UNUserNotificationCenter.current().notificationSettings()
        noteCheck = NoteDiagnosis.lines(allowed: s.authorizationStatus == .authorized || s.authorizationStatus == .provisional,
                                        banners: s.alertSetting == .enabled, sound: s.soundSetting == .enabled, lockScreen: s.lockScreenSetting == .enabled,
                                        summarized: s.scheduledDeliverySetting == .enabled, timeSensitive: s.timeSensitiveSetting == .enabled)
    }

    func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
    }

    func save() -> Bool {
        guard dirty else { return true }
        let changed = Key.allCases.filter { (fields[$0] ?? "") != (saved[$0] ?? "") }
        // Every problem at once, not one alert per field (IDEEN-74 ui 1196).
        let problems = SettingsLogic.problems(changed.map { SettingsLogic.Field(name: name($0), value: fields[$0] ?? "", kind: kind($0)) })
        if !problems.isEmpty {
            badFocus = changed.first { k in problems.contains { $0.name == name(k) } }
            badKeys = problems
            return false
        }
        // The MDM's hosts and teams, before anything is written.
        refused = SetupPolicy.refusals(saving: changed.map { k -> (provider: String, value: String) in
            let provider = switch k { case .vercel, .vercelTeam: "vercel"; case .render: "render"; case .github: "github" }
            return (provider, fields[k] ?? "")
        }, vercelTeam: fields[.vercelTeam] ?? "", managed: ManagedConfig.current)
        if let why = ManagedConfig.current.keyEditRefusal(changed.map { (store.ownToken($0), fields[$0] ?? "") }) { refused.append(why) }
        if !refused.isEmpty { return false }
        // Only what was changed: a key that could not be read (locked keychain) shows as an empty field,
        // and writing that field back would delete it.
        Keychain.lastFailure = nil
        // Keys that replace one: asked at their host after the save, the old one comes back when the new one is refused.
        let replaced: [(key: Key, old: String, new: String)] = changed.compactMap { k in
            guard let old = saved[k], !old.isEmpty, let new = fields[k], !new.isEmpty else { return nil }
            return (key: k, old: old, new: new)
        }
        let ok = changed.map { store.setOwnToken($0, fields[$0] ?? "") }.allSatisfy { $0 }
        Background.schedule()
        Task { await store.reload(); await store.keepOldIfRefused(replaced) }
        if !ok { rewriteFailed = false; saveFailed = true; return false }
        // A token pasted into a field must not wait on the clipboard (Universal Clipboard, clipboard managers) (IDEEN-12 C39).
        clearPastedKey(Key.allCases)
        saved = fields
        savedThisVisit = true
        store.message = nil    // an old error must not stay at the top (IDEEN-74 ui 1053)
        return true
    }

    /// The name of a field, as the alerts and labels say it.
    /// The shape a field expects.
    func kind(_ k: Key) -> TokenShape.Kind {
        switch k {
        case .vercel: .vercel
        case .vercelTeam: .team
        case .render: .render
        case .github: .github
        }
    }
    func name(_ k: Key) -> String {
        switch k {
        case .vercel: L("Vercel token", "Vercel-Token")
        case .vercelTeam: L("Vercel team id", "Vercel-Team-ID")
        case .render: L("Render API key", "Render-API-Schlüssel")
        case .github: L("GitHub token", "GitHub-Token")
        }
    }
}

/// Why the MDM did not let the typed keys be saved. A modifier of its own: the page's chain is long already.
private struct RefusedKeysAlert: ViewModifier {
    @Binding var refused: [String]

    func body(content: Content) -> some View {
        content.alert(L("Not allowed by your company", "Von deiner Firma nicht erlaubt"),
                      isPresented: Binding(get: { !refused.isEmpty }, set: { if !$0 { refused = [] } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(refused.joined(separator: "\n")) }
    }
}
