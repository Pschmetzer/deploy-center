// Deploy Center — try the app without an account: a guided tour beside made-up sample projects (Help → Try with
// sample projects …, and the setup screen). The four steps say how to connect a host, how projects are found, what
// auto-deploy off changes and what "waiting" means. The sample list ticks and "deploys" like the real one, but it is
// a simulation in this window alone: it never calls `deploys`, never reads an account and never starts a build.

import SwiftUI
import AppKit

struct SampleProject: Identifiable, Equatable {
    enum Phase: Equatable { case waiting, live, failed, building }
    let name: String
    let host: String
    var state: Phase
    /// Commits pushed since the live one.
    var commits: Int
    /// On: every push builds by itself (what the host does by default).
    var autoDeploy: Bool
    /// Pushes this week, and what one build takes.
    let pushes: Int
    let buildMinutes: Double
    var id: String { host + "/" + name }
}

enum SampleTour {
    /// The speed mode, played through: what its live window would show.
    static var speedDemo: [String] { [
        L("Speed mode on: 4 pull requests waiting", "Speed-Modus an: 4 Pull Requests warten"),
        L("atlas-web #41 merged", "atlas-web #41 gemergt"),
        L("cedar-docs #7 conflict resolved and merged", "cedar-docs #7 Konflikt gelöst und gemergt"),
        L("willow-blog #12 and #13 merged", "willow-blog #12 und #13 gemergt"),
        L("Deploy: 3 builds started", "Deploy: 3 Builds gestartet"),
        L("willow-blog: build failed", "willow-blog: Build fehlgeschlagen"),
        L("Autofix: Claude opens a fix, it is merged", "Autofix: Claude öffnet einen Fix, er wird gemergt"),
        L("willow-blog is live", "willow-blog ist live"),
    ] }

    /// Made-up projects; none is a real site.
    static let projects: [SampleProject] = [
        SampleProject(name: "atlas-web", host: "Vercel", state: .waiting, commits: 3, autoDeploy: false, pushes: 14, buildMinutes: 4),
        SampleProject(name: "nova-api", host: "Render", state: .live, commits: 0, autoDeploy: false, pushes: 6, buildMinutes: 7),
        SampleProject(name: "cedar-docs", host: "Netlify", state: .waiting, commits: 1, autoDeploy: false, pushes: 9, buildMinutes: 2),
        SampleProject(name: "juno-worker", host: "Render", state: .failed, commits: 2, autoDeploy: false, pushes: 5, buildMinutes: 5),
        SampleProject(name: "pixel-shop", host: "Vercel", state: .live, commits: 0, autoDeploy: true, pushes: 11, buildMinutes: 6),
        SampleProject(name: "willow-blog", host: "Vercel", state: .waiting, commits: 5, autoDeploy: false, pushes: 8, buildMinutes: 3),
    ]

    /// Waits: newer commits than the live one, or a failed build, and nothing builds now.
    nonisolated static func waits(_ p: SampleProject) -> Bool { p.state == .failed || (p.state == .waiting && p.commits > 0) }

    /// The simulated end of a deploy of the ticked ones: live, nothing waiting.
    nonisolated static func deployed(_ list: [SampleProject], ticked: Set<String>) -> [SampleProject] {
        list.map { p in
            guard ticked.contains(p.id), waits(p) else { return p }
            var q = p; q.state = .live; q.commits = 0; return q
        }
    }

    /// The same, while it builds.
    nonisolated static func building(_ list: [SampleProject], ticked: Set<String>) -> [SampleProject] {
        list.map { p in
            guard ticked.contains(p.id), waits(p) else { return p }
            var q = p; q.state = .building; return q
        }
    }

    /// Builds a week of pushes would run with auto-deploy on, against one build per project with it off; and the minutes.
    nonisolated static func weekSaving(_ list: [SampleProject]) -> (builds: Int, minutes: Double) {
        var builds = 0, minutes = 0.0
        for p in list where !p.autoDeploy && p.pushes > 1 {
            builds += p.pushes - 1; minutes += Double(p.pushes - 1) * p.buildMinutes
        }
        return (builds, minutes)
    }
}

