// Deploy Center — the guided first start (FEA-106), after docs/SAFE-START.md: two questions (hosts,
// Claude; FirstStartPlan.swift), look first, see what turning auto-deploy off would save (the simulator, a dry run), then turn it off for one
// project only, after a confirmation. Shown once; Settings → Help opens it again.

import SwiftUI

enum FirstStart {
    static let key = "firstStartDone"
    /// Once, and only when there is something to turn off (a project that still builds on every push).
    /// Also with nothing connected yet: then the guide starts with "Connect platforms", autoOn or not.
    nonisolated static func due(done: Bool, autoOn: Int, nothingConnected: Bool = false) -> Bool { !done && (autoOn > 0 || nothingConnected) }

    /// The builds of the last 30 days that one deploy a day would have spared, over the projects that build on every
    /// push; nil when that is none. `savings` holds each such project's figure per month.
    nonisolated static func spared(_ savings: [Double]) -> Int? {
        let n = Int(savings.reduce(0, +).rounded())
        return n > 0 ? n : nil
    }
    /// The card's sentence. No project, team or repo name is in it, so it can be shared as it is.
    nonisolated static func sparedText(_ n: Int) -> String {
        n == 1 ? L("Last month, 1 build would not have had to run.", "Letzten Monat hätte 1 Build nicht laufen müssen.")
               : L("Last month, \(n) builds would not have had to run.", "Letzten Monat hätten \(n) Builds nicht laufen müssen.")
    }
    nonisolated static func shareText(_ n: Int) -> String {
        sparedText(n) + " " + L("(Estimate by Deploy Center: one deploy a day instead of one per push.)",
                                "(Schätzung von Deploy Center: ein Deploy am Tag statt einem je Push.)")
    }
}

