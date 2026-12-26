// Deploy Center — Settings > Help > "Setting up": the first-run checklist of `deploys setup --json` (lib/x-setup.sh).
// Each step says whether it is done and, if not, the one command for it (with a copy button). Reads only: nothing is
// turned on or off from here; the steps that cost nothing to change (the guard, auto-deploy) have their own switches
// elsewhere in the app.

import SwiftUI

struct SetupReport: Decodable, Equatable {
    struct Step: Decodable, Equatable, Identifiable {
        let id: String
        let state: String       // done, todo, optional, unknown
        let title: String
        let says: String
        let next: String?
        var detail: String? = nil
    }
    let done: Int
    let todo: Int
    let next: String?
    let steps: [Step]

    static func parse(_ data: Data) -> SetupReport? { try? JSONDecoder().decode(SetupReport.self, from: data) }

    /// The symbol of a step's state. Pure.
    static func symbol(_ state: String) -> String {
        switch state {
        case "done": return "checkmark.circle.fill"
        case "todo": return "xmark.circle"
        case "optional": return "circle.dashed"
        default: return "questionmark.circle"
        }
    }

    /// The step's title in the app's language (the script answers in English). Pure.
    static func title(_ id: String, fallback: String) -> String {
        switch id {
        case "tools": return L("Tools", "Werkzeuge")
        case "platform": return L("A platform", "Eine Plattform")
        case "autodeploy": return L("Auto-deploy off", "Auto-Deploy aus")
        case "guard": return L("The guard", "Der Wächter")
        case "first-deploy": return L("A deploy by hand", "Ein Deploy von Hand")
        case "window": return L("A deploy window", "Ein Deploy-Fenster")
        case "schedule": return L("A daily deploy", "Ein täglicher Deploy")
        default: return fallback
        }
    }

    /// What a step says, in the app's language (the script's English text for anything unknown). Pure.
    static func says(_ s: Step) -> String {
        let d = s.detail ?? ""
        switch (s.id, s.state) {
        case ("tools", "done"): return L("jq and the GitHub CLI are there and logged in", "jq und die GitHub CLI sind da und angemeldet")
        case ("tools", "todo") where d == "jq": return L("jq is missing (everything needs it)", "jq fehlt (alles braucht es)")
        case ("tools", "todo") where d == "gh": return L("The GitHub CLI is missing: without it nothing knows what waits", "Die GitHub CLI fehlt: ohne sie weiß nichts, was wartet")
        case ("tools", "todo") where d == "gh-login": return L("gh is not logged in: without it nothing knows what waits", "gh ist nicht angemeldet: ohne das weiß nichts, was wartet")
        case ("platform", "done"): return L("Connected: \(d)", "Verbunden: \(d)")
        case ("platform", "todo"): return L("No platform is connected yet: log in to Vercel, or see deploys render set-key and deploys providers",
                                               "Noch keine Plattform verbunden: bei Vercel anmelden, oder siehe deploys render set-key und deploys providers")
        case ("autodeploy", "done"): return L("No project builds on every push any more", "Kein Projekt baut mehr bei jedem Push")
        case ("autodeploy", "todo"): return L("\(d) project(s) still build on every push", "\(d) Projekt(e) bauen noch bei jedem Push")
        case ("autodeploy", "unknown") where d == "no-platform": return L("Connect a platform first", "Erst eine Plattform verbinden")
        case ("autodeploy", "unknown") where d == "offline": return L("Not asked", "Nicht gefragt")
        case ("autodeploy", "unknown"): return L("The platforms could not be asked", "Die Plattformen ließen sich nicht fragen")
        case ("guard", "done"): return L("Turns auto-deploy off again every 30 minutes where someone turned it on", "Schaltet Auto-Deploy alle 30 Minuten wieder aus, wo es jemand eingeschaltet hat")
        case ("guard", "todo"): return L("Off: a teammate or a dashboard click can turn auto-deploy on again unnoticed", "Aus: ein Teammitglied oder ein Klick im Dashboard kann Auto-Deploy unbemerkt wieder einschalten")
        case ("first-deploy", "done"): return L("The history has deploys from here", "Der Verlauf hat Deploys von hier")
        case ("first-deploy", "todo"): return L("Nothing was deployed from here yet: see what waits, then deploy it (the command only shows the list; add --yes to start it)",
                                                  "Von hier wurde noch nichts deployt: ansehen, was wartet, dann deployen (der Befehl zeigt nur die Liste; mit --yes startet er)")
        case ("window", "done"): return L("window.json says when deploys are closed", "window.json sagt, wann Deploys gesperrt sind")
        case ("window", _): return L("Up to you: close deploys at times nobody watches (Friday afternoon, the night)", "Dir überlassen: Deploys sperren, wenn niemand hinschaut (Freitagnachmittag, nachts)")
        case ("schedule", "done"): return L("deploy-changed runs by itself on your schedule", "deploy-changed läuft von selbst nach deinem Plan")
        case ("schedule", _): return L("Up to you: deploy what changed once a day without a click (off by default)", "Dir überlassen: einmal am Tag ohne Klick deployen, was sich geändert hat (ab Werk aus)")
        default: return s.says
        }
    }

