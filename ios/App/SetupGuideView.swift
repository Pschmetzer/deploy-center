// Deploy Center for iPhone — The guided start after the first connection: test the connection, add a widget,
// switch on notifications (with an optional lock). Step 1 (connect) is the welcome page.

import SwiftUI
import UserNotifications

struct SetupGuideView: View {
    @ObservedObject var store: PhoneStore
    var pushed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("notify") private var notify = false
    @AppStorage(NoteChoice.failuresOnlyKey) private var failuresOnly = false
    @AppStorage(MorningSummary.onKey) private var summaryOn = false
    @AppStorage("lockOnOpen") private var lockOnOpen = false
    /// The widget step sends people to the Home Screen; if iOS ends the app meanwhile, the guide goes on here.
    @SceneStorage("setupStep") private var stepRaw = SetupStep.test.rawValue
    @State private var testRun = 0
    @State private var testing = false
    @State private var tested = false
    @State private var denied = false
    @State private var allowed = false
    @State private var asking = false
    @State private var hasWidget = false
    @State private var finished = false
    @State private var keys = false
    @AccessibilityFocusState private var headingFocus: Bool

    private var step: SetupStep { SetupStep(rawValue: stepRaw) ?? .test }
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var stepText: String { L("Step \(step.rawValue) of \(SetupStep.count)", "Schritt \(step.rawValue) von \(SetupStep.count)") }

    var body: some View {
        // Pushed inside Settings it uses that stack: a second sheet on top of a sheet is two cards on an iPhone.
        Group { if pushed { page } else { NavigationStack { page } } }
        .presentationSizing(.form)
        .onChange(of: stepRaw) { _, _ in headingFocus = true }
        .onDisappear {
            // Swiped away or skipped: once, say where the guide is found again.
            guard !pushed, !finished, !UserDefaults.standard.bool(forKey: "setupLaterNoted") else { return }
            UserDefaults.standard.set(true, forKey: "setupLaterNoted")
            store.say(L("The setup guide is under Settings → Setup guide.", "Die Einrichtungshilfe findest du unter Einstellungen → Einrichtungshilfe."))
        }
    }

