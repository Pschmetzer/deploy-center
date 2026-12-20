// Deploy Center for iPhone — every verb the Mac allows, in one searchable list: favourites, recent commands, a form for the arguments,
// the diagnostic bundle on top (docs/REMOTE.md, "Troubleshooting"). A deploy or rollback carries the pin and asks twice.
import SwiftUI

enum RemoteCatalog {
    /// One line for each verb, English and German. A verb without a line shows its name.
    static let words: [String: (String, String)] = [
        "status": ("Builds and failures now", "Builds und Fehler jetzt"), "list": ("Every project", "Alle Projekte"),
        "changed": ("What waits to go live", "Was auf Live wartet"), "prs": ("Open pull requests", "Offene Pull Requests"),
        "speed.status": ("Speed mode state", "Stand des Speed-Modus"), "freeze.status": ("Deploy window", "Deploy-Fenster"),
        "phone-feed": ("The phone feed", "Der Phone-Feed"), "jobs": ("Background jobs", "Hintergrund-Jobs"),
        "doctor": ("Check tools and access", "Werkzeuge und Zugriffe prüfen"), "perf.status": ("How full the Mac is", "Wie voll der Mac ist"),
        "failing": ("Projects that fail now", "Projekte, die jetzt fehlschlagen"), "sim.status": ("Simulator and Xcode", "Simulator und Xcode"),
        "local-sessions": ("Claude sessions on the Mac", "Claude-Sessions auf dem Mac"), "remote.journal": ("This channel's last commands", "Letzte Befehle dieses Kanals"),
        "diagnose": ("Diagnostic bundle: all of the above in one answer", "Diagnose-Paket: alles davon in einer Antwort"),
        "why": ("Why a project is not live", "Warum ein Projekt nicht live ist"), "explain": ("Why a project counts as changed", "Warum ein Projekt als geändert zählt"),
        "error-kind": ("What kind of error a build had", "Was für ein Fehler ein Build hatte"), "logs": ("End of the build log", "Ende des Build-Logs"),
        "session.list": ("Claude sessions", "Claude-Sessions"), "session.show": ("One session", "Eine Session"),
        "session.send": ("Message a session", "Einer Session schreiben"), "session.stop": ("Ask a session to stop", "Eine Session bitten zu stoppen"),
        "session.new": ("Start a new Claude session", "Eine neue Claude-Session starten"),
        "prs.run": ("Run the PR round (merge)", "PR-Runde laufen lassen (mergen)"), "speed.on": ("Speed mode on", "Speed-Modus an"), "speed.off": ("Speed mode off", "Speed-Modus aus"),
        "sim.test": ("Run the iOS checks in the simulator", "iOS-Prüfungen im Simulator laufen lassen"), "feed.refresh": ("Write the phone feed now", "Phone-Feed jetzt neu schreiben"),
        "control.abort": ("End a hung test of a session", "Hängenden Test einer Session beenden"), "autofix.dismiss": ("Stop autofix for a project", "Autofix für ein Projekt beenden"),
        "jobs.set": ("Switch a background job", "Einen Hintergrund-Job schalten"), "deploy": ("Deploy a commit (live)", "Einen Commit deployen (live)"),
        "shell.run": ("Run a command on the Mac", "Einen Befehl am Mac ausführen"),
        "screen.open": ("Open the Mac screen (see Mac screen)", "Mac-Bildschirm öffnen (siehe Mac-Bildschirm)"), "screen.close": ("Close the Mac screen", "Mac-Bildschirm schließen"),
        "rollback": ("Roll back (live)", "Zurückrollen (live)"),
        "session.counts": ("Sessions at a glance: working, waiting, stuck", "Sessions auf einen Blick: arbeitet, wartet, hängt"),
        "session.waiting": ("Sessions that wait for you", "Sessions, die auf dich warten"), "session.today": ("Sessions finished today", "Heute fertige Sessions"),
        "session.archive": ("Archive a finished session", "Eine fertige Session archivieren"),
        "git.status": ("Git status of a repo (shows the commit)", "Git-Stand eines Repos (zeigt den Commit)"), "git.pull": ("Git pull (fast-forward only, with pin)", "Git pull (nur Fast-Forward, mit Pin)"),
        "git.switch": ("Switch branch (with pin)", "Branch wechseln (mit Pin)"), "git.stash": ("Stash changes (with pin)", "Änderungen stashen (mit Pin)"),
        "docker.ps": ("Containers (OrbStack)", "Container (OrbStack)"), "docker.logs": ("Container log", "Container-Log"),
        "docker.start": ("Start a container", "Container starten"), "docker.stop": ("Stop a container", "Container stoppen"),
        "dev.start": ("Start a dev server (shows the LAN and Tailscale address)", "Dev-Server starten (zeigt LAN- und Tailscale-Adresse)"),
        "dev.stop": ("Stop a dev server", "Dev-Server stoppen"), "dev.list": ("Dev servers and the Mac's addresses", "Dev-Server und Adressen des Macs"),
        "pr.show": ("A pull request: checks and diff", "Ein Pull Request: Checks und Diff"), "pr.merge": ("Merge a pull request (squash)", "Pull Request mergen (Squash)"),
        "build.testflight": ("Archive and upload to TestFlight (with pin)", "Archivieren und zu TestFlight hochladen (mit Pin)"),
        "build.install-mac": ("Build and install the Mac app (with pin)", "Mac-App bauen und installieren (mit Pin)"),
    ]
    static func title(_ v: RemoteVerb) -> String { words[v.name].map { L($0.0, $0.1) } ?? v.name }
    /// Verbs that match the search text in name or title.
    static func matching(_ q: String, in list: [RemoteVerb] = RemoteVerb.all) -> [RemoteVerb] {
        let t = q.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? list : list.filter { $0.name.range(of: t, options: .caseInsensitive) != nil || title($0).range(of: t, options: .caseInsensitive) != nil }
    }
}

