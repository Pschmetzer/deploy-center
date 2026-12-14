// Deploy Center — the guided first start (FEA-106), after docs/SAFE-START.md: look first, see
// what turning auto-deploy off would save (the simulator, a dry run), then turn it off for one
// project only, after a confirmation. Shown once; Settings → Help opens it again.

import SwiftUI

enum FirstStart {
    static let key = "firstStartDone"
    /// Once, and only when there is something to turn off (a project that still builds on every push).
    /// Also with nothing connected yet: then the guide starts with "Connect platforms", autoOn or not.
    nonisolated static func due(done: Bool, autoOn: Int, nothingConnected: Bool = false) -> Bool { !done && (autoOn > 0 || nothingConnected) }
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
    @State private var pick: String?
    @State private var confirming = false

    private var autoOn: [Item] { Platform.allCases.flatMap { store.autoOn($0) } }
    private var platformsOn: [Platform] { store.enabledProviders.compactMap(\.platform) }
    private var nothingConnected: Bool { Connection.nothingConnected(store.doctor, platformsOn) }
    /// An observer switches nothing on: no fourth step.
    private var steps: Int { store.observer ? 3 : 4 }
    private var picked: Item? { autoOn.first { Store.key($0) == pick } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Try it safely", "Sicher ausprobieren")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(step == 0 ? L("Connect platforms", "Plattformen verbinden") : L("Step \(step) of \(steps)", "Schritt \(step) von \(steps)")).foregroundStyle(.secondary)
            }.padding(16)
            Divider()
            if step == 4 {
                autopilot
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch step {
                        case 0: connect
                        case 1: look
                        case 2: SimulatorView()
                        default: one
                        }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            HStack {
                Button(L("Skip", "Überspringen")) { finish() }
                Spacer()
                if step > (nothingConnected ? 0 : 1) { Button(L("Back", "Zurück")) { step -= 1 } }
                if step < steps { Button(L("Next", "Weiter")) { step += 1 }.keyboardShortcut(.defaultAction) }
                else { Button(L("Done", "Fertig")) { finish() }.keyboardShortcut(.defaultAction) }
            }.padding(12)
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 480, idealHeight: 560)
        // Esc or the close button counts as seen too: the guide does not come back on its own.
        .onAppear { if !started { started = true; if nothingConnected { step = 0 } } }
        .onDisappear { if !(step == 0 && nothingConnected) { done = true } }   // closing the connect-only step keeps the rest of the guide for later
        .onChange(of: step) { _, n in
            AccessibilityNotification.Announcement(n == 0 ? L("Connect your platforms", "Verbinde deine Plattformen") : L("Step \(n) of \(steps)", "Schritt \(n) von \(steps)")).post()
        }
        .alert(L("Turn off auto-deploy?", "Auto-Deploy ausschalten?"), isPresented: $confirming) {
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            Button(L("Turn off", "Ausschalten")) {
                if let i = picked {
                    Task {
                        let failed = await store.turnOffAutoDeploy(i)
                        let msg = failed.map { L("Auto-deploy not turned off: ", "Auto-Deploy nicht ausgeschaltet: ") + $0 }
                            ?? L("Auto-deploy is off for \(Demo.mask(i.name)).", "Auto-Deploy ist aus für \(Demo.mask(i.name)).")
                        turnedOff = msg; offFailed = failed != nil; if failed == nil { pick = nil }
                        AccessibilityNotification.Announcement(msg).post()
                    }
                }
            }
        } message: {
            Text(L("Only \(Demo.mask(picked?.name ?? "")). A push will no longer build it; you deploy it from here. It can be turned on again any time.",
                   "Nur \(Demo.mask(picked?.name ?? "")). Ein Push baut es nicht mehr; du deployst es von hier. Es lässt sich jederzeit wieder einschalten."))
        }
    }

    @ViewBuilder private var connect: some View {
        Text(L("Connect your platforms", "Verbinde deine Plattformen")).font(.headline)
        Text(ConnectNotes.readOnly)
        if nothingConnected {
            ForEach(platformsOn) { p in
                Label(L("\(p.rawValue) is not connected yet.", "\(p.rawValue) ist noch nicht verbunden."), systemImage: "link.circle").foregroundStyle(Color.warningText)
            }
            // Closes the guide and opens the setup screen of the first platform that is not connected.
            Button(L("Connect \(platformsOn.map(\.rawValue).joined(separator: "/"))", "\(platformsOn.map(\.rawValue).joined(separator: "/")) verbinden")) {
                finish()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { PaletteCenter.shared.ask("connect") }
            }
        } else {
            Label(L("Connected.", "Verbunden."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
        }
        Text(ConnectNotes.whatHappens).font(.caption).foregroundStyle(.secondary)
        Button(L("Try with sample projects first", "Erst mit Beispielprojekten ausprobieren")) { openWindow(id: "sample") }.buttonStyle(.link)
    }

    @ViewBuilder private var look: some View {
        Text(L("1. Only look", "1. Nur ansehen")).font(.headline)
        Text(L("Opening the app changes nothing on Vercel, Render or GitHub. Nothing changes until you press a button and confirm.",
               "Die App zu öffnen ändert nichts bei Vercel, Render oder GitHub. Es ändert sich erst etwas, wenn du einen Knopf drückst und bestätigst."))
        Text(autoOn.count == 1 ? L("1 project still builds on every push.", "1 Projekt baut noch bei jedem Push.")
                                : L("\(autoOn.count) projects still build on every push.", "\(autoOn.count) Projekte bauen noch bei jedem Push."))
        let bad = Health.checks(store.doctor, budget: store.githubBudget, on: Set(store.enabledProviders.map(\.id))).filter { !$0.ok }
        if bad.isEmpty {
            Label(L("Everything needed is connected.", "Alles Nötige ist verbunden."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
        } else {
            ForEach(bad) { c in
                Label(c.text + (c.fix.map { " → " + $0 } ?? ""), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
            }
        }
        Text(L("Next: a dry run of what turning auto-deploy off would save.", "Als Nächstes: ein Trockenlauf, was das Abschalten von Auto-Deploy sparen würde."))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var one: some View {
        Text(L("3. One project first", "3. Erst ein Projekt")).font(.headline)
        Text(L("Pick one you can afford to have wait a little. Auto-deploy goes off for it alone; the rest stays as it is.",
               "Nimm eins, das ruhig etwas warten darf. Auto-Deploy geht nur dort aus; der Rest bleibt, wie er ist."))
        if let turnedOff {
            Label(turnedOff, systemImage: offFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(offFailed ? Color.warningText : Color.good)
        }
        if autoOn.isEmpty {
            Label(L("No project builds on every push any more.", "Kein Projekt baut mehr bei jedem Push."), systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
        } else {
            Picker(L("Project", "Projekt"), selection: $pick) {
                Text(L("Choose …", "Wählen …")).tag(String?.none)
                ForEach(autoOn, id: \.id) { i in Text(Demo.mask(i.name) + " (\(i.platform.rawValue))").tag(Optional(Store.key(i))) }
            }
            Button(L("Turn off auto-deploy for it …", "Auto-Deploy dafür ausschalten …")) { confirming = true }
                .disabled(picked == nil || store.observer)
        }
        Text(L("Later: the auto-deploy notice in the main window does all of a platform at once (unfold the notices if it is hidden).",
               "Später: Der Auto-Deploy-Hinweis im Hauptfenster macht eine ganze Plattform auf einmal (ggf. die Hinweise aufklappen)."))
            .font(.caption).foregroundStyle(.secondary)
    }

    /// The second part: what runs by itself. The same switches and questions as in Settings; all optional.
    private var autopilot: some View {
        Form {
            Section {
                Text(L("Set up the autopilot", "Autopilot einrichten")).font(.headline)
                Text(L("Optional. Speed mode, autofix and the morning report: each is off until you switch it on, and can be switched off in Settings.",
                       "Freiwillig. Speed-Modus, Autofix und Morgenbericht: jedes ist aus, bis du es einschaltest, und in den Einstellungen wieder abschaltbar."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            BackgroundJobsSettings(only: ["speed", "autofix", "morning"])
        }.formStyle(.grouped)
    }

    private func finish() { done = true; dismiss() }
}
