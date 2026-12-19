// Settings: keys, the Mac link, alerts and privacy.

import CoreSpotlight
import GameController
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    typealias Key = PhoneStore.TokenKey
    @State private var fields: [Key: String] = [:]
    @State private var saved: [Key: String] = [:]
    @AppStorage("showHealthCard") private var showHealthCard = true
    @AppStorage("notify") private var notify = false
    @AppStorage("lockOnOpen") private var lockOnOpen = false
    @AppStorage("maskNames") private var maskNames = false
    @AppStorage(LockGrace.key) private var lockGrace = 0
    @AppStorage(UndoWindow.key) private var undoSeconds = 0
    @AppStorage(Haptics.offKey) private var hapticsOff = false
    @AppStorage("biometricsOnly") private var biometricsOnly = false
    @AppStorage("noSpotlight") private var noSpotlight = false
    @AppStorage(Keychain.strictKey) private var strictKeys = false
    @AppStorage("showTips") private var showTips = true
    @State private var guide = false
    @AppStorage(QuietHours.onKey) private var quietOn = false
    @AppStorage(QuietHours.fromKey) private var quietFrom = QuietHours.defaultFrom
    @AppStorage(QuietHours.toKey) private var quietTo = QuietHours.defaultTo
    @AppStorage(MorningSummary.onKey) private var summaryOn = false
    @AppStorage(MorningSummary.timeKey) private var summaryTime = MorningSummary.defaultTime
    @AppStorage(EveningSummary.onKey) private var eveningOn = false
    @AppStorage(EveningSummary.timeKey) private var eveningTime = EveningSummary.defaultTime
    @AppStorage(LiveDeploy.autoKey) private var liveForForeign = false
    @State private var activitiesOn = LiveDeploy.enabled
    @State private var connect = false
    @State private var notesDenied = false
    @AppStorage(NoteChoice.failuresOnlyKey) private var failuresOnly = false
    @AppStorage("badgeFailed") private var badgeFailed = false
    @State private var mutedUntil = Notes.muted ? UserDefaults.standard.object(forKey: Notes.mutedKey) as? Date : nil
    @State private var testResults: [String] = []
    @State private var saveFailed = false
    @State private var badKey: String?
    @State private var confirmRemove = false
    @State private var confirmDemo = false
    @State private var githubScopes: [String]?
    @State private var testing = false
    @State private var unreadNotes = NoteInbox.load().unread
    @FocusState private var focus: Key?

    /// Typed but not saved: swiping the sheet away must not throw it away silently.
    private var dirty: Bool { Key.allCases.contains { (fields[$0] ?? "") != (saved[$0] ?? "") } }
    /// Scopes that can change repos: more than the phone needs (it only reads GitHub).
    private var writeScopes: [String] { (githubScopes ?? []).filter { ["repo", "public_repo", "workflow", "write:packages", "delete_repo", "admin:org"].contains($0) } }

    private func field(_ k: Key) -> Binding<String> { Binding(get: { fields[k] ?? "" }, set: { fields[k] = $0 }) }
    /// Minutes of the day as the time a DatePicker shows.
    private func clock(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
    /// The placeholder says when the Mac's key is in use for an empty field.
    private func prompt(_ k: Key, _ en: String, _ de: String) -> String {
        store.linkedToken(k) != nil && (fields[k] ?? "").isEmpty ? L(en + " (from the Mac)", de + " (vom Mac)") : L(en, de)
    }

    /// The shape problem of a typed field, shown under it as soon as the field is left (IDEEN-74 ui 1069, 1070).
    private func shapeProblem(_ k: Key) -> String? {
        guard focus != k else { return nil }
        let v = fields[k] ?? ""
        return k == .vercelTeam ? TokenShape.teamProblem(v) : TokenShape.problem(v, render: k == .render)
    }
    private func hint(_ k: Key) -> some View {
        Group {
            if focus != k, let why = shapeProblem(k), !(fields[k] ?? "").isEmpty {
                Text(why).font(.footnote).foregroundStyle(Color.errorText)
            }
        }
    }
    /// Return moves on to the next field; in the last one it saves (IDEEN-74 ui 1064).
    private func next(after k: Key) {
        switch k {
        case .vercel: focus = .vercelTeam
        case .vercelTeam: focus = .render
        case .render: focus = .github
        default: focus = nil
        }
    }
    /// A small clear button, shown only when the field has text (IDEEN-74 ui 1066).
    private func clearButton(_ k: Key) -> some View {
        Group {
            if !(fields[k] ?? "").isEmpty {
                Button { fields[k] = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Clear the field", "Feld leeren"))
            }
        }
    }

    /// One line: where each key comes from right now ("Vercel: from the Mac · Render: typed · GitHub: none").
    private var activeKeys: String {
        func src(_ k: Key) -> String {
            if let own = store.ownToken(k), !own.isEmpty { return L("on this iPhone", "auf diesem iPhone") }
            if store.linkedToken(k) != nil { return L("from the Mac", "vom Mac") }
            return k == .github ? L("none (optional)", "keiner (optional)") : L("none", "keiner")
        }
        return "Vercel: \(src(.vercel)) · Render: \(src(.render)) · GitHub: \(src(.github))"
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { jumpTo in
            Form {
                // The toast lies under this sheet: an error is shown here as text, not only said to VoiceOver (IDEEN-12 C11).
                if let m = store.message, store.messageIsError {
                    Section {
                        Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                            .textSelection(.enabled)
                            .contextMenu { Button(L("Copy", "Kopieren")) { UIPasteboard.general.string = m } }
                        Button(L("Dismiss the message", "Hinweis ausblenden")) { store.message = nil }
                    } header: { Text(L("Problem", "Problem")).accessibilityAddTraits(.isHeader) }
                }
                Section {
                    if store.linked != nil && !store.ignoreLink {
                        Label(L("Connected to the Mac (iCloud Keychain)", "Mit dem Mac verbunden (iCloud-Schlüsselbund)"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Color.successText)
                        if let at = store.linked?.updated {
                            Text(L("Keys synced ", "Schlüssel abgeglichen ") + at.formatted(.relative(presentation: .named).locale(appLocale))).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if store.linked != nil {
                        Label(L("Mac keys paused on this iPhone", "Mac-Schlüssel auf diesem iPhone pausiert"), systemImage: "pause.circle").foregroundStyle(.secondary)
                    }
                    Button {
                        connect = true
                    } label: {
                        Label(store.linked == nil ? L("Connect to the Mac …", "Mit dem Mac verbinden …")
                              : store.ignoreLink ? L("Use the Mac's keys again …", "Mac-Schlüssel wieder nutzen …")
                              : L("Mac connection …", "Verbindung zum Mac …"), systemImage: "laptopcomputer.and.iphone")
                    }
                } header: { Text("Mac") } footer: {
                    Text(L("Keys from the Mac are used when a field below is empty. A key typed here wins. Clear a field to use the Mac's key again.",
                           "Schlüssel vom Mac gelten, wenn ein Feld unten leer ist. Ein hier eingetragener Schlüssel hat Vorrang. Leere ein Feld, um wieder den Schlüssel vom Mac zu nutzen."))
                }
                Section {
                    // No password content type: iOS would offer to save the tokens in iCloud Passwords, against "never synced".
                    HStack {
                        SecureField(prompt(.vercel, "Vercel token", "Vercel-Token"), text: field(.vercel)).textContentType(nil).privacySensitive()
                            .keyboardType(.asciiCapable).focused($focus, equals: .vercel).submitLabel(.next).onSubmit { next(after: .vercel) }
                            .accessibilityLabel(L("Vercel token", "Vercel-Token"))
                        clearButton(.vercel)
                    }
                    .id(SettingsPart.keys)
                    hint(.vercel)
                    HStack {
                        TextField(prompt(.vercelTeam, "Vercel team id (optional)", "Vercel-Team-ID (optional)"), text: field(.vercelTeam))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.asciiCapable).focused($focus, equals: .vercelTeam).submitLabel(.next).onSubmit { next(after: .vercelTeam) }
                            .accessibilityLabel(L("Vercel team id", "Vercel-Team-ID"))
                        clearButton(.vercelTeam)
                    }
                    hint(.vercelTeam)
                    HStack {
                        SecureField(prompt(.render, "Render API key", "Render-API-Schlüssel"), text: field(.render)).textContentType(nil).privacySensitive()
                            .keyboardType(.asciiCapable).focused($focus, equals: .render).submitLabel(.next).onSubmit { next(after: .render) }
                            .accessibilityLabel(L("Render API key", "Render-API-Schlüssel"))
                        clearButton(.render)
                    }
                    hint(.render)
                    HStack {
                        SecureField(prompt(.github, "GitHub token (optional)", "GitHub-Token (optional)"), text: field(.github))
                            .textContentType(nil).privacySensitive()
                            .keyboardType(.asciiCapable).focused($focus, equals: .github).submitLabel(.done).onSubmit { if save() { dismiss() } }
                            .accessibilityLabel(L("GitHub token", "GitHub-Token"))
                        clearButton(.github)
                    }
                    hint(.github)
                    if !writeScopes.isEmpty {
                        Label(L("This GitHub token can also write (\(writeScopes.joined(separator: ", "))). The app only reads: a fine-grained, read-only token for contents and pull requests is enough.",
                                "Dieses GitHub-Token darf auch schreiben (\(writeScopes.joined(separator: ", "))). Die App liest nur: Ein fein granulares Nur-Lese-Token für Inhalte und Pull Requests genügt."),
                              systemImage: "exclamationmark.shield").font(.footnote).foregroundStyle(Color.warningText)
                            .accessibilityLabel(L("Warning: ", "Warnung: ") + L("This GitHub token can also write. A read-only token is enough.", "Dieses GitHub-Token darf auch schreiben. Ein Nur-Lese-Token genügt."))
                    }
                    Button { Task { await test() } } label: {
                        HStack { Text(dirty ? L("Test what you typed", "Eingaben testen") : L("Test the keys", "Schlüssel testen")); if testing { Spacer(); ProgressView().accessibilityLabel(L("Testing", "Wird getestet")) } }
                    }
                    .disabled(testing)
                    .onChange(of: fields) { _, _ in testResults = [] }    // a result must not stand next to a changed key
                    ForEach(testResults, id: \.self) { Text($0).font(.footnote) }
                } header: { Text(L("Keys", "Schlüssel")) } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                    Text(activeKeys).accessibilityIdentifier("activeKeys")
                        .accessibilityLabel(activeKeys.replacingOccurrences(of: " · ", with: ", "))
                    Text(L("Keys typed here stay on this device, never synced. Sent only to api.vercel.com, api.render.com and api.github.com. The GitHub token is needed only for private repos. Team id: Vercel → Team Settings → General, starts with team_.",
                           "Hier eingetragene Schlüssel bleiben auf diesem Gerät, nie synchronisiert. Gesendet nur an api.vercel.com, api.render.com und api.github.com. Das GitHub-Token brauchst du nur für private Repos. Team-ID: bei Vercel unter Team-Einstellungen → Allgemein, beginnt mit team_."))
                    }
                }
                Section {
                    // For showing the phone to others: stand-ins everywhere. Showing the names again asks first.
                    Toggle(L("Hide project names", "Projektnamen verbergen"), isOn: guarded($maskNames, L("Show the project names", "Projektnamen zeigen")))
                        .onChange(of: maskNames) { _, on in
                            store.projects = store.projects    // every row and title reads the name again
                            store.writeSnapshot()               // widgets, quick actions, Spotlight
                            AccessibilityNotification.Announcement(on ? L("Names hidden in the list, widgets and Spotlight", "Namen in Liste, Widgets und Spotlight verborgen")
                                                                      : L("Names shown again", "Namen wieder sichtbar")).post()
                        }
                    Toggle(L("Lock the app", "App sperren"), isOn: guarded($lockOnOpen, L("Turn off the lock", "Sperre ausschalten")))
                        .onChange(of: lockOnOpen) { _, _ in
                            Spotlight.index(store.projects, demo: store.demo); QuickActions.update(store.projects)
                            store.writeSnapshot()               // the widget catalog drops the names at once
                        }
                    if lockOnOpen {
                        // A longer wait protects less: it asks first, like switching the lock off.
                        Picker(L("Lock after", "Sperren nach"), selection: Binding(get: { lockGrace }, set: { new in
                            if new <= lockGrace { lockGrace = new; return }
                            Task {
                                if await store.authenticate(L("Wait longer before the app locks", "Länger warten, bevor die App sperrt")) { lockGrace = new }
                                else { AccessibilityNotification.Announcement(L("Not changed", "Nicht geändert")).post() }
                            }
                        })) {
                            ForEach(LockGrace.choices, id: \.self) { m in
                                Text(m == 0 ? L("Immediately", "Sofort") : L("\(m) min", "\(m) Min."))
                                    .accessibilityLabel(m == 0 ? L("Immediately", "Sofort") : m == 1 ? L("1 minute", "1 Minute") : L("\(m) minutes", "\(m) Minuten")).tag(m)
                            }
                        }
                    }
                    Toggle(L("Face ID or Touch ID only (no passcode) to deploy and unlock", "Zum Deployen und Entsperren nur Face ID oder Touch ID (kein Code)"), isOn: guarded($biometricsOnly, L("Allow the passcode to deploy", "Code zum Deployen erlauben")))
                    Toggle(L("Strict protection of the keys", "Strenger Schutz der Schlüssel"), isOn: guarded($strictKeys, L("Turn off strict protection", "Strengen Schutz ausschalten")))
                        .onChange(of: strictKeys) { _, _ in
                            rewriteKeys()
                            if !saveFailed { AccessibilityNotification.Announcement(L("Keys protected again", "Schlüssel neu geschützt")).post() }
                        }
                    Picker(L("Undo window before a deploy", "Bedenkzeit vor dem Deploy"), selection: $undoSeconds) {
                        ForEach(UndoWindow.choices, id: \.self) { Text($0 == 0 ? L("Off", "Aus") : L("\($0) s", "\($0) Sek."))
                            .accessibilityLabel($0 == 0 ? L("Off", "Aus") : $0 == 1 ? L("1 second", "1 Sekunde") : L("\($0) seconds", "\($0) Sekunden")).tag($0) }
                    }
                    Toggle(L("Vibrate on deploy and rollback", "Vibrieren beim Deployen und Zurückrollen"), isOn: Binding(get: { !hapticsOff }, set: { hapticsOff = !$0 }))
                    Toggle(L("Keep projects out of Spotlight", "Projekte nicht in Spotlight zeigen"), isOn: $noSpotlight)
                        .onChange(of: noSpotlight) { _, off in
                            Spotlight.index(store.projects, demo: store.demo)
                            AccessibilityNotification.Announcement(off ? L("Spotlight entries removed", "Spotlight-Einträge entfernt") : L("Spotlight entries created again", "Spotlight-Einträge wieder angelegt")).post()
                        }
                } header: { Text(L("Protection", "Schutz")) } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Lock the app: asks for \(store.unlockName) when Deploy Center opens or comes back after the time under “Lock after”, and hides the list in the app switcher. The demo does not lock.",
                               "App sperren: fragt nach \(store.unlockName), wenn Deploy Center öffnet oder nach der unter „Sperren nach“ gewählten Zeit zurückkommt, und verdeckt die Liste im App-Umschalter. Die Demo sperrt nicht."))
                        Text(L("Hide project names: stand-ins everywhere, for screenshots and screen sharing.",
                               "Projektnamen verbergen: Platzhalter überall, für Bildschirmfotos und geteilte Bildschirme."))
                        Text(L("With an undo time a deploy waits after Face ID and can be undone.",
                               "Mit Bedenkzeit wartet ein Deploy nach Face ID und lässt sich zurücknehmen."))
                        Text(L("Strict protection: keys typed or scanned here can be read only while the iPhone is unlocked, and nothing is checked in the background (no notifications). It does not cover keys that come from the Mac.",
                               "Strenger Schutz: Hier eingetragene oder gescannte Schlüssel sind nur bei entsperrtem iPhone lesbar, und im Hintergrund wird nichts geprüft (keine Mitteilungen). Für Schlüssel vom Mac gilt er nicht."))
                    }
                }
                Section {
                    // Turning it on replaces the real list with made-up projects: with keys in place, ask first.
                    Toggle(L("Demo mode (made-up projects)", "Demo-Modus (erfundene Projekte)"),
                           isOn: Binding(get: { store.demo }, set: { on in
                               if on && store.hasAccount { confirmDemo = true } else { store.demo = on }
                           }))
                    Toggle(L("Notify when something waits or fails", "Melden, wenn etwas wartet oder fehlschlägt"), isOn: $notify)
                        .id(SettingsPart.notifications)
                        .onChange(of: notify) { _, on in
                            // Switched back off when iOS says no; the system settings can change that later.
                            Task {
                                if on, !(await Background.requestPermission()) {
                                    notify = false
                                    store.fail(L("Notifications are off for Deploy Center in the iOS Settings.",
                                                 "Mitteilungen sind für Deploy Center in den iOS-Einstellungen aus."))
                                }
                                await checkNotes(); await store.updateBadge(); Background.schedule()
                                await MorningSummaryNote.schedule(store.projects, demo: store.demo)
                                await EveningSummaryNote.schedule(store.projects, demo: store.demo)
                            }
                        }
                    if notify {
                        Picker(L("Notify about", "Mitteilen bei"), selection: $failuresOnly) {
                            Text(L("Waiting and failures", "Wartendem und Fehlern")).tag(false)
                            Text(L("Failures only", "Nur Fehler")).tag(true)
                        }
                        Picker(L("App icon badge", "Kennzeichen am App-Symbol"), selection: $badgeFailed) {
                            Text(L("Waiting PRs", "Wartende PRs")).tag(false)
                            Text(L("Failed projects", "Fehlgeschlagene Projekte")).tag(true)
                        }
                        .onChange(of: badgeFailed) { _, _ in Task { await store.updateBadge() } }
                    }
                    // "Mute for today" from a note: visible here, and undone here.
                    if let until = mutedUntil, until > Date() {
                        LabeledContent(L("Muted until", "Stumm bis"), value: until.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                        Button(L("Unmute now", "Stummschaltung aufheben")) {
                            UserDefaults.standard.removeObject(forKey: Notes.mutedKey); mutedUntil = nil
                            Haptics.success()
                            AccessibilityNotification.Announcement(L("Notifications on again", "Mitteilungen wieder an")).post()
                        }
                    }
                    if notesDenied {
                        Label(L("Notifications are off for Deploy Center.", "Mitteilungen sind für Deploy Center aus."), systemImage: "bell.slash").foregroundStyle(Color.warningText)
                        Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { openSettings() }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Checks run in the background only when iOS allows it, which can be rarely or, in Low Power Mode, not at all. Deploy Center has no server of its own, so a note can come late or not at all.",
                               "Geprüft wird im Hintergrund nur, wenn iOS es erlaubt: manchmal selten, im Stromsparmodus gar nicht. Deploy Center hat keinen eigenen Server, ein Hinweis kann also spät oder gar nicht kommen."))
                        if notify, let e = backgroundProblem { Text(e).foregroundStyle(Color.warningText) }
                        if notify {
                            // The last time iOS let the background check run (IDEEN-12 C19).
                            if let at = Background.lastRun {
                                Text(L("Last background check: ", "Letzte Prüfung im Hintergrund: ") + relative(at))
                            } else {
                                Text(L("No background check has run yet. iOS starts one after a while, more often when you open the app daily.", "Im Hintergrund wurde noch nichts geprüft. iOS startet die Prüfung nach einer Weile, öfter, wenn du die App täglich öffnest."))
                            }
                        }
                    }
                }
                if notify {
                    Section {
                        Toggle(L("Quiet hours", "Ruhezeiten"), isOn: $quietOn)
                        if quietOn {
                            DatePicker(L("Quiet from", "Ruhe ab"), selection: clock($quietFrom), displayedComponents: .hourAndMinute)
                            DatePicker(L("Quiet until", "Ruhe bis"), selection: clock($quietTo), displayedComponents: .hourAndMinute)
                        }
                        Toggle(L("Morning summary", "Morgenbericht"), isOn: $summaryOn)
                            .onChange(of: summaryOn) { _, _ in Task { await MorningSummaryNote.schedule(store.projects, demo: store.demo) } }
                        if summaryOn {
                            DatePicker(L("Morning summary at", "Morgenbericht um"), selection: clock($summaryTime), displayedComponents: .hourAndMinute)
                                .onChange(of: summaryTime) { _, _ in Task { await MorningSummaryNote.schedule(store.projects, demo: store.demo) } }
                        }
                        Toggle(L("Evening summary", "Abendbericht"), isOn: $eveningOn)
                            .onChange(of: eveningOn) { _, _ in Task { await EveningSummaryNote.schedule(store.projects, demo: store.demo) } }
                        if eveningOn {
                            DatePicker(L("Evening summary at", "Abendbericht um"), selection: clock($eveningTime), displayedComponents: .hourAndMinute)
                                .onChange(of: eveningTime) { _, _ in Task { await EveningSummaryNote.schedule(store.projects, demo: store.demo) } }
                        }
                        NavigationLink { NoteInboxView(store: store) } label: {
                            Text(L("Notification history", "Mitteilungsverlauf"))
                        }
                        .badge(unreadNotes)
                        if FocusNotes.failuresOnly() {
                            Text(L("A Focus is on that reports failures only (set in iOS Focus settings).", "Ein Fokus ist an, der nur Fehler meldet (in den iOS-Fokus-Einstellungen)."))
                        }
                    } header: { Text(L("Quiet hours and summaries", "Ruhezeiten und Berichte")) } footer: {
                        Text(L("In quiet hours the background check reports only failed builds. Both summaries count what waited and failed at the last check.",
                               "In den Ruhezeiten meldet die Prüfung im Hintergrund nur fehlgeschlagene Builds. Morgen- und Abendbericht zählen, was bei der letzten Prüfung wartete und fehlschlug."))
                    }
                }
                Section { NavigationLink { InsightsView(store: store) } label: { Label(L("Insights", "Einblicke"), systemImage: "chart.bar") } }
                Section {
                    if activitiesOn {
                        Toggle(L("Also show builds started by a push", "Auch Builds zeigen, die ein Push gestartet hat"), isOn: $liveForForeign)
                            .onChange(of: liveForForeign) { _, on in if on { store.followForeignBuilds() } }
                        if let e = LiveDeploy.lastError {
                            Text(L("The last Live Activity could not start: ", "Die letzte Live-Aktivität ließ sich nicht starten: ") + e)
                                .font(.footnote).foregroundStyle(Color.warningText)
                        }
                    } else {
                        Text(L("Live Activities are off for Deploy Center in iOS.", "Live-Aktivitäten sind in iOS für Deploy Center ausgeschaltet."))
                        Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { openSettings() }
                    }
                } header: { Text(L("Live Activities", "Live-Aktivitäten")) } footer: {
                    Text(L("When on: a running build that a push started gets a Live Activity when you open the app. Starts no build.",
                           "Wenn an: Ein laufender Build, den ein Push gestartet hat, bekommt beim Öffnen der App eine Live-Aktivität. Startet keinen Build."))
                }
                Section {
                    Toggle(L("Tips in the list", "Tipps in der Liste"), isOn: $showTips)
                        // On again: the demo tour starts over too (GuideCards).
                        .onChange(of: showTips) { _, on in if on { DemoTour.reset() } }
                    Toggle(L("Show health card", "Zustandskarte zeigen"), isOn: $showHealthCard)
                    Button(L("Setup guide …", "Einrichtungshilfe …")) { guide = true }.disabled(store.demo || !store.hasAccount)
                    // Also on an iPhone with a hardware keyboard: the shortcuts work there too.
                    if UIDevice.current.userInterfaceIdiom == .pad || GCKeyboard.coalesced != nil {
                        NavigationLink { ShortcutsView() } label: { Label(L("Keyboard shortcuts", "Tastaturkürzel"), systemImage: "keyboard") }
                    }
                    NavigationLink(L("Limits and keys", "Limits und Schlüssel")) { KeyHealthView(store: store) }
                    NavigationLink(L("Mac remote", "Mac fernsteuern")) { RemoteView() }
                    NavigationLink(L("Data of this app", "Daten dieser App")) { AppDataView() }
                }
                Section {
                    Button { openSettings() } label: {
                        LabeledContent(L("Language …", "Sprache …"), value: appIsGerman ? "Deutsch" : "English")
                    }.foregroundStyle(.primary)
                } footer: {
                    Text(L("The app follows your device's language. To pick another one for this app only: Settings → Deploy Center → Language.",
                           "Die App folgt der Sprache deines Geräts. Eine andere nur für diese App: Einstellungen → Deploy Center → Sprache."))
                }
                Section {
                    Button(L("Remove all keys from this device …", "Alle Schlüssel von diesem Gerät entfernen …"), role: .destructive) {
                        confirmRemove = true
                    }
                    .disabled(!Key.allCases.contains { store.ownToken($0) != nil } && store.linked == nil)
                } footer: {
                    Text(L("Deletes the keys typed or scanned here and stops using the Mac's keys on this device. The saved list, widgets and delivered notifications are cleared too. The Mac keeps its keys.",
                           "Löscht die hier eingetragenen oder gescannten Schlüssel und nutzt die Schlüssel vom Mac auf diesem Gerät nicht mehr. Auch die gespeicherte Liste, Widgets und zugestellte Mitteilungen werden geleert. Der Mac behält seine."))
                }
                Section {
                    // English users get the English translation; the German page is the binding text (IDEAS 135).
                    external(L("Privacy policy", "Datenschutz"), URL(string: appIsGerman ? "https://deploycenter.app/datenschutz.html" : "https://deploycenter.app/privacy.html")!)
                    external(L("Help for the iPhone app", "Hilfe zur iPhone-App"), URL(string: appIsGerman ? "https://deploycenter.app/de/docs/iphone/" : "https://deploycenter.app/docs/iphone/")!)
                    external(L("Website", "Website"), URL(string: appIsGerman ? "https://deploycenter.app/de/" : "https://deploycenter.app/")!)
                    LabeledContent(L("Version", "Version"), value: store.versionText).textSelection(.enabled)
                    // The report holds the version, the system and what is connected, never a key or a project name (IDEEN-12 C55).
                    if let u = store.reportURL { external(L("Report a problem …", "Fehler melden …"), u) }
                } footer: {
                    Text(L("Deploy Center is not affiliated with Vercel, Render or GitHub.",
                           "Deploy Center steht in keiner Verbindung zu Vercel, Render oder GitHub."))
                }
            }
            // deploycenter://settings/keys and …/notifications, the welcome page and the note "key refused" (IDEEN-74 ui 1531, 1648).
            .task {
                guard let to = store.settingsSection else { return }
                store.settingsSection = nil
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation { jumpTo.scrollTo(to, anchor: .top) }
                if to == SettingsPart.keys && store.ownToken(.vercel) == nil && store.ownToken(.render) == nil { focus = .vercel }
            }
            }
            .navigationTitle(L("Settings", "Einstellungen"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(dirty ? L("Save", "Sichern") : L("Done", "Fertig")) { if save() { dismiss() } }
                        .keyboardShortcut("s", modifiers: .command)
                }
                if dirty {
                    ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction) }
                }
            }
            // Swiping the sheet down would drop typed keys without a word.
            .interactiveDismissDisabled(dirty)
            .alert(L("This key looks wrong", "Dieser Schlüssel sieht falsch aus"), isPresented: Binding(get: { badKey != nil }, set: { if !$0 { badKey = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(badKey ?? "") }
            .alert(L("Could not save every key", "Konnte nicht jeden Schlüssel sichern"), isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(L("The device's keychain refused it. The keys that were there before are kept.",
                       "Der Schlüsselbund des Geräts hat abgelehnt. Die vorherigen Schlüssel bleiben erhalten."))
            }
            // Back from a page of these settings: typed, unsaved keys stay in their fields (IDEEN-74 ui, bugs).
            .onAppear {
                if !dirty { loadFields() }; unreadNotes = NoteInbox.load().unread
                // From the list's empty state: straight to the Vercel team ID (IDEEN-74 ui 159).
                if SettingsJump.vercelTeam {
                    SettingsJump.vercelTeam = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focus = .vercelTeam }
                }
            }
            // Back from the history after "Mark all as read", or a new note: the number is right at once.
            .onReceive(NotificationCenter.default.publisher(for: .noteInboxChanged)) { _ in unreadNotes = NoteInbox.load().unread }
            .task { await checkNotes() }
            // Back from the iOS Settings, where Live Activities are switched.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in activitiesOn = LiveDeploy.enabled }
            .task(id: store.token(.github)) { githubScopes = await GitHub(token: store.token(.github)).scopes() }
            // A QR code scanned from here writes the keychain: read it again, or "Done" would save the old fields over it.
            .sheet(isPresented: $connect, onDismiss: loadFields) { ConnectMacView(store: store) }
            .sheet(isPresented: $guide) { SetupGuideView(store: store) }
            .confirmationDialog(L("Switch to demo data?", "Zu Demodaten wechseln?"), isPresented: $confirmDemo, titleVisibility: .visible) {
                Button(L("Show demo projects", "Demo-Projekte zeigen")) { store.demo = true }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(L("The list shows made-up projects until you switch it off. Your keys stay. Nothing real is deployed in the demo.",
                       "Die Liste zeigt erfundene Projekte, bis du es ausschaltest. Deine Schlüssel bleiben. In der Demo wird nichts Echtes deployt."))
            }
            .confirmationDialog(L("Remove all keys from this device?", "Alle Schlüssel von diesem Gerät entfernen?"),
                                isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(L("Remove", "Entfernen"), role: .destructive) {
                    // With the lock or Face ID on, whoever holds an unlocked phone must not strip the protection or the keys (IDEEN-12 C38).
                    Task {
                        var allowed = !(lockOnOpen || biometricsOnly)
                        if !allowed { allowed = await store.authenticate(L("Remove all keys from this device", "Alle Schlüssel von diesem Gerät entfernen")) }
                        if allowed {
                            store.removeAllKeys(); loadFields(); testResults = []
                            Haptics.success()
                            AccessibilityNotification.Announcement(L("All keys removed", "Alle Schlüssel entfernt")).post()
                        } else {
                            AccessibilityNotification.Announcement(L("Nothing removed", "Nichts entfernt")).post()
                        }
                    }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
        }
    }

    /// A link that leaves the app: the arrow says Safari opens.
    private func external(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack { Text(title); Spacer(); Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
    }

    /// A switch that protects: turning it ON is free, turning it OFF asks for Face ID, Touch ID or the code first.
    private func guarded(_ b: Binding<Bool>, _ reason: String) -> Binding<Bool> {
        Binding(get: { b.wrappedValue }, set: { on in
            if on { b.wrappedValue = true; return }
            Task { if await store.authenticate(reason) { b.wrappedValue = false } }
        })
    }

    /// The protection of a key is set when it is written: write each one again.
    private func rewriteKeys() {
        let ok = Key.allCases.compactMap { k in store.ownToken(k).map { store.setOwnToken(k, $0) } }.allSatisfy { $0 }
        if !ok { saveFailed = true }
    }

    private func loadFields() {
        var f: [Key: String] = [:]
        for k in Key.allCases { f[k] = store.ownToken(k) ?? "" }
        fields = f; saved = f
    }

    private var backgroundProblem: String? {
        if UIApplication.shared.backgroundRefreshStatus != .available || ProcessInfo.processInfo.isLowPowerModeEnabled {
            return L("Background App Refresh is off for Deploy Center or Low Power Mode is on: no checks run in the background.",
                     "Hintergrundaktualisierung ist für Deploy Center aus oder der Stromsparmodus ist an: im Hintergrund wird nichts geprüft.")
        }
        return Background.scheduleError
    }

    private func checkNotes() async {
        notesDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
    }

    /// A cheap read per key (the typed one, else the Mac's): who it belongs to, or why it fails.
    private func test() async {
        testing = true; defer { testing = false }
        testResults = []
        func pick(_ k: Key) -> String? {
            let typed = (fields[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return typed.isEmpty ? store.linkedToken(k) : typed
        }
        let v = pick(.vercel), r = pick(.render), g = pick(.github)
        // The team of the token tested: a typed token goes with the typed team only, never with the Mac's.
        let typedVercel = !(fields[.vercel] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let typedTeam = (fields[.vercelTeam] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let t: String? = typedVercel ? (typedTeam.isEmpty ? nil : typedTeam) : pick(.vercelTeam)
        if let v {
            testResults.append("Vercel: " + (await result {
                // No team typed: the one team the token sees, as the list does; with several, say so.
                var team = t, note = ""
                if team == nil {
                    let r = try await Vercel.resolveTeam(token: v)
                    team = r.id
                    if r.teams > 1 { note = L(" · personal account; \(r.teams) teams: enter a team id to see a team's projects", " · persönliches Konto; \(r.teams) Teams: trag eine Team-ID ein, um ein Team zu sehen") }
                }
                // A typed team id is asked about too: a typo would otherwise only show as an empty list.
                if let id = t { note = " · " + L("Team: ", "Team: ") + (try await Vercel(token: v, team: id).teamName()) }
                return try await Vercel(token: v, team: team).whoami() + note
            }))
        }
        if let r { testResults.append("Render: " + (await result { try await Render(key: r).whoami() })) }
        if let g { testResults.append("GitHub: " + (await result { try await GitHub(token: g).whoami() })) }
        if testResults.isEmpty { testResults = [L("No key to test. Enter one above or connect the Mac.", "Kein Schlüssel zum Testen. Trag oben einen ein oder verbinde den Mac.")] }
        AccessibilityNotification.Announcement(testResults.joined(separator: ". ")).post()
    }
    private func result(_ f: () async throws -> String) async -> String {
        do { return try await f() } catch { return explain(error) }
    }

    private func save() -> Bool {
        guard dirty else { return true }
        for k in Key.allCases where (fields[k] ?? "") != (saved[k] ?? "") {
            if k == .vercelTeam { if let why = TokenShape.teamProblem(fields[k] ?? "") { badKey = why; return false }; continue }
            if let why = TokenShape.problem(fields[k] ?? "", render: k == .render) { badKey = why; return false }
        }
        // Only what was changed: a key that could not be read (locked keychain) shows as an empty field,
        // and writing that field back would delete it.
        let ok = Key.allCases.filter { (fields[$0] ?? "") != (saved[$0] ?? "") }
            .map { store.setOwnToken($0, fields[$0] ?? "") }.allSatisfy { $0 }
        Background.schedule()
        Task { await store.reload() }
        if !ok { saveFailed = true; return false }
        // A token pasted into a field must not wait on the clipboard (Universal Clipboard, clipboard managers) (IDEEN-12 C39).
        if let c = UIPasteboard.general.string, !c.isEmpty, Key.allCases.contains(where: { fields[$0] == c }) { UIPasteboard.general.items = [] }
        saved = fields
        store.message = nil    // an old error must not stay at the top (IDEEN-74 ui 1053)
        return true
    }
}


extension Color {
    /// Orange for small text: the system orange is about 2.3:1 on white; this one reaches 4.5:1 in light mode and is the system orange in dark mode.
    static let warningText = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : Contrast.warning.ui })
    /// Red, green and blue for small text: the system colors are under 4.5:1 on white (see Contrast).
    static let errorText = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemRed : Contrast.error.ui })
    static let successText = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemGreen : Contrast.success.ui })
    static let activeText = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemBlue : Contrast.active.ui })
}

extension Contrast.RGB { var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) } }