struct FirstStartView: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FirstStart.key) private var done = false
    /// 0 = "Connect platforms", only when nothing is connected; else the guide starts at 1.
    @State private var step = 1
    @State private var started = false
    @State private var turnedOff: String?
    @State private var offFailed = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// The projects ticked in step 3 (`Store.key`).
    @State private var picks: Set<String> = []
    @State private var confirming = false
    /// The questions before step 0/1: until "Do you use Claude?" was answered once.
    @State private var asking = UserDefaults.standard.object(forKey: FirstStartPlan.claudeKey) == nil
    /// The answers; nil = untouched, so the detection (which may still be loading) shows.
    @State private var hostAnswer: Set<String>?
    @State private var claudeAnswer: Bool?
    @State private var applying = false
    @State private var applyError: String?

    private var found: Set<String> {
        guard let d = store.doctor else { return [] }
        return d.keysOk.union(Platform.allCases.filter { Connection.isConnected($0, d) }.map(\.cli))
    }
    private var hosts: Set<String> { hostAnswer ?? FirstStartPlan.prefill(found: found, enabled: Set(store.enabledProviders.map(\.id))) }
    private var usesClaude: Bool {
        claudeAnswer ?? (UserDefaults.standard.object(forKey: FirstStartPlan.claudeKey) as? Bool) ?? FirstStartPlan.claudeFound()
    }

    /// Switches on exactly the hosts that were ticked (only where that differs), then goes on. Deploys nothing.
    private func applyAnswers() {
        applying = true; applyError = nil
        let claude = usesClaude, picked = hosts
        Task {
            defer { applying = false }
            // An older script knows no `providers` command, and demo mode changes nothing of the real setup.
            if store.providersFromScript && !Demo.on {
                for c in FirstStartPlan.changes(all: store.providers.map { (id: $0.id, on: $0.enabled) }, picked: picked) {
                    if let why = await store.setProvider(c.id, on: c.on) { applyError = why; return }
                }
            }
            UserDefaults.standard.set(claude, forKey: FirstStartPlan.claudeKey)
            asking = false
            step = nothingConnected ? 0 : 1
        }
    }

    private var autoOn: [Item] { Platform.allCases.flatMap { store.autoOn($0) } }
    private var platformsOn: [Platform] { store.enabledProviders.compactMap(\.platform) }
    private var nothingConnected: Bool { Connection.nothingConnected(store.doctor, platformsOn) }
    /// An observer switches nothing on: no fourth step.
    private var steps: Int { store.observer ? 3 : 4 }
    private var picked: [Item] { autoOn.filter { picks.contains(Store.key($0)) } }
    private var pickedNames: String { picked.map { Demo.mask($0.name) }.joined(separator: ", ") }
    /// The builds Vercel counted for the ticked projects (the cost data's days); nil without data.
    private var pickedBuilds: Int? {
        guard let rows = store.costs?.projects, store.costs?.buildsComplete == true else { return nil }
        let names = Set(picked.filter { $0.platform == .vercel }.map(\.name))
        guard !names.isEmpty else { return nil }
        var n = 0
        for r in rows where names.contains(r.name) { guard let b = r.builds else { return nil }; n += b }
        return n
    }

    private func turnOffPicked() {
        let chosen = picked
        Task {
            var done: [String] = []
            var bad: [String] = []
            for i in chosen {
                if let why = await store.turnOffAutoDeploy(i) { bad.append(Demo.mask(i.name) + ": " + why) }
                else { done.append(Demo.mask(i.name)); picks.remove(Store.key(i)) }
            }
            var lines: [String] = []
            if !done.isEmpty { lines.append(L("Auto-deploy is off for \(done.joined(separator: ", ")).", "Auto-Deploy ist aus für \(done.joined(separator: ", ")).")) }
            if !bad.isEmpty { lines.append(L("Auto-deploy not turned off: ", "Auto-Deploy nicht ausgeschaltet: ") + bad.joined(separator: " · ")) }
            let msg = lines.joined(separator: "\n")
            turnedOff = msg; offFailed = !bad.isEmpty
            AccessibilityNotification.Announcement(msg).post()
        }
    }

    private func pickBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { picks.contains(key) }, set: { on in if on { picks.insert(key) } else { picks.remove(key) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Try it safely", "Sicher ausprobieren")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(asking ? L("Two questions", "Zwei Fragen") : step == 0 ? L("Connect platforms", "Plattformen verbinden") : L("Step \(step) of \(steps)", "Schritt \(step) von \(steps)")).foregroundStyle(.secondary)
            }.padding(16)
            Divider()
            if step == 4 && !asking {
                autopilot
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch asking ? -1 : step {
                        case -1: questions
                        case 0: connect
                        case 1: look
                        case 2: FirstSavingCard(); SimulatorView()
                        default: one
                        }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            HStack {
                Button(L("Skip", "Überspringen")) { finish() }
                Spacer()
                if !asking { Button(L("Back", "Zurück")) { if step > (nothingConnected ? 0 : 1) { step -= 1 } else { asking = true } } }
                if asking {
                    Button(L("Next", "Weiter")) { applyAnswers() }.keyboardShortcut(.defaultAction).disabled(applying || hosts.isEmpty)
                } else if step < steps { Button(L("Next", "Weiter")) { step += 1 }.keyboardShortcut(.defaultAction) }
                else { Button(L("Done", "Fertig")) { finish() }.keyboardShortcut(.defaultAction) }
            }.padding(12)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 480, idealHeight: 560)
        // Esc or the close button counts as seen too: the guide does not come back on its own.
        .onAppear { if !started { started = true; if nothingConnected { step = 0 } } }
        .task { _ = await store.refreshDoctor(timeout: 60) }
        .onDisappear { if !((asking || step == 0) && nothingConnected) { done = true } }   // closing the questions or the connect step keeps the rest of the guide for later
        .onChange(of: step) { _, n in
            AccessibilityNotification.Announcement(n == 0 ? L("Connect your platforms", "Verbinde deine Plattformen") : L("Step \(n) of \(steps)", "Schritt \(n) von \(steps)")).post()
        }
        .alert(L("Turn off auto-deploy?", "Auto-Deploy ausschalten?"), isPresented: $confirming) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            Button(L("Turn off", "Ausschalten")) { turnOffPicked() }
        } message: {
            Text(L("Only \(pickedNames). A push will no longer build what is named here; you deploy it from here. It can be turned on again any time.",
                   "Nur \(pickedNames). Ein Push baut das Genannte nicht mehr; du deployst es von hier. Es lässt sich jederzeit wieder einschalten."))
        }
    }

    @ViewBuilder private var questions: some View {
        Text(L("Which hosts do you use?", "Welche Anbieter nutzt du?")).font(.headline).accessibilityAddTraits(.isHeader)
        ForEach(store.providers) { p in
            Toggle(p.label + (found.contains(p.id) ? L(" (found on this Mac)", " (auf diesem Mac gefunden)") : ""), isOn: Binding(
                get: { hosts.contains(p.id) },
                set: { on in var h = hosts; if on { h.insert(p.id) } else { h.remove(p.id) }; hostAnswer = h }))
        }
        Text(L("Do you use Claude?", "Nutzt du Claude?")).font(.headline).accessibilityAddTraits(.isHeader)
        Picker(L("Do you use Claude?", "Nutzt du Claude?"), selection: Binding(get: { usesClaude }, set: { claudeAnswer = $0 })) {
            Text(L("Yes", "Ja")).tag(true)
            Text(L("No", "Nein")).tag(false)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 200)
        Text(L("Your three steps", "Deine drei Schritte")).font(.headline).accessibilityAddTraits(.isHeader)
        PersonalSteps(store: store, hosts: hosts, claude: usesClaude)
        Text(L("Next shows only the ticked hosts (change it any time in Settings). Nothing is deployed.",
               "Weiter zeigt nur die angehakten Anbieter (jederzeit in den Einstellungen änderbar). Es wird nichts deployt."))
            .font(.caption).foregroundStyle(.secondary)
        if let applyError { ErrorText(applyError) }
    }

    @ViewBuilder private var connect: some View {
        Text(L("Connect your platforms", "Verbinde deine Plattformen")).font(.headline).accessibilityAddTraits(.isHeader)
        Text(ConnectNotes.readOnly)
        if nothingConnected {
            ForEach(platformsOn) { p in
                Label(L("\(p.rawValue) is not connected yet.", "\(p.rawValue) ist noch nicht verbunden."), systemImage: "link.circle").foregroundStyle(Color.warningText)
            }
            // Each opens that platform's setup screen. Only dismiss(), not finish(): the guide comes back once connected.
            HStack(spacing: 10) {
                ForEach(platformsOn) { p in
                    Button(L("Connect \(p.rawValue)", "\(p.rawValue) verbinden")) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { PaletteCenter.shared.ask("connect-" + p.cli) }
                    }
                }
            }
        } else {
            Label(L("Connected.", "Verbunden."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        }
        Text(ConnectNotes.whatHappens).font(.caption).foregroundStyle(.secondary)
        Button(L("Try with sample projects first", "Erst mit Beispielprojekten ausprobieren")) { openWindow(id: "sample") }.buttonStyle(.link)
    }

    @ViewBuilder private var look: some View {
        Text(L("1. Only look", "1. Nur ansehen")).font(.headline).accessibilityAddTraits(.isHeader)
        Text(L("Opening the app changes nothing on Vercel, Render or GitHub. Nothing changes until you press a button and confirm.",
               "Die App zu öffnen ändert nichts bei Vercel, Render oder GitHub. Es ändert sich erst etwas, wenn du einen Knopf drückst und bestätigst."))
        Text(autoOn.count == 1 ? L("1 project still builds on every push.", "1 Projekt baut noch bei jedem Push.")
                                : L("\(autoOn.count) projects still build on every push.", "\(autoOn.count) Projekte bauen noch bei jedem Push."))
        let bad = Health.checks(store.doctor, budget: store.githubBudget, on: Set(store.enabledProviders.map(\.id))).filter { !$0.ok }
        if bad.isEmpty {
            Label(L("Everything needed is connected.", "Alles Nötige ist verbunden."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        } else {
            ForEach(bad) { c in
                Label(c.text + (c.fix.map { " → " + $0 } ?? ""), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
            }
        }
        Text(L("Next: a dry run of what turning auto-deploy off would save. It asks GitHub about each project's recent pushes, so it can take a minute and uses part of your hourly GitHub requests.",
               "Als Nächstes: ein Trockenlauf, was das Abschalten von Auto-Deploy sparen würde. Er fragt GitHub nach den letzten Pushes jedes Projekts, kann also eine Minute dauern und verbraucht einen Teil deiner stündlichen GitHub-Anfragen."))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var one: some View {
        Text(L("3. One project first", "3. Erst ein Projekt")).font(.headline).accessibilityAddTraits(.isHeader)
        Text(L("Tick one or a few that can afford to wait a little. Auto-deploy goes off for them alone; the rest stays as it is.",
               "Hake eins oder ein paar an, die ruhig etwas warten dürfen. Auto-Deploy geht nur dort aus; der Rest bleibt, wie er ist."))
        if let turnedOff {
            Label(turnedOff, systemImage: offFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(offFailed ? Color.warningText : Color.successText)
            // Switched back on somewhere else, it builds again: the guard is what notices (off until set up).
            Text(L("The auto-deploy guard can keep it off: it looks every 30 minutes and turns it off again. It runs only once you switch it on.",
                   "Der Auto-Deploy-Wächter kann es aus halten: Er sieht alle 30 Minuten nach und schaltet wieder ab. Er läuft erst, wenn du ihn einschaltest."))
                .font(.caption).foregroundStyle(.secondary)
            Button(L("Set up the guard …", "Wächter einrichten …")) { finish(); SettingsNav.prepare(.deploy, anchor: "guard"); openSettings() }.buttonStyle(.link)
        }
        if autoOn.isEmpty {
            Label(L("No project builds on every push any more.", "Kein Projekt baut mehr bei jedem Push."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(autoOn, id: \.id) { i in
                    Toggle(Demo.mask(i.name) + " (\(i.platform.rawValue))", isOn: pickBinding(Store.key(i)))
                }
            }
            if let n = pickedBuilds {
                Text(L("Vercel counted \(n) builds for the ticked ones in its recent cost data. Pushes to them will not start these any more.",
                       "Vercel zählt in den letzten Kostendaten \(n) Builds für die angehakten. Pushes starten solche dort nicht mehr."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Turn off auto-deploy for the ticked …", "Auto-Deploy für die angehakten ausschalten …")) { confirming = true }
                .disabled(picked.isEmpty || store.observer)
        }
        Text(L("Later: the auto-deploy notice in the main window does all of a platform at once (unfold the notices if it is hidden).",
               "Später: Der Auto-Deploy-Hinweis im Hauptfenster macht eine ganze Plattform auf einmal (ggf. die Hinweise aufklappen)."))
            .font(.caption).foregroundStyle(.secondary)
    }

    /// The second part: what runs by itself. The same switches and questions as in Settings; all optional.
    private var autopilot: some View {
        Form {
            Section {
                Text(L("Set up the autopilot", "Autopilot einrichten")).font(.headline).accessibilityAddTraits(.isHeader)
                Text(usesClaude
                     ? L("Optional. Speed mode, autofix and the morning report: each is off until you switch it on, and can be switched off in Settings.",
                         "Freiwillig. Speed-Modus, Autofix und Morgenbericht: jedes ist aus, bis du es einschaltest, und in den Einstellungen wieder abschaltbar.")
                     : L("Optional. The auto-deploy guard and the morning report: each is off until you switch it on, and can be switched off in Settings.",
                         "Freiwillig. Auto-Deploy-Wächter und Morgenbericht: jedes ist aus, bis du es einschaltest, und in den Einstellungen wieder abschaltbar."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            BackgroundJobsSettings(only: usesClaude ? ["speed", "autofix", "morning"] : ["guard", "morning"])
            Section {
                Text(L("There are more: scheduled deploys, the pull request merger, the auto-deploy guard, reports and watchers. All are off until you turn them on, except opus-saver.",
                       "Es gibt mehr: geplante Deploys, das Mergen von Pull Requests, den Auto-Deploy-Wächter, Berichte und Wächter. Alle sind aus, bis du sie einschaltest, außer opus-saver."))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L("Show all background jobs …", "Alle Hintergrund-Jobs zeigen …")) {
                    finish(); SettingsNav.prepare(.deploy, anchor: "jobs"); openSettings()
                }.buttonStyle(.link)
            }
        }.formStyle(.grouped)
    }

    private func finish() {
        if !done { UserDefaults.standard.set(Date(), forKey: Tips.firstDayKey) }
        done = true; dismiss()
    }
}

/// After the first scan (the simulator above all, 30 days): what one deploy a day would have spared, to copy or share.
/// `deploys savings-card --last-month` is the same card in the terminal, also as a picture.
private struct FirstSavingCard: View {
    @ObservedObject private var model = SavingsModel.shared
    @State private var copied = false

    var body: some View {
        if let s = model.simulation, Int(s.days) == 30, let n = FirstStart.spared(s.projects.filter(\.auto).compactMap(\.savingMonth.builds)) {
            VStack(alignment: .leading, spacing: 8) {
                Text(FirstStart.sparedText(n)).font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(L("An estimate. The text to share holds no project names.", "Eine Schätzung. Der Text zum Teilen enthält keine Projektnamen."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(copied ? L("Copied ✓", "Kopiert ✓") : L("Copy", "Kopieren")) { Pasteboard.copy(FirstStart.shareText(n)); copied = true }
                    ShareLink(item: FirstStart.shareText(n)) { Text(L("Share …", "Teilen …")) }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.successText.opacity(0.12)))
        }
    }
}
