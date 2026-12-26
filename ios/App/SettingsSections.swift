// Settings, lower part: protection, demo, notifications, quiet hours, Live Activities, help, removing keys, about (IDEEN-74 ui C).

import GameController
import LocalAuthentication
import SwiftUI

extension SettingsView {
    // MARK: Search

    /// The parts that match the search; a tap jumps there (IDEEN-74 ui 1210).
    @ViewBuilder func searchResults(_ proxy: ScrollViewProxy) -> some View {
        let found = SettingsSection.matching(search)
        Section {
            if found.isEmpty {
                Text(L("Nothing found.", "Nichts gefunden.")).foregroundStyle(.secondary)
            }
            ForEach(found, id: \.self) { s in
                Button(s.title) {
                    search = ""
                    // Quiet hours show only with notifications on: then the jump goes to the notifications.
                    let target: SettingsSection = s == .quiet && !notify ? .notifications : s
                    Task { try? await Task.sleep(for: .milliseconds(200)); withAnimation { proxy.scrollTo(target, anchor: .top) } }
                }
            }
        } header: { Text(L("Found", "Gefunden")) }
    }

    // MARK: Protection

    /// The device's own biometry, or nil when none is set up (IDEEN-74 ui 1108, 1110).
    var biometryName: String? {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch c.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return nil
        }
    }

    /// Switching the lock on asks once right away, so a broken Face ID shows before it locks anyone out (IDEEN-74 ui 1103).
    var lockBinding: Binding<Bool> {
        Binding(get: { lockOnOpen }, set: { on in
            Task {
                if on {
                    if await store.authenticate(L("Check that unlocking works", "Prüfen, ob das Entsperren klappt")) {
                        withAnimation(reduceMotion ? nil : Animation.default) { lockOnOpen = true }    // IDEEN-74 ui 1104
                    } else {
                        AccessibilityNotification.Announcement(L("The lock stays off", "Die Sperre bleibt aus")).post()
                    }
                } else if await store.authenticate(L("Turn off the lock", "Sperre ausschalten")) {
                    withAnimation(reduceMotion ? nil : Animation.default) { lockOnOpen = false }
                }
            }
        })
    }

    /// "Set by <organization>" under a switch the MDM holds.
    func heldNote(_ m: ManagedConfig) -> some View {
        Label(ManagedRows.note(m), systemImage: "building.2").font(.footnote).foregroundStyle(.secondary)
    }

    /// "Look only": on without a question, off only after Face ID. The role in force and where it comes from under it.
    @ViewBuilder func observerRows(_ managed: ManagedConfig) -> some View {
        let role = Roles.current(managed: managed, local: Roles.Role(rawValue: roleLocal))
        let observer = Binding(get: { roleLocal == Roles.Role.viewer.rawValue || role.role == .viewer },
                               set: { roleLocal = $0 ? Roles.Role.viewer.rawValue : "" })
        Toggle(L("Look only (observer)", "Nur ansehen (Beobachter)"), isOn: guarded(observer, L("Allow deploys from this iPhone again", "Deploys von diesem iPhone wieder erlauben")))
            .disabled(managed.role == .viewer)
        VStack(alignment: .leading, spacing: 4) {
            Text(Roles.header(role)).accessibilityLabel(Roles.spoken(role, locked: role.role == .viewer ? L("No deploy, rollback or cancel.", "Kein Deploy, Zurückrollen oder Abbrechen.") : nil))
            Text(Roles.notAccessControl)
        }
        .font(.footnote).foregroundStyle(.secondary)
    }

    /// The most important first: the lock and its wait, Face ID, strict protection, then hidden names (IDEEN-74 ui 1240).
    @ViewBuilder var protectionSection: some View {
        // What the company's MDM holds stays visible, greyed, with who set it (IDEEN-74 E383).
        let managed = ManagedConfig.current, held = ManagedRows.held(managed)
        Section {
            if managed.isManaged {
                NavigationLink { ManagedView() } label: {
                    Label(managed.organizationName.map { L("Managed by \($0)", "Verwaltet von \($0)") } ?? L("Managed by your organization", "Von deiner Organisation verwaltet"),
                          systemImage: "building.2")
                }
            }
            NavigationLink { SecurityCheckView(store: store) } label: { Label(L("Security check", "Sicherheits-Check"), systemImage: "checkmark.shield") }
            NavigationLink { PolicyView(store: store) } label: { Label(L("Policy in force", "Geltende Regeln"), systemImage: "checklist") }
            NavigationLink { AuditLogView(store: store) } label: { Label(L("Audit log", "Audit-Log"), systemImage: "list.bullet.rectangle") }
            NavigationLink { OrgHygieneView(store: store) } label: { Label(L("Organisation hygiene", "Org-Hygiene"), systemImage: "building.2") }
            // Here and not under notifications: it must be switched off again with notifications off too.
            WallModeToggle()
            Toggle(L("Lock the app", "App sperren"), isOn: held.contains(.lock) ? .constant(true) : lockBinding)
                .disabled(held.contains(.lock))
                .id(SettingsSection.protection)
                .onChange(of: lockOnOpen) { _, _ in
                    Spotlight.index(store.projects, demo: store.demo); QuickActions.update(store.projects)
                    store.writeSnapshot()               // the widget catalog drops the names at once
                }
            if held.contains(.lock) { heldNote(managed) }
            // Without a code `unlock()` lets everyone in: said, not silently "on".
            if (lockOnOpen || held.contains(.lock)) && !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) {
                Label(L("This device has no passcode, so the lock protects nothing. Set one in the iOS Settings.",
                        "Dieses Gerät hat keinen Code, die Sperre schützt daher nichts. Lege einen in den iOS-Einstellungen fest."),
                      systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
            }
            if lockOnOpen || held.contains(.lock) {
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
                // A phone left on the desk with the app open locks too (IDEEN-74 F451). Longer or off asks first.
                Picker(L("Lock without a touch", "Sperren ohne Berührung"), selection: Binding(get: { idleLock }, set: { new in
                    if new != 0 && (idleLock == 0 || new <= idleLock) { idleLock = new; return }
                    Task {
                        if await store.authenticate(L("Wait longer before the app locks", "Länger warten, bevor die App sperrt")) { idleLock = new }
                        else { AccessibilityNotification.Announcement(L("Not changed", "Nicht geändert")).post() }
                    }
                })) {
                    ForEach(SessionGuard.idleChoices, id: \.self) { m in
                        Text(m == 0 ? L("Never", "Nie") : L("\(m) min", "\(m) Min.")).tag(m)
                    }
                }
            }
            if let bio = biometryName {
                Toggle(L("\(bio) only (no passcode) to deploy and unlock", "Zum Deployen und Entsperren nur \(bio) (kein Code)"),
                       isOn: held.contains(.biometricsOnly) ? .constant(true) : guarded($biometricsOnly, L("Allow the passcode to deploy", "Code zum Deployen erlauben")))
                    .disabled(held.contains(.biometricsOnly))
                if held.contains(.biometricsOnly) { heldNote(managed) }
            } else {
                // No Face ID or Touch ID set up: the switch would do nothing, the code stays the way in (IDEEN-74 ui 1110).
                Toggle(L("Face ID or Touch ID only (no passcode)", "Nur Face ID oder Touch ID (kein Code)"),
                       isOn: guarded($biometricsOnly, L("Allow the passcode to deploy", "Code zum Deployen erlauben")))
                    .disabled(!biometricsOnly)
                Text(L("No Face ID or Touch ID is set up on this device.", "Auf diesem Gerät ist kein Face ID / Touch ID eingerichtet."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle(L("Strict protection of the keys", "Strenger Schutz der Schlüssel"),
                   isOn: managed.strictKeyProtection == true ? .constant(true) : guarded($strictKeys, L("Turn off strict protection", "Strengen Schutz ausschalten")))
                .disabled(managed.strictKeyProtection == true)
                .onChange(of: strictKeys) { _, _ in
                    rewriteKeys()
                    Background.schedule()
                    if !saveFailed { AccessibilityNotification.Announcement(L("Keys protected again", "Schlüssel neu geschützt")).post() }
                }
            if managed.strictKeyProtection == true { heldNote(managed) }
            Toggle(L("Type the name before a deploy", "Vor einem Deploy den Namen eintippen"),
                   isOn: managed.typeToConfirm == true ? .constant(true) : guarded($typeToConfirm, L("Deploy without typing the name", "Ohne Eintippen deployen")))
                .disabled(managed.typeToConfirm == true)
            if managed.typeToConfirm == true { heldNote(managed) }
            observerRows(managed)
            Toggle(L("Press and hold to deploy", "Zum Deployen gedrückt halten"), isOn: guarded($holdToConfirm, L("Deploy with a single tap", "Mit einem Tipp deployen")))
            // The side effect shows before it surprises (IDEEN-74 ui 1111).
            if Keychain.strict && notify {
                Label(L("Notifications from the background no longer come.", "Mitteilungen im Hintergrund kommen dann nicht mehr."), systemImage: "bell.slash")
                    .font(.footnote).foregroundStyle(Color.warningText)
            }
            // The long text on demand: at the largest sizes it pushed everything else away (IDEEN-74 ui 1124).
            DisclosureGroup(L("What does this mean?", "Was heißt das?")) {
                Text(L("Strict protection: keys typed or scanned here can be read only while the iPhone is unlocked, and nothing is checked in the background (no notifications). A deploy is followed only while the app is open. It does not cover keys that come from the Mac.",
                       "Strenger Schutz: Hier eingetragene oder gescannte Schlüssel sind nur bei entsperrtem iPhone lesbar, und im Hintergrund wird nichts geprüft (keine Mitteilungen). Ein Deploy wird nur verfolgt, solange die App offen ist. Für Schlüssel vom Mac gilt er nicht."))
                    .font(.footnote)
            }
            // For showing the phone to others: stand-ins everywhere. Showing the names again asks first.
            Toggle(L("Hide project names", "Projektnamen verbergen"), isOn: held.contains(.hideNames) ? .constant(true) : guarded($maskNames, L("Show the project names", "Projektnamen zeigen")))
                .disabled(held.contains(.hideNames))
                .onChange(of: maskNames) { _, on in NameMaskSwitch.changed(on, store: store) }
            if held.contains(.hideNames) { heldNote(managed) }
            Picker(L("Undo window before a deploy", "Bedenkzeit vor dem Deploy"), selection: $undoSeconds) {
                ForEach(UndoWindow.choices, id: \.self) { Text($0 == 0 ? L("Off", "Aus") : L("\($0) s", "\($0) Sek."))
                    .accessibilityLabel($0 == 0 ? L("Off", "Aus") : $0 == 1 ? L("1 second", "1 Sekunde") : L("\($0) seconds", "\($0) Sekunden")).tag($0) }
            }
            // The MDM's shortest wait (undoWindowMinSeconds): greyed once no choice here could be longer.
            .disabled(managed.undoSeconds(user: 0) >= (UndoWindow.choices.last ?? 0))
            if managed.undoSeconds(user: 0) > 0 {
                Label(L("Your organization waits at least \(managed.undoSeconds(user: 0)) s before a deploy.",
                        "Deine Organisation wartet vor einem Deploy mindestens \(managed.undoSeconds(user: 0)) Sek."), systemImage: "building.2")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            // A swipe by accident hides or asks to deploy: it can be switched off; the long press keeps every action.
            Toggle(L("Swipe actions in the list", "Wischaktionen in der Liste"), isOn: Binding(get: { !swipeOff }, set: { swipeOff = !$0 }))
            // An iPad has no Taptic Engine: the switch would do nothing there (IDEEN-74 ui 1119).
            if !isPad {
                Toggle(L("Vibrate on deploy and rollback", "Vibrieren beim Deployen und Zurückrollen"), isOn: Binding(get: { !hapticsOff }, set: { on in
                    hapticsOff = !on
                    if on { Haptics.success() }    // one sample, so it is felt what is meant (IDEEN-74 ui 1120)
                }))
            }
            Toggle(L("Keep projects out of Spotlight", "Projekte nicht in Spotlight zeigen"), isOn: managed.spotlight(user: true) ? $noSpotlight : .constant(true))
                .disabled(!managed.spotlight(user: true))
                .onChange(of: noSpotlight) { _, off in
                    Spotlight.index(store.projects, demo: store.demo)
                    AccessibilityNotification.Announcement(off ? L("Spotlight entries removed", "Spotlight-Einträge entfernt") : L("Spotlight entries created again", "Spotlight-Einträge wieder angelegt")).post()
                }
            if !managed.spotlight(user: true) { heldNote(managed) }
            // Commit and pull request authors as initials, for showing the phone to others (IDEEN-74 J744).
            Toggle(L("Show authors as initials", "Autoren nur als Initialen zeigen"), isOn: $hideAuthors)
            // Commit titles often name customers: on screen while read, never in the saved list or histories.
            Toggle(L("Do not store commit texts", "Commit-Texte nicht speichern"), isOn: $noCommitCache)
                .onChange(of: noCommitCache) { _, on in
                    guard on else { return }
                    HistoryCache.clear()
                    try? FileManager.default.removeItem(at: Background.lastURL)
                }
            // The app switcher shows a plain cover, also without the lock (IDEEN-74 J777).
            if !lockOnOpen {
                Toggle(L("Always hide in the app switcher", "Im App-Umschalter immer verdecken"), isOn: $alwaysCover)
            }
            // Shared build logs and error texts hide IP addresses too (IDEEN-74 J759; DEPLOYS_MASK_IPS on the Mac).
            Toggle(L("Open dashboards and GitHub inside the app", "Dashboards und GitHub in der App öffnen"), isOn: $linksInApp)
            Toggle(L("Mask IP addresses in shared logs", "IP-Adressen in geteilten Logs maskieren"), isOn: $maskIPs)
                .onChange(of: maskIPs) { _, on in LogMask.maskIPs = on || ManagedConfig.current.maskIPs == true }
            // How long the deploy history of a project stays for offline reading (IDEEN-74 J761); the company's period wins.
            if ManagedConfig.current.retentionDays == nil {
                Picker(L("Keep deploy history", "Deploy-Verlauf behalten"), selection: $historyDays) {
                    ForEach(Retention.choices, id: \.self) { Text(L("\($0) days", "\($0) Tage")).tag($0) }
                }
                .onChange(of: historyDays) { _, d in HistoryCache.prune(days: d) }
            }
        } header: { Text(L("Protection", "Schutz")) } footer: {
            VStack(alignment: .leading, spacing: 8) {    // 8 pt: paragraphs stay apart at the largest sizes (IDEEN-74 ui 1241)
                Text(L("Lock the app: asks for \(store.unlockName) when Deploy Center opens or comes back after the time under “Lock after”, and hides the list in the app switcher. The demo does not lock.",
                       "App sperren: fragt nach \(store.unlockName), wenn Deploy Center öffnet oder nach der unter „Sperren nach“ gewählten Zeit zurückkommt, und verdeckt die Liste im App-Umschalter. Die Demo sperrt nicht."))
                Text(L("Hide project names: stand-ins everywhere, for screenshots and screen sharing.",
                       "Projektnamen verbergen: Platzhalter überall, für Bildschirmfotos und geteilte Bildschirme."))
                // How the switches work together (IDEEN-74 ui 1228).
                Text(L("With the lock on, Spotlight shows stand-ins only.", "Mit Sperre zeigt Spotlight nur Platzhalter."))
                Text(L("With an undo time a deploy waits after Face ID and can be undone.",
                       "Mit Bedenkzeit wartet ein Deploy nach Face ID und lässt sich zurücknehmen."))
            }
        }
    }

    // MARK: Demo

    /// The demo is no notification setting: a part of its own (IDEEN-74 ui 1125).
    @ViewBuilder var demoSection: some View {
        Section {
            // Turning it on replaces the real list with made-up projects: with keys in place, ask first.
            Toggle(L("Demo mode (made-up projects)", "Demo-Modus (erfundene Projekte)"),
                   isOn: Binding(get: { store.demo }, set: { on in
                       if on && store.hasAccount { confirmDemo = true; return }
                       // Back to the real list: said, so a moment of an empty list is not a riddle (IDEEN-74 ui 1126).
                       if !on && store.demo { AccessibilityNotification.Announcement(L("Loading your projects", "Echte Projekte werden geladen")).post() }
                       store.demo = on
                   }))
                .id(SettingsSection.demo)
            if !store.demo && store.loading {
                HStack { ProgressView(); Text(L("Loading your projects …", "Echte Projekte werden geladen …")).foregroundStyle(.secondary) }
            }
        } header: { Text(L("Demo", "Demo")) } footer: {
            Text(L("Nothing real is started in demo mode.", "Im Demo-Modus wird nichts Echtes gestartet."))    // IDEEN-74 ui 1239
        }
    }

    // MARK: Notifications

    var badgeBinding: Binding<SettingsLogic.Badge> {
        Binding(get: { SettingsLogic.badge(failed: badgeFailed, off: badgeOff, approvals: badgeApprovals) }, set: { b in
            badgeOff = b == .none
            if b != .none { badgeFailed = b == .failed; badgeApprovals = b == .approvals }
            Task { await store.updateBadge() }
            AccessibilityNotification.Announcement(L("Badge: ", "Kennzeichen: ") + badgeTitle(b)).post()    // IDEEN-74 ui 1223
        })
    }
    func badgeTitle(_ b: SettingsLogic.Badge) -> String {
        switch b {
        case .waiting: L("Waiting PRs", "Wartende PRs")
        case .failed: L("Failed projects", "Fehlgeschlagene Projekte")
        case .approvals: L("Open approvals", "Offene Freigaben")
        case .none: L("None", "Kein Kennzeichen")
        }
    }
    /// A menu cuts long German options at the largest sizes; a page of its own does not (IDEEN-74 ui 1135).
    @ViewBuilder func adaptive<P: View>(_ picker: P) -> some View {
        if typeSize.isAccessibilitySize { picker.pickerStyle(.navigationLink) } else { picker }
    }
    var backgroundCause: SettingsLogic.BackgroundCause? { SettingsLogic.backgroundCause(refreshAvailable: refreshOn, lowPower: lowPower) }
    /// Without a key and without the demo there is nothing to check (IDEEN-74 ui 1222).
    var nothingToNotify: Bool { !store.hasAccount && !store.demo }

    @ViewBuilder var notificationsSection: some View {
        Section {
            Toggle(L("Notify about waiting, failed and live deploys", "Bei wartenden, fehlgeschlagenen und live gegangenen Deploys melden"), isOn: $notify)
                .id(SettingsSection.notifications)
                .disabled(asking || (nothingToNotify && !notify))    // no double tap while iOS asks (IDEEN-74 ui 1129)
                .onChange(of: notify) { _, on in
                    // Switched back off when iOS says no; the system settings can change that later.
                    Task {
                        if on {
                            asking = true
                            let allowed = await Background.requestPermission()
                            asking = false
                            if !allowed { notify = false }
                        }
                        await checkNotes(); await store.updateBadge(); Background.schedule()
                        await MorningSummaryNote.schedule(store.projects, demo: store.demo)
                        await EveningSummaryNote.schedule(store.projects, demo: store.demo)
                    }
                }
            if asking {
                HStack { ProgressView(); Text(L("Waiting for iOS …", "Warte auf iOS …")).foregroundStyle(.secondary) }
            }
            if nothingToNotify && !notify {
                Text(L("Enter a key first.", "Erst einen Schlüssel eintragen.")).font(.footnote).foregroundStyle(.secondary)
            }
            // One message right under the switch, not a banner out of sight as well (IDEEN-74 ui 1128).
            if notesDenied {
                Label(L("Notifications are off for Deploy Center.", "Mitteilungen sind für Deploy Center aus."), systemImage: "bell.slash").foregroundStyle(Color.warningText)
                Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { openSettings() }
            }
            // A note that does not arrive: send one and say what iOS would do with it.
            if notify {
                Button(L("Send a test notification", "Test-Mitteilung senden")) { Task { await testNote() } }
                ForEach(noteCheck, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                if notesSummarized && noteCheck.isEmpty {
                    Label(L("Notes arrive in the scheduled summary, not at once.", "Mitteilungen kommen in der geplanten Zusammenfassung an, nicht sofort."), systemImage: "clock.badge")
                        .foregroundStyle(Color.warningText)
                }
            }
            if notify {
                adaptive(Picker(L("Notify about", "Mitteilen bei"), selection: $failuresOnly) {
                    Text(L("Waiting and failures", "Wartendem und Fehlern")).tag(false)
                    Text(L("Failures only", "Nur Fehler")).tag(true)
                })
                // What the choice means (IDEEN-74 ui 1238).
                Text(failuresOnly ? L("Failures only: waiting changes do not notify.", "Nur Fehler: Wartende Änderungen melden sich nicht.")
                                  : L("Waiting changes and failed builds both notify.", "Wartende Änderungen und fehlgeschlagene Builds melden sich beide."))
                    .font(.footnote).foregroundStyle(.secondary)
                adaptive(Picker(L("App icon badge", "Kennzeichen am App-Symbol"), selection: badgeBinding) {
                    ForEach(SettingsLogic.Badge.allCases, id: \.self) { Text(badgeTitle($0)).tag($0) }
                })
                // Exactly the cause, and the way to fix it (IDEEN-74 ui 1143, 1144).
                if let c = backgroundCause {
                    Label(SettingsLogic.backgroundText(c), systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.warningText)
                    if c == .refreshOff { Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { openSettings() } }
                } else if let e = Background.scheduleError {
                    Text(e).font(.footnote).foregroundStyle(Color.warningText)
                }
            }
            // No background check on cellular or a hotspot, if wanted; Low Data Mode skips it always (IDEEN-74 I670, I737).
            Toggle(L("Background checks on Wi-Fi only", "Hintergrund-Prüfung nur im WLAN"), isOn: $backgroundWifiOnly)
            // "Mute for today" from a note: visible here, and undone here.
            if let until = mutedUntil, until > Date() {
                LabeledContent(L("Muted until", "Stumm bis"), value: SettingsLogic.mutedText(until))    // IDEEN-74 ui 1136
                Button(L("Unmute now", "Stummschaltung aufheben")) {
                    UserDefaults.standard.removeObject(forKey: Notes.mutedKey); mutedUntil = nil
                    Haptics.success()
                    AccessibilityNotification.Announcement(L("Notifications on again", "Mitteilungen wieder an")).post()
                }
            }
        } header: { Text(L("Notifications", "Mitteilungen")) } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Checks run in the background only when iOS allows it, which can be rarely or, in Low Power Mode, not at all. Deploy Center has no server of its own, so a note can come late or not at all.",
                       "Geprüft wird im Hintergrund nur, wenn iOS es erlaubt: manchmal selten, im Stromsparmodus gar nicht. Deploy Center hat keinen eigenen Server, ein Hinweis kann also spät oder gar nicht kommen."))
                if notify {
                    // The last time iOS let the background check run (IDEEN-12 C19); one sentence, kept current (IDEEN-74 ui 1146).
                    if let at = Background.lastRun {
                        TimelineView(.periodic(from: .now, by: 60)) { _ in
                            let ago = at.formatted(.relative(presentation: .named).locale(appLocale))
                            Text(L("Last background check: \(ago)", "Letzte Prüfung im Hintergrund: \(ago)"))
                        }
                    } else {
                        Text(L("No background check has run yet. iOS starts one after a while, more often when you open the app daily.", "Im Hintergrund wurde noch nichts geprüft. iOS startet die Prüfung nach einer Weile, öfter, wenn du die App täglich öffnest."))
                    }
                }
            }
        }
    }

    // MARK: Quiet hours and summaries

    /// A time of day on the fixed UTC day of `clock`, in the app's language: 24 hours in German (IDEEN-74 ui 1247, 1248).
    func clockPicker(_ title: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: clock(minutes), displayedComponents: .hourAndMinute)
            .environment(\.timeZone, SettingsLogic.clockZone)
            .environment(\.locale, appLocale)
    }
    func counts() -> (waiting: Int, failed: Int, live: Int) {
        let muted = Set(UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? [])
        let mine = store.projects.filter { !muted.contains($0.key) }
        return (mine.waitingOnly.count, mine.filter(\.failed).count, EveningSummary.liveToday(mine.map(\.liveAt)))
    }
    /// The summary as it would read now, shown here and not sent (IDEEN-74 ui 1226).
    func showExample(evening: Bool) {
        let c = counts(), asOf = (store.loadedAt ?? Date()).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        let text = evening ? EveningSummary.text(live: c.live, waiting: c.waiting, failed: c.failed, asOf: asOf)
                           : MorningSummary.text(waiting: c.waiting, failed: c.failed, asOf: asOf, closed: store.feed?.closed(at: Date()))
        example = text ?? L("Nothing waits and nothing failed: no summary would come now.", "Nichts wartet und nichts ist fehlgeschlagen: Jetzt käme kein Bericht.")
    }
    @ViewBuilder func quietWarning(_ minute: Int) -> some View {
        // A summary in the quiet hours stays away without a word (IDEEN-74 ui 1155).
        if SettingsLogic.summaryInQuiet(minute, quietOn: quietOn, from: quietFrom, to: quietTo) {
            Label(L("In the quiet hours: it does not come.", "Liegt in der Ruhezeit, kommt nicht."), systemImage: "moon.zzz")
                .font(.footnote).foregroundStyle(Color.warningText)
        }
    }

    var unreadBadge: Text? {
        guard let n = unreadNotes else { return Text(verbatim: "–") }
        return n > 0 ? Text(verbatim: "\(n)") : nil
    }

    @ViewBuilder var quietSection: some View {
        Section {
            OnCallToggle(store: store)
            Toggle(L("Quiet hours", "Ruhezeiten"), isOn: $quietOn).id(SettingsSection.quiet)
            if quietOn {
                clockPicker(L("Quiet from", "Ruhe ab"), $quietFrom)
                clockPicker(L("Quiet until", "Ruhe bis"), $quietTo)
                // Same start and end, or a night that runs into the morning (IDEEN-74 ui 1150).
                if let note = SettingsLogic.quietNote(from: quietFrom, to: quietTo) {
                    Text(note).font(.footnote).foregroundStyle(QuietHours.isEmpty(from: quietFrom, to: quietTo) ? Color.warningText : Color.secondary)
                }
                // Free days without notes (IDEEN-74 ui 1224).
                Toggle(L("Weekends quiet all day", "Auch am Wochenende ganztägig"), isOn: $quietWeekend)
            }
            Toggle(L("Morning summary", "Morgenbericht"), isOn: $summaryOn)
                .onChange(of: summaryOn) { _, _ in Task { await MorningSummaryNote.schedule(store.projects, demo: store.demo) } }
            if summaryOn {
                clockPicker(L("Morning summary at", "Morgenbericht um"), $summaryTime)
                    .onChange(of: summaryTime) { _, _ in Task { await MorningSummaryNote.schedule(store.projects, demo: store.demo) } }
                quietWarning(summaryTime)
                Button(L("Show an example", "Beispiel zeigen")) { showExample(evening: false) }
            }
            Toggle(L("Evening summary", "Abendbericht"), isOn: $eveningOn)
                .onChange(of: eveningOn) { _, _ in Task { await EveningSummaryNote.schedule(store.projects, demo: store.demo) } }
            if eveningOn {
                clockPicker(L("Evening summary at", "Abendbericht um"), $eveningTime)
                    .onChange(of: eveningTime) { _, _ in Task { await EveningSummaryNote.schedule(store.projects, demo: store.demo) } }
                quietWarning(eveningTime)
                Button(L("Show an example", "Beispiel zeigen")) { showExample(evening: true) }
            }
            NavigationLink { NoteInboxView(store: store) } label: {
                Text(L("Notification history", "Mitteilungsverlauf"))
            }
            // A history that cannot be read shows "–", not a calm 0 (IDEEN-74 ui 1249).
            .badge(unreadBadge)
            if FocusNotes.pinnedOnly() {
                Text(L("A Focus is on that reports pinned projects only (set in iOS Focus settings).", "Ein Fokus ist an, der nur angeheftete Projekte meldet (in den iOS-Fokus-Einstellungen)."))
            }
            if FocusNotes.failuresOnly() {
                Text(L("A Focus is on that reports failures only (set in iOS Focus settings).", "Ein Fokus ist an, der nur Fehler meldet (in den iOS-Fokus-Einstellungen)."))
            }
        } header: { Text(L("Quiet hours and summaries", "Ruhezeiten und Berichte")) } footer: {
            Text(L("In quiet hours the background check reports only failed builds. Both summaries count what waited and failed at the last check. With the evening summary, Friday 16:00 also says the weekly report is ready.",
                   "In den Ruhezeiten meldet die Prüfung im Hintergrund nur fehlgeschlagene Builds. Morgen- und Abendbericht zählen, was bei der letzten Prüfung wartete und fehlschlug. Mit dem Abendbericht meldet sich freitags um 16:00 auch der Wochenbericht."))
        }
    }

    // MARK: Live Activities

    @ViewBuilder var liveSection: some View {
        Section {
            if isPad {
                // Not "switched off": there is nothing to switch on here (IDEEN-74 ui 1167).
                Text(L("This device has no Live Activities.", "Auf diesem Gerät gibt es keine Live-Aktivitäten.")).id(SettingsSection.live)
            } else if activitiesOn {
                Toggle(L("Also show builds started by a push", "Auch Builds zeigen, die ein Push gestartet hat"), isOn: $liveForForeign)
                    .id(SettingsSection.live)
                    .onChange(of: liveForForeign) { _, on in if on { store.followForeignBuilds() } }
                // One sentence, and gone after a day or when hidden (IDEEN-74 ui 1165, 1166).
                if let e = LiveDeploy.lastError, SettingsLogic.liveErrorShown(at: LiveDeploy.lastErrorAt, dismissed: liveErrorDismissed) {
                    Text(L("The last Live Activity could not start (\(e)).", "Die letzte Live-Aktivität ließ sich nicht starten (\(e))."))
                        .font(.footnote).foregroundStyle(Color.warningText)
                    Button(L("Hide", "Ausblenden")) { LiveDeploy.lastError = nil; liveErrorDismissed = true }
                }
            } else {
                Text(L("Live Activities are off for Deploy Center in iOS.", "Live-Aktivitäten sind in iOS für Deploy Center ausgeschaltet.")).id(SettingsSection.live)
                Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { openSettings() }
            }
        } header: { Text(L("Live Activities", "Live-Aktivitäten")) } footer: {
            Text(L("When on: a running build that a push started gets a Live Activity when you open the app. Starts no build.",
                   "Wenn an: Ein laufender Build, den ein Push gestartet hat, bekommt beim Öffnen der App eine Live-Aktivität. Startet keinen Build."))
        }
    }

    // MARK: Help, language, removing, about

    /// A spent limit or a token that ends soon shows on the row, before the page is opened (IDEEN-74 ui 1174).
    var keyWarning: Bool {
        let low = ["api.vercel.com", "api.render.com", "api.github.com"].contains { KeyHealth.limit(host: $0).map(KeyHealth.low) ?? false }
        guard !low else { return true }
        guard let end = KeyHealth.expires(host: "api.github.com") else { return false }
        if case .ok = KeyHealth.expiry(of: end) { return false }
        return true
    }

    @ViewBuilder var helpSection: some View {
        Section {
            Toggle(L("Tips in the list", "Tipps in der Liste"), isOn: $showTips).id(SettingsSection.help)
            // Needs the Mac's feed with a price per build minute; without one the line stays away.
            Toggle(L("Build costs of 7 days in the list", "Build-Kosten der letzten 7 Tage in der Liste"), isOn: $costLine)
                // On again: the demo tour starts over too (GuideCards).
                .onChange(of: showTips) { _, on in if on { DemoTour.reset() } }
            Toggle(L("Show health card", "Gesundheitskarte zeigen"), isOn: $showHealthCard)
            // Tips shown once are gone for good otherwise (IDEEN-74 ui 1171).
            Button(L("Show tips again", "Tipps erneut zeigen")) {
                UserDefaults.standard.set(true, forKey: Self.resetTipsKey)
                DemoTour.reset(); showTips = true; tipsReset = true
                Haptics.success()
            }
            .disabled(tipsReset)
            if tipsReset {
                Text(L("The tips come back the next time Deploy Center starts.", "Die Tipps kommen beim nächsten Start von Deploy Center wieder.")).font(.footnote).foregroundStyle(.secondary)
            }
            NavigationLink(L("Setup guide …", "Einrichtungshilfe …")) { SetupGuideView(store: store, pushed: true).onDisappear { reloadChangedFields() } }
                .disabled(store.demo || !store.hasAccount)
            if store.demo || !store.hasAccount {
                // Grey without a reason was a riddle (IDEEN-74 ui 1172).
                Text(L("Available once a key is in place.", "Verfügbar, sobald ein Schlüssel eingetragen ist.")).font(.footnote).foregroundStyle(.secondary)
            }
            // Also on an iPhone with a keyboard attached (IDEEN-74 ui 1173).
            if isPad || GCKeyboard.coalesced != nil {
                NavigationLink { ShortcutsView() } label: { Label(L("Keyboard shortcuts", "Tastaturkürzel"), systemImage: "keyboard") }
            }
            NavigationLink { KeyHealthView(store: store) } label: {
                if keyWarning {
                    Label(L("Limits and keys", "Limits und Schlüssel"), systemImage: "exclamationmark.triangle.fill")
                        .accessibilityLabel(L("Limits and keys, needs attention", "Limits und Schlüssel, braucht Aufmerksamkeit"))
                } else {
                    Text(L("Limits and keys", "Limits und Schlüssel"))
                }
            }
            NavigationLink(L("Who am I where", "Wer bin ich wo")) { WhoAmIView(store: store) }
                .disabled(store.demo || !store.hasAccount)
            NavigationLink(L("Mac remote", "Mac fernsteuern")) { RemoteView() }
            // The size at a glance, without opening the page (IDEEN-74 ui 1175).
            NavigationLink { AppDataView() } label: {
                LabeledContent(L("Data of this app", "Daten dieser App"), value: Diagnostics.size(cacheBytes))
            }
        }
    }

    @ViewBuilder var languageSection: some View {
        Section {
            Button { openSettings() } label: {
                LabeledContent(L("Language …", "Sprache …"), value: appIsGerman ? "Deutsch" : "English")
            }.foregroundStyle(.primary).id(SettingsSection.language)
        } footer: {
            Text(L("The app follows your device's language. To pick another one for this app only: Settings → Deploy Center → Language.",
                   "Die App folgt der Sprache deines Geräts. Eine andere nur für diese App: Einstellungen → Deploy Center → Sprache."))
        }
    }

    /// What "Remove" covers, in numbers (IDEEN-74 ui 1180).
    var removeScope: String {
        let n = Key.allCases.filter { $0 != .vercelTeam && store.ownToken($0) != nil }.count
        let keys = plural(n, ("key", "Schlüssel"), ("keys", "Schlüssel"))
        let device = isPad ? "iPad" : "iPhone"
        let gone = store.linked != nil && !store.ignoreLink
            ? L("\(keys) on this \(device), the connection to the Mac paused. The Mac keeps its own.", "\(keys) auf diesem \(device), Verbindung zum Mac pausiert. Der Mac behält seine.")
            : L("\(keys) on this \(device). The Mac keeps its own.", "\(keys) auf diesem \(device). Der Mac behält seine.")
        return gone + " " + L("Your notes, pins, client labels and incidents stay.", "Deine Notizen, angehefteten Projekte, Kunden-Etiketten und Vorfälle bleiben.")
    }
    func removeAll() {
        // With the lock or Face ID on, whoever holds an unlocked phone must not strip the protection or the keys (IDEEN-12 C38).
        Task {
            var allowed = !(lockOnOpen || biometricsOnly)
            if !allowed { allowed = await store.authenticate(L("Remove all keys from this device", "Alle Schlüssel von diesem Gerät entfernen")) }
            if allowed {
                // What went, said afterwards (Art. 17, IDEEN-74 J750).
                let counts = ["keys": PhoneStore.TokenKey.allCases.filter { store.ownToken($0) != nil }.count, "history": HistoryCache.count, "logs": LogCache.count,
                              "inbox": NoteInbox.load().entries.count]
                store.removeAllKeys(); loadFields(); testResults = []
                store.say(DataInventory.deletedText(counts: counts, german: appLanguage == "de"))
                Haptics.success()
                AccessibilityNotification.Announcement(L("All keys removed", "Alle Schlüssel entfernt")).post()
            } else {
                AccessibilityNotification.Announcement(L("Nothing removed", "Nichts entfernt")).post()
            }
        }
    }

    @ViewBuilder var removeSection: some View {
        Section {
            Button(L("Remove all keys from this device …", "Alle Schlüssel von diesem Gerät entfernen …"), role: .destructive) {
                confirmRemove = true
            }
            .id(SettingsSection.remove)
            .disabled(!Key.allCases.contains { store.ownToken($0) != nil } && store.linked == nil)
        } footer: {
            Text(L("Deletes the keys typed or scanned here and stops using the Mac's keys on this device. The saved list, widgets and delivered notifications are cleared too. Your notes, pins, client labels and incidents stay; to delete those as well, use \"Hand the device back\" under Data of this app. The Mac keeps its keys.",
                   "Löscht die hier eingetragenen oder gescannten Schlüssel und nutzt die Schlüssel vom Mac auf diesem Gerät nicht mehr. Auch die gespeicherte Liste, Widgets und zugestellte Mitteilungen werden geleert. Deine Notizen, angehefteten Projekte, Kunden-Etiketten und Vorfälle bleiben; um auch sie zu löschen, nutze „Gerät zurückgeben“ unter Daten dieser App. Der Mac behält seine."))
        }
    }

    @ViewBuilder var aboutSection: some View {
        Section {
            // English users get the English translation; the German page is the binding text (IDEAS 135).
            external(L("Privacy policy", "Datenschutz"), URL(string: appIsGerman ? "https://deploycenter.app/datenschutz.html" : "https://deploycenter.app/privacy.html")!)
                .id(SettingsSection.about)
            external(L("Help for the iPhone app", "Hilfe zur iPhone-App"), URL(string: appIsGerman ? "https://deploycenter.app/de/docs/iphone/" : "https://deploycenter.app/docs/iphone/")!)
            external(L("Website", "Website"), URL(string: appIsGerman ? "https://deploycenter.app/de/" : "https://deploycenter.app/")!)
            // MIT, as the App Store expects to find it (IDEEN-74 ui 1188).
            external(L("Open source license (MIT)", "Open-Source-Lizenz (MIT)"), URL(string: ProjectRepo.url + "/blob/main/LICENSE")!)
            // How to report a security problem, privately (SECURITY.md); company customers look for it here.
            external(L("Report a security problem", "Sicherheitsproblem melden"), URL(string: ProjectRepo.url + "/blob/main/SECURITY.md")!)
            LabeledContent(L("Version", "Version"), value: store.versionText).textSelection(.enabled)
            // Crash and hang reports iOS handed the app: they leave the phone only when shared here.
            let crashes = CrashLog.load()
            if !crashes.isEmpty {
                ShareLink(item: CrashLog.text(crashes)) {
                    Label(L("Share reports (\(crashes.count))", "Berichte teilen (\(crashes.count))"), systemImage: "waveform.path.ecg")
                }.managedShare()
            }
            // The report holds the version, the system and what is connected, never a key or a project name (IDEEN-12 C55).
            // A managed phone asks its own IT first, not the project's issues (IDEEN-74 E405).
            if let it = ManagedConfig.current.supportLink {
                external(L("Contact your IT …", "IT kontaktieren …"), it)
            } else if ManagedConfig.current.refusal(.feedback) == nil, let u = store.reportURL {
                external(L("Report a problem …", "Fehler melden …"), u)
                Text(L("Opens a prefilled form without project names or keys.", "Öffnet ein vorausgefülltes Formular ohne Projektnamen und Schlüssel."))    // IDEEN-74 ui 1186
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text(L("Deploy Center is not affiliated with Vercel, Render or GitHub.",
                   "Deploy Center steht in keiner Verbindung zu Vercel, Render oder GitHub."))
        }
    }
}