    private var page: some View {
        Form {
            if finished {
                summary
            } else {
                Section {
                    // The step's name, not only its number: VoiceOver lands here at every step.
                    Text(stepText + ": " + step.title)
                        .font(.headline).accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($headingFocus)
                    ProgressView(value: Double(step.rawValue), total: Double(SetupStep.count))
                        .accessibilityLabel(L("Progress", "Fortschritt")).accessibilityValue(stepText)
                }
                switch step {
                case .connect, .test: test
                case .widgets: widgets
                case .notifications: notifications
                }
            }
        }
        // The main action at the bottom, in thumb reach.
        .safeAreaInset(edge: .bottom) { buttons }
        .navigationTitle(L("Getting started", "Erste Schritte"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // On the last step "Done" closes: no second way out.
            if !pushed && !finished && step.next != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Skip", "Überspringen")) { close() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .sheet(isPresented: $keys) { SettingsView(store: store) }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 12) {
            if !finished, step.rawValue >= 3, let back = step.previous {
                Button(L("Back", "Zurück")) { go(back) }.buttonStyle(.bordered)
            }
            if finished {
                prominent(Button(L("Done", "Fertig")) { close() })
            } else if step == .test && !tested {
                // The test matters: going on without one is the quieter choice.
                Button(L("Go on without a test", "Ohne Test weiter")) { advance() }.buttonStyle(.bordered).keyboardShortcut(.defaultAction)
            } else {
                prominent(Button(step.next == nil ? L("Finish", "Abschließen") : L("Next", "Weiter")) { advance() })
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }

    private func prominent(_ b: Button<Text>) -> some View {
        b.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).frame(maxWidth: .infinity)
    }

    private func go(_ s: SetupStep) {
        withAnimation(reduceMotion ? nil : .default) { stepRaw = s.rawValue }
    }

    private func advance() {
        if let n = step.next { go(n); return }
        withAnimation(reduceMotion ? nil : .default) { finished = true }
        Haptics.success()
        AccessibilityNotification.Announcement(L("All set", "Fertig eingerichtet")).post()
    }

    private func close() {
        stepRaw = SetupStep.test.rawValue
        dismiss()
    }

    // MARK: Test

    private var test: some View {
        Section {
            Label(L("Nothing is deployed: the test only reads.", "Es wird nichts deployt: der Test liest nur."), systemImage: "checkmark.shield")
                .font(.subheadline).foregroundStyle(.secondary)
            // Privacy in one card at the first start (J766); the text is kept in DataInventory.
            Label(DataInventory.shortInfo, systemImage: "lock.iphone")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button { testRun += 1 } label: {
                HStack {
                    Text(tested ? L("Test again", "Erneut testen") : L("Test the connection", "Verbindung testen"))
                    if testing { Spacer(); ProgressView().accessibilityLabel(L("Testing", "Wird getestet")) }
                }
            }
            .disabled(testing)
            if tested && !testing { result }
        } header: { Text(L("Connection", "Verbindung")) } footer: {
            Text(L("If keys from the Mac are missing: Passwords (iCloud Keychain) must be on for this Apple ID on both devices.",
                   "Fehlen Schlüssel vom Mac: Auf beiden Geräten müssen Passwörter (iCloud-Schlüsselbund) für diese Apple-ID eingeschaltet sein."))
        }
        // Starts by itself when the step shows, and stops when the guide closes.
        .task(id: testRun) { await runTest() }
    }

    @ViewBuilder private var result: some View {
        if store.offline {
            Label(L("No connection. Test again later; you can go on now.", "Keine Verbindung. Später erneut testen; du kannst jetzt weitermachen."), systemImage: "wifi.slash")
                .foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
        } else if store.errors.isEmpty && !store.keyRefused {
            if store.projects.isEmpty {
                // The most common setup mistake: a key for the wrong team.
                Label(L("No projects found. Check the team id?", "Keine Projekte gefunden – Team-ID prüfen?"), systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(Color.warningText)
                fix
            } else {
                Label(plural(store.projects.count, ("project read", "Projekt gelesen"), ("projects read", "Projekte gelesen")), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.successText)
                if let split = perHost { Text(split).font(.footnote).foregroundStyle(.secondary) }
            }
        } else {
            ForEach(Array(store.errors.enumerated()), id: \.offset) {
                Label($0.element, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.keyRefused && store.errors.isEmpty {
                Label(L("A key was refused.", "Ein Schlüssel wurde abgelehnt."), systemImage: "key.slash").foregroundStyle(Color.errorText)
            }
            fix
        }
    }

    private var fix: some View {
        Button { if pushed { dismiss() } else { keys = true } } label: { Label(L("Fix it in Settings …", "In den Einstellungen beheben …"), systemImage: "key") }
    }

    /// "Vercel 8 · Render 4": whether both accounts answer.
    private var perHost: String? {
        let parts = ProviderKind.allCases.compactMap { p -> String? in
            let n = store.projects.filter { $0.provider == p }.count
            return n > 0 ? "\(p.rawValue) \(n)" : nil
        }
        return parts.count > 1 ? parts.joined(separator: " · ") : nil
    }

    private var outcome: String {
        if store.offline { return L("No connection", "Keine Verbindung") }
        if !store.errors.isEmpty { return plural(store.errors.count, ("problem", "Problem"), ("problems", "Probleme")) }
        if store.keyRefused { return L("A key was refused", "Ein Schlüssel wurde abgelehnt") }
        if store.projects.isEmpty { return L("No projects found", "Keine Projekte gefunden") }
        return plural(store.projects.count, ("project read", "Projekt gelesen"), ("projects read", "Projekte gelesen"))
    }

    private func runTest() async {
        if testRun == 0 && tested { return }    // back from a later step: no second test by itself
        testing = true
        await store.reload()
        testing = false
        guard !Task.isCancelled else { return }
        tested = true
        AccessibilityNotification.Announcement(outcome).post()
    }

    // MARK: Widgets

    private var widgets: some View {
        Section {
            if hasWidget {
                Label(L("A widget is already there", "Widget ist schon da"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
            }
            HStack {
                Spacer()
                Image(systemName: pad ? "apps.ipad" : "apps.iphone.badge.plus")
                    .font(.system(size: 44)).foregroundStyle(Color.activeText)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                Spacer()
            }
            .accessibilityHidden(true)
            widgetStep(1, pad ? L("On the Home Screen or in Today View, touch and hold an empty spot until the apps jiggle.",
                                  "Halte auf dem Home-Bildschirm oder in der Heute-Ansicht eine freie Stelle gedrückt, bis die Apps wackeln.")
                              : L("Touch and hold an empty spot on the Home Screen until the apps jiggle.", "Halte eine freie Stelle auf dem Home-Bildschirm gedrückt, bis die Apps wackeln."))
            widgetStep(2, L("Tap \"Edit\", then \"Add Widget\".", "Tippe auf „Bearbeiten“, dann „Widget hinzufügen“."))
            widgetStep(3, L("Search for \"Deploy Center\" and pick a kind and size.", "Suche „Deploy Center“ und wähle Art und Größe."))
            widgetStep(4, L("Lock Screen: touch and hold → Customize → Lock Screen.", "Sperrbildschirm: gedrückt halten → Anpassen → Sperrbildschirm."))
        } header: { Text(L("Add a widget", "Widget hinzufügen")) } footer: {
            Text(L("Widgets show what the app last read: open the app once after adding one; they then update themselves as often as iOS allows.",
                   "Widgets zeigen, was die App zuletzt gelesen hat: die App nach dem Hinzufügen einmal öffnen; danach aktualisieren sie sich selbst, so oft iOS es erlaubt."))
        }
        .task { hasWidget = await WidgetCheck.any() }
    }

    private func widgetStep(_ n: Int, _ text: String) -> some View {
        Label(text, systemImage: "\(n).circle")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Step \(n): \(text)", "Schritt \(n): \(text)"))
    }

    // MARK: Notifications and the lock

    @ViewBuilder private var notifications: some View {
        Section {
            Toggle(L("Lock the app", "App sperren"), isOn: Binding(get: { lockOnOpen }, set: { on in
                if on { lockOnOpen = true; lockChanged(); return }
                // Switching the lock off asks first, as in Settings.
                Task { if await store.authenticate(L("Turn off the lock", "Sperre ausschalten")) { lockOnOpen = false; lockChanged() } }
            }))
        } header: { Text(L("Optional: lock the app", "Optional: App sperren")) } footer: {
            Text(L("Asks for Face ID or the device code when the app opens. Also in Settings → Protection.",
                   "Fragt beim Öffnen nach Face ID oder dem Gerätecode. Auch unter Einstellungen → Schutz."))
        }
        Section {
            if notify && allowed {
                Label(L("Notifications are on", "Mitteilungen sind an"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
                Toggle(L("Failures only", "Nur Fehler melden"), isOn: $failuresOnly)
                Toggle(L("Morning summary", "Morgenbericht"), isOn: $summaryOn)
            } else {
                Button { Task { await ask() } } label: {
                    HStack {
                        Text(L("Turn on notifications …", "Mitteilungen einschalten …"))
                        if asking { Spacer(); ProgressView().accessibilityLabel(L("Waiting for iOS", "Wartet auf iOS")) }
                    }
                }
                .disabled(asking)
            }
            if denied {
                Text(L("Notifications are off for Deploy Center in the iOS Settings. Turn them on in Settings → Notifications → Deploy Center.", "Mitteilungen sind für Deploy Center in den iOS-Einstellungen aus. Einschalten unter Einstellungen → Mitteilungen → Deploy Center."))
                    .foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
                Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) {
                    if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                }
            }
        } header: { Text(L("Notifications", "Mitteilungen")) } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Tells you when something waits or fails. Checked only when iOS allows it, so a note can come late. Low Power Mode or a turned-off Background App Refresh stops the checks.",
                       "Meldet, wenn etwas wartet oder fehlschlägt. Geprüft nur, wenn iOS es erlaubt, ein Hinweis kann also spät kommen. Stromsparmodus und ausgeschaltete Hintergrundaktualisierung verhindern die Prüfung."))
                Text(L("Find this guide later under Settings → Setup guide.", "Findest du später unter Einstellungen → Einrichtungshilfe."))
            }
        }
        // The app's switch alone says too little: iOS may have taken the permission back.
        .task { await readPermission() }
        .onChange(of: summaryOn) { _, _ in Task { await MorningSummaryNote.schedule(store.projects, demo: store.demo) } }
        .onChange(of: notify) { _, on in if on { Haptics.success() } }
    }

    private func lockChanged() {
        Spotlight.index(store.projects, demo: store.demo); QuickActions.update(store.projects)
        store.writeSnapshot()
    }

    private func readPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        allowed = status == .authorized || status == .provisional || status == .ephemeral
        denied = status == .denied
    }

    private func ask() async {
        asking = true
        defer { asking = false }
        if await Background.requestPermission() {
            notify = true; allowed = true; denied = false
            Background.schedule()
            // The same as switching notifications on in Settings: the summaries are planned too.
            await MorningSummaryNote.schedule(store.projects, demo: store.demo)
            await EveningSummaryNote.schedule(store.projects, demo: store.demo)
            AccessibilityNotification.Announcement(L("Notifications are on", "Mitteilungen sind an")).post()
        } else {
            denied = true
        }
    }

    // MARK: The end

    private var summary: some View {
        Section {
            Label(L("All set", "Fertig eingerichtet"), systemImage: "checkmark.seal.fill")
                .font(.title3.weight(.semibold)).foregroundStyle(Color.successText).accessibilityAddTraits(.isHeader)
            Label(plural(store.projects.count, ("project", "Projekt"), ("projects", "Projekte")), systemImage: "square.stack.3d.up")
            Label(hasWidget ? L("Widget added", "Widget hinzugefügt") : L("No widget yet", "Noch kein Widget"), systemImage: "square.grid.2x2")
            Label(notify && allowed ? L("Notifications on", "Mitteilungen an") : L("Notifications off", "Mitteilungen aus"), systemImage: notify && allowed ? "bell" : "bell.slash")
            if lockOnOpen { Label(L("The app is locked", "Die App ist gesperrt"), systemImage: "faceid") }
        } footer: {
            Text(L("Find this guide later under Settings → Setup guide.", "Findest du später unter Einstellungen → Einrichtungshilfe."))
        }
        .task { hasWidget = await WidgetCheck.any() }
    }
}