struct RemoteCommandsView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @AppStorage("remoteFavs") private var favRaw = ""
    @State private var query = ""
    @State private var form: RemoteVerb?
    @State private var values: [String: String] = [:]
    @State private var confirmLive: (RemoteVerb, [String: String])?
    private var favs: Set<String> { Set(favRaw.split(separator: ",").map(String.init)) }
    private var recent: [String] { var seen = Set<String>(); return box.log.entries.map(\.verb).filter { seen.insert($0).inserted }.prefix(5).map { $0 } }

    var body: some View {
        List {
            Section {
                Button { Task { await box.send("diagnose", title: L("Diagnostic bundle", "Diagnose-Paket")) } } label: {
                    Label(L("Diagnostic bundle", "Diagnose-Paket"), systemImage: "stethoscope").font(.headline)
                }
                Text(L("Collects the harmless reads (doctor, load, failing, sessions, simulator, this channel) in one masked answer. Nothing is changed.",
                       "Sammelt die harmlosen Abfragen (Doctor, Last, Fehlschläge, Sessions, Simulator, dieser Kanal) in einer maskierten Antwort. Nichts wird geändert.")).font(.caption).foregroundStyle(.secondary)
            }
            if query.isEmpty {
                let fv = RemoteVerb.all.filter { favs.contains($0.name) }
                if !fv.isEmpty { Section(L("Favourites", "Favoriten")) { ForEach(fv, id: \.name) { row($0) } } }
                let rv = recent.compactMap(RemoteVerb.named)
                if !rv.isEmpty { Section(L("Recent", "Zuletzt")) { ForEach(rv, id: \.name) { row($0) } } }
            }
            ForEach(RemoteClass.allCases, id: \.self) { c in
                let vs = RemoteCatalog.matching(query).filter { $0.cls == c }
                if !vs.isEmpty { Section(Self.header(c)) { ForEach(vs, id: \.name) { row($0) } } }
            }
        }
        .searchable(text: $query)
        .navigationTitle(L("All commands", "Alle Befehle"))
        .sheet(item: Binding(get: { form.map { Wrapper(verb: $0) } }, set: { if $0 == nil { form = nil } })) { w in argsForm(w.verb) }
        .confirmationDialog(L("This changes a live site. Send it to the Mac?", "Das ändert eine Live-Seite. An den Mac senden?"),
                            isPresented: Binding(get: { confirmLive != nil }, set: { if !$0 { confirmLive = nil } }), titleVisibility: .visible) {
            Button(L("Send (Face ID)", "Senden (Face ID)"), role: .destructive) {
                if let (v, a) = confirmLive { Task { await box.send(v.name, a, pin: RemotePin(project: a["project"] ?? "", sha: a["sha"] ?? a["id"] ?? ""), title: RemoteCatalog.title(v) + " " + (a["project"] ?? "")) } }
                confirmLive = nil
            }
        } message: { if let (v, a) = confirmLive { Text("\(v.name) \(a["project"] ?? "") \(a["sha"] ?? a["id"] ?? "")") } }
    }

    struct Wrapper: Identifiable { let verb: RemoteVerb; var id: String { verb.name } }
    static func header(_ c: RemoteClass) -> String {
        switch c {
        case .read: return L("Look", "Ansehen")
        case .session: return L("Claude sessions", "Claude-Sessions")
        case .start: return L("Start sessions (off on the Mac unless switched on)", "Sessions starten (am Mac aus, bis eingeschaltet)")
        case .dev: return L("Developer tools (off on the Mac unless switched on)", "Entwickler-Werkzeuge (am Mac aus, bis eingeschaltet)")
        case .build: return L("Builds (off on the Mac unless switched on)", "Builds (am Mac aus, bis eingeschaltet)")
        case .ops: return L("Operations", "Betrieb")
        case .live: return L("Live (off on the Mac unless switched on)", "Live (am Mac aus, bis eingeschaltet)")
        case .shell: return L("Free commands (off on the Mac unless switched on)", "Freie Befehle (am Mac aus, bis eingeschaltet)")
        case .screen: return L("Mac screen (off on the Mac unless switched on)", "Mac-Bildschirm (am Mac aus, bis eingeschaltet)")
        case .control: return L("Screen control (off on the Mac unless switched on)", "Bildschirm steuern (am Mac aus, bis eingeschaltet)")
        }
    }

    private func row(_ v: RemoteVerb) -> some View {
        Button { if v.args.isEmpty { Task { await box.send(v.name, title: RemoteCatalog.title(v)) } } else { values = [:]; form = v } } label: {
            VStack(alignment: .leading) { Text(RemoteCatalog.title(v)); Text(v.name + (v.args.isEmpty ? "" : " " + v.args.map { "<\($0)>" }.joined(separator: " "))).font(.caption).foregroundStyle(.secondary) }
        }
        .swipeActions { Button(favs.contains(v.name) ? L("Unstar", "Entsternen") : L("Star", "Stern")) { toggle(v.name) }.tint(.yellow) }
    }
    private func toggle(_ n: String) { var f = favs; if f.contains(n) { f.remove(n) } else { f.insert(n) }; favRaw = f.sorted().joined(separator: ",") }

    private func argsForm(_ v: RemoteVerb) -> some View {
        NavigationStack {
            Form {
                ForEach(v.args, id: \.self) { a in
                    TextField(a, text: Binding(get: { values[a] ?? "" }, set: { values[a] = $0 })).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if v.needsPin { Text(L("The Mac checks the pin, the deploy window and the waiting lines again.", "Der Mac prüft Pin, Deploy-Fenster und wartende Zeilen noch einmal.")).font(.caption) }
            }
            .navigationTitle(RemoteCatalog.title(v))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { form = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Send", "Senden")) {
                        let a = values; form = nil
                        if v.needsPin { confirmLive = (v, a) } else { Task { await box.send(v.name, a, title: RemoteCatalog.title(v) + (a["project"].map { " " + $0 } ?? "")) } }
                    }.disabled(v.args.contains { !RemoteCommand.shapeOK($0, values[$0] ?? "") })
                }
            }
        }
    }
}