    static let unreadable = L("The result of deploys setup could not be read. Run deploys setup in the terminal.",
                              "Das Ergebnis von deploys setup ist nicht lesbar. Führe deploys setup im Terminal aus.")
    /// The message under the button when the check fails: the reason and the command to try by hand. Pure.
    static func failureText(_ reason: String) -> String {
        L("The setup check failed: \(reason). Try deploys setup in the terminal.",
          "Die Einrichtungsprüfung ist fehlgeschlagen: \(reason). Versuche deploys setup im Terminal.")
    }
    /// True when the failure is a missing jq, which the script needs for every line. Pure.
    static func jqMissing(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("jq") && (m.contains("not found") || m.contains("missing") || m.contains("fehlt") || m.contains("no such file"))
    }

    /// The line under the section. Pure.
    var summary: String {
        todo == 0 ? L("Everything needed is set up. Dashed circles are up to you.", "Alles Nötige ist eingerichtet. Gestrichelte Kreise sind dir überlassen.")
                  : L("\(done) of \(steps.count) done, \(todo) to do.", "\(done) von \(steps.count) erledigt, \(todo) offen.")
    }
}

/// The three steps that follow from the first start's answers, ticked from what is detected. Reads only.
struct PersonalSteps: View {
    @ObservedObject var store: Store
    let hosts: Set<String>
    let claude: Bool
    @State private var guardOn = false

    private var list: [FirstStartPlan.Step] {
        let d = store.doctor
        let mine = store.providers.filter { hosts.contains($0.id) }.map { p in
            (label: p.label, connected: d.map { d in p.platform.map { Connection.isConnected($0, d) } ?? d.keysOk.contains(p.id) } ?? false)
        }
        let loaded = !store.allItems.isEmpty
        return FirstStartPlan.steps(hosts: mine, autoOn: loaded ? Platform.allCases.reduce(0) { $0 + store.autoOn($1).count } : nil,
                                    claude: claude, autofixOn: store.autofix?.scheduled == true, guardOn: guardOn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(list.enumerated()), id: \.element.id) { n, s in
                Label("\(n + 1). \(s.title)", systemImage: s.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(s.done ? Color.successText : Color.primary)
                    .accessibilityValue(s.done ? L("Done", "Erledigt") : L("Open", "Offen"))
            }
        }
        .task { guardOn = (try? await Tool.json(["guard", "status", "--json"], as: GuardStatus.self, timeout: 20))?.enabled ?? false }
    }
}

/// Settings > Help: the personal steps, once the two questions were answered.
struct PersonalStepsSection: View {
    @ObservedObject var store: Store
    @AppStorage(FirstStartPlan.claudeKey) private var claude = false

    var body: some View {
        if UserDefaults.standard.object(forKey: FirstStartPlan.claudeKey) != nil {
            Section(L("Your three steps", "Deine drei Schritte")) {
                PersonalSteps(store: store, hosts: Set(store.enabledProviders.map(\.id)), claude: claude)
            }
        }
    }
}

struct SetupChecklistSection: View {
    @State private var report: SetupReport?
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        Section {
            if let r = report {
                ForEach(r.steps) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(SetupReport.title(s.id, fallback: s.title), systemImage: SetupReport.symbol(s.state))
                            .foregroundStyle(s.state == "done" ? Color.successText : s.state == "todo" ? Color.orange : Color.secondary)
                        Text(SetupReport.says(s)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if s.state != "done", let n = s.next {
                            HStack(spacing: 6) {
                                Text(n).font(.caption.monospaced()).textSelection(.enabled)
                                CopyButton(title: L("Copy", "Kopieren")) { n }
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                }
                Text(r.summary).font(.caption).foregroundStyle(.secondary)
            } else if loading {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            if let f = failure {
                VStack(alignment: .leading, spacing: 4) {
                    ErrorText(f)
                    if SetupReport.jqMissing(f) {
                        HStack(spacing: 6) {
                            Text(verbatim: "brew install jq").font(.caption.monospaced()).textSelection(.enabled)
                            CopyButton(title: L("Copy", "Kopieren")) { "brew install jq" }
                        }
                    }
                    HStack(spacing: 6) {
                        Text(verbatim: "deploys setup").font(.caption.monospaced()).textSelection(.enabled)
                        CopyButton(title: L("Copy", "Kopieren")) { "deploys setup" }
                    }
                }
            }
            Button(report == nil ? L("Check the setup", "Einrichtung prüfen") : L("Check again", "Erneut prüfen")) { Task { await load() } }
                .disabled(loading)
        } header: {
            Text(L("Setting up", "Einrichtung"))
        } footer: {
            Text(L("The same list as deploys setup in the terminal. Asks the platforms once whether a project still builds on every push; changes nothing.",
                   "Dieselbe Liste wie deploys setup im Terminal. Fragt die Plattformen einmal, ob ein Projekt noch bei jedem Push baut; ändert nichts."))
        }
    }

    private func load() async {
        loading = true
        failure = nil
        defer { loading = false }
        do {
            let d = try await Tool.run(["setup", "--json"], timeout: 90)
            // An unreadable answer keeps the old list and says so.
            if let r = SetupReport.parse(d) { report = r } else { failure = SetupReport.unreadable }
        } catch {
            failure = SetupReport.failureText(LogTools.maskSecrets(error.localizedDescription))
        }
    }
}