struct SampleTourView: View {
    @ObservedObject var store: Store
    @State private var projects = SampleTour.projects
    @State private var ticked: Set<String> = []
    @State private var step = 1
    @State private var running = false
    @State private var speedLines = 0

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            steps.frame(width: 300)
            Divider()
            sample.frame(minWidth: 420)
        }
        .frame(minWidth: 760, minHeight: 500)
    }

    // MARK: the guide

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Step \(step) of 5", "Schritt \(step) von 5")).font(.caption).foregroundStyle(.secondary)
            switch step {
            case 1:
                guide(L("Connect a host", "Einen Host verbinden"),
                      L("Deploy Center reads your projects with the logins you already have: the Vercel CLI, a Render API key in the keychain, and GitHub's gh for the commits. Netlify, Cloudflare and others come as providers.",
                        "Deploy Center liest deine Projekte mit den Logins, die du schon hast: die Vercel-CLI, ein Render-API-Key im Schlüsselbund und GitHubs gh für die Commits. Netlify, Cloudflare und andere kommen als Provider dazu."))
                Button(L("Open \(SettingsTab.platforms.path)", "\(SettingsTab.platforms.path) öffnen")) { store.openSettings(.platforms) }
            case 2:
                guide(L("Find your projects", "Deine Projekte finden"),
                      L("Once connected, every project of the account shows up in the main window, with its repo and the commit that is live. Nothing is changed by reading them. The list on the right is what it looks like, with made-up projects.",
                        "Sobald verbunden, erscheint jedes Projekt des Kontos im Hauptfenster, mit Repo und dem Commit, der live ist. Lesen ändert nichts. Die Liste rechts zeigt, wie das aussieht, mit erfundenen Projekten."))
            case 3:
                guide(L("Auto-deploy off", "Auto-Deploy aus"),
                      L("By default a host builds on every push, and every build costs minutes. With auto-deploy off, pushes only collect; you deploy when you choose, in one build. You turn it off per project, after a confirmation, and can turn it on again.",
                        "Normalerweise baut ein Host bei jedem Push, und jeder Build kostet Minuten. Mit Auto-Deploy aus sammeln sich Pushes nur; du deployst, wann du willst, in einem Build. Du schaltest es pro Projekt aus, nach einer Bestätigung, und kannst es wieder einschalten."))
                let s = SampleTour.weekSaving(projects)
                Text(L("In this sample: \(s.builds) builds and about \(Int(s.minutes)) build minutes a week that do not run.",
                       "In diesem Beispiel: \(s.builds) Builds und etwa \(Int(s.minutes)) Build-Minuten pro Woche, die nicht laufen."))
                    .font(.callout.weight(.medium))
            case 4:
                guide(L("What \"waiting\" means", "Was „wartet“ heißt"),
                      L("A project waits when its newest commit is not live yet, or its last build failed. Tick the ones you want and press Deploy: one build each, however many pushes came in. Try it on the right; nothing leaves this window.",
                        "Ein Projekt wartet, wenn sein neuester Commit noch nicht live ist oder sein letzter Build fehlschlug. Hake die gewünschten an und drücke Deployen: ein Build je Projekt, egal wie viele Pushes kamen. Probier es rechts aus; nichts verlässt dieses Fenster."))
            default:
                guide(L("Speed mode (optional)", "Speed-Modus (optional)"),
                      L("For a backlog of pull requests: they are merged in parallel, what changed goes live and failed builds go to Claude. Off until you switch it on.",
                        "Für einen Rückstau an Pull Requests: Sie werden parallel gemergt, Geändertes geht live und kaputte Builds gehen an Claude. Aus, bis du ihn einschaltest."))
                Button(L("Play it (simulated)", "Ablauf ansehen (simuliert)")) {
                    speedLines = 0
                    Task { @MainActor in
                        for n in 1...SampleTour.speedDemo.count { speedLines = n; try? await Task.sleep(nanoseconds: 700_000_000) }
                    }
                }
                ForEach(Array(SampleTour.speedDemo.prefix(speedLines).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced())
                }
            }
            Spacer()
            HStack {
                Button(L("Back", "Zurück")) { step -= 1 }.disabled(step == 1)
                Spacer()
                Link(L("First start guide", "Anleitung zum ersten Start"), destination: HelpTopic.firstStartURL)
                    .font(.caption)
                Button(L("Next", "Weiter")) { step += 1 }.disabled(step == 5).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private func guide(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: the sample list

    private var sample: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(L("Sample mode: made-up projects. Nothing is read from an account and nothing is deployed.",
                    "Beispielmodus: erfundene Projekte. Nichts wird aus einem Konto gelesen und nichts deployt."),
                  systemImage: "theatermasks")
                .font(.callout).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.12))
            List {
                ForEach(projects) { p in row(p) }
            }
            Divider()
            HStack {
                let n = projects.filter { ticked.contains($0.id) && SampleTour.waits($0) }.count
                Text(L("\(n) ticked", "\(n) angehakt")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Start over", "Neu beginnen")) { projects = SampleTour.projects; ticked = [] }.disabled(running)
                Button(L("Deploy ticked (simulated)", "Angehakte deployen (simuliert)")) { simulate() }
                    .buttonStyle(.borderedProminent).disabled(n == 0 || running)
            }.padding(10)
        }
    }

    private func row(_ p: SampleProject) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { ticked.contains(p.id) },
                                     set: { on in
                                         if on { _ = ticked.insert(p.id) } else { _ = ticked.remove(p.id) }
                                     }))
                .labelsHidden().disabled(!SampleTour.waits(p) || running)
                .accessibilityLabel(L("Tick \(p.name)", "\(p.name) anhaken"))
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).fontWeight(.medium)
                Text(p.autoDeploy ? L("\(p.host) · auto-deploy on: builds every push", "\(p.host) · Auto-Deploy an: baut jeden Push")
                                  : L("\(p.host) · auto-deploy off", "\(p.host) · Auto-Deploy aus"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            status(p)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func status(_ p: SampleProject) -> some View {
        switch p.state {
        case .building: HStack(spacing: 6) { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); Text(L("Building", "Baut")) }
        case .failed: Label(L("Failed – waits", "Fehlgeschlagen – wartet"), systemImage: "xmark.octagon").foregroundStyle(.red)
        case .live: Label(L("Live", "Live"), systemImage: "checkmark.circle").foregroundStyle(Color.successText)
        case .waiting:
            Label(L("Waits: \(p.commits) \(p.commits == 1 ? "commit" : "commits")", "Wartet: \(p.commits) \(p.commits == 1 ? "Commit" : "Commits")"),
                  systemImage: "clock").foregroundStyle(.orange)
        }
    }

    private func simulate() {
        let t = ticked
        running = true
        projects = SampleTour.building(projects, ticked: t)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            projects = SampleTour.deployed(projects, ticked: t)
            ticked = []; running = false
        }
    }
}

extension HelpTopic {
    static var firstStartURL: URL { URL(string: "\(site)/\(isGerman ? "de/" : "")docs/first-start/")! }
}

struct SampleTourCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(before: .help) {
            Button(L("Try with sample projects …", "Mit Beispielprojekten ausprobieren …")) { openWindow(id: "sample"); NSApp.activate(ignoringOtherApps: true) }
        }
    }
}
