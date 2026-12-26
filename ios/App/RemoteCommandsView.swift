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
        "prs.run": ("Run the PR round (merge)", "PR-Runde laufen lassen (mergen)"), "speed.on": ("Speed mode on", "Speed-Modus an"), "speed.off": ("Speed mode off", "Speed-Modus aus"),
        "sim.test": ("Run the iOS checks in the simulator", "iOS-Prüfungen im Simulator laufen lassen"), "feed.refresh": ("Write the phone feed now", "Phone-Feed jetzt neu schreiben"),
        "control.abort": ("End a hung test of a session", "Hängenden Test einer Session beenden"), "autofix.dismiss": ("Stop autofix for a project", "Autofix für ein Projekt beenden"),
        "jobs.set": ("Switch a background job", "Einen Hintergrund-Job schalten"), "deploy": ("Deploy a commit (live)", "Einen Commit deployen (live)"),
        "shell.run": ("Run a command on the Mac", "Einen Befehl am Mac ausführen"),
        "screen.open": ("Open the Mac screen (see Mac screen)", "Mac-Bildschirm öffnen (siehe Mac-Bildschirm)"), "screen.close": ("Close the Mac screen", "Mac-Bildschirm schließen"),
        "rollback": ("Roll back (live)", "Zurückrollen (live)"),
        "app.list": ("Apps running on the Mac", "Laufende Apps am Mac"), "app.open": ("Start an app", "Eine App starten"),
        "app.front": ("Bring an app to the front", "Eine App nach vorne holen"), "app.quit": ("Quit an app", "Eine App beenden"),
        "volume.set": ("Volume (0-100)", "Lautstärke (0-100)"), "brightness.set": ("Brightness (0-100)", "Helligkeit (0-100)"),
        "dnd.set": ("Do Not Disturb on/off", "Nicht stören an/aus"), "awake.set": ("Keep the Mac awake on/off", "Mac wach halten an/aus"),
        "awake.status": ("Is the Mac kept awake", "Wird der Mac wach gehalten"),
        "clip.get": ("Read the Mac's clipboard", "Zwischenablage des Mac lesen"), "clip.set": ("Put text on the Mac's clipboard", "Text in die Zwischenablage des Mac legen"),
        "sys.stats": ("CPU, memory, swap, disk, battery, top processes", "CPU, RAM, Swap, Platte, Akku, Top-Prozesse"), "proc.kill": ("End one of your processes", "Einen deiner Prozesse beenden"),
        "shortcut.list": ("Shortcuts you may start", "Freigegebene Kurzbefehle"), "shortcut.run": ("Start a shared shortcut", "Einen freigegebenen Kurzbefehl starten"),
        "file.find": ("Find files in a shared folder", "Dateien in einem freigegebenen Ordner suchen"), "file.get": ("Fetch a small file (up to 12 KB)", "Eine kleine Datei holen (bis 12 KB)"),
        "file.put": ("Put a small new file on the Mac (up to 6 KB)", "Eine kleine neue Datei auf den Mac legen (bis 6 KB)"),
        "talk.open": ("Talk to the Mac (see Talk)", "Mit dem Mac sprechen (siehe Sprechen)"), "talk.close": ("Stop talking to the Mac", "Sprechen mit dem Mac beenden"),
        "video.export": ("Export a video (see Videos)", "Ein Video exportieren (siehe Videos)"),
        "session.stopall": ("Ask every session to stop", "Alle Sessions bitten zu stoppen"),
        "screenshot": ("Screenshot of the Mac", "Bildschirmfoto vom Mac"), "panic": ("Emergency: lock, stop all sessions, remote off", "Notfall: sperren, alle Sessions stoppen, Fernsteuerung aus"),
        "mac.lock": ("Lock the Mac", "Mac sperren"), "mac.sleep": ("Put the Mac to sleep", "Mac in den Ruhezustand"),
        "mac.restart": ("Restart the Mac", "Mac neu starten"), "mac.shutdown": ("Shut the Mac down", "Mac ausschalten"),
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
    @ObservedObject private var store = PhoneStore.shared
    @AppStorage("remoteFavs") private var favRaw = ""
    @State private var query = ""
    @State private var form: RemoteVerb?
    @State private var values: [String: String] = [:]
    @State private var confirmLive: (RemoteVerb, [String: String])?
    @State private var confirmPower: RemoteVerb?
    @State private var answer: String?
    private var favs: Set<String> { Set(favRaw.split(separator: ",").map(String.init)) }
    private var recent: [String] { var seen = Set<String>(); return box.log.entries.map(\.verb).filter { seen.insert($0).inserted }.prefix(5).map { $0 } }

    private func send(_ verb: String, _ args: [String: String] = [:], pin: RemotePin? = nil, title: String) {
        Task { answer = await box.send(verb, args, pin: pin, title: title) }
    }

    var body: some View {
        List {
            if let e = box.problem { Section { Text(e).foregroundStyle(Color.errorText) } }
            Section {
                Button { send("diagnose", title: L("Diagnostic bundle", "Diagnose-Paket")) } label: {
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
        .remoteAnswer($answer)
        .sheet(item: Binding(get: { form.map { Wrapper(verb: $0) } }, set: { if $0 == nil { form = nil } })) { w in argsForm(w.verb) }
        .confirmationDialog(L("Do this on the Mac now?", "Das jetzt am Mac tun?"),
                            isPresented: Binding(get: { confirmPower != nil }, set: { if !$0 { confirmPower = nil } }), titleVisibility: .visible) {
            Button(RemoteCatalog.title(confirmPower ?? RemoteVerb.all[0]) + " (Face ID)", role: .destructive) {
                if let v = confirmPower { send(v.name, title: RemoteCatalog.title(v)) }
                confirmPower = nil
            }
        }
        .confirmationDialog(L("This changes a live site. Send it to the Mac?", "Das ändert eine Live-Seite. An den Mac senden?"),
                            isPresented: Binding(get: { confirmLive != nil }, set: { if !$0 { confirmLive = nil } }), titleVisibility: .visible) {
            Button(L("Send (Face ID)", "Senden (Face ID)"), role: .destructive) {
                if let (v, a) = confirmLive { send(v.name, a, pin: RemotePin(project: a["project"] ?? "", sha: a["sha"] ?? a["id"] ?? ""), title: RemoteCatalog.title(v) + " " + (a["project"] ?? "")) }
                confirmLive = nil
            }
        } message: { if let (v, a) = confirmLive { Text("\(v.name) \(a["project"] ?? "") \(a["sha"] ?? a["id"] ?? "")") } }
    }

    struct Wrapper: Identifiable { let verb: RemoteVerb; var id: String { verb.name } }
    static func header(_ c: RemoteClass) -> String {
        switch c {
        case .read: return L("Look", "Ansehen")
        case .session: return L("Claude sessions", "Claude-Sessions")
        case .ops: return L("Operations", "Betrieb")
        case .live: return L("Live (off on the Mac unless switched on)", "Live (am Mac aus, bis eingeschaltet)")
        case .shell: return L("Free commands (off on the Mac unless switched on)", "Freie Befehle (am Mac aus, bis eingeschaltet)")
        case .screen: return L("Mac screen (off on the Mac unless switched on)", "Mac-Bildschirm (am Mac aus, bis eingeschaltet)")
        case .control: return L("Screen control (off on the Mac unless switched on)", "Bildschirm steuern (am Mac aus, bis eingeschaltet)")
        case .mac: return L("Mac: apps, volume, brightness (off on the Mac unless switched on)", "Mac: Apps, Lautstärke, Helligkeit (am Mac aus, bis eingeschaltet)")
        case .files: return L("Files (off on the Mac unless switched on)", "Dateien (am Mac aus, bis eingeschaltet)")
        case .panic: return L("Emergency", "Notfall")
        case .power: return L("Lock, sleep, restart, shut down (off on the Mac unless switched on)", "Sperren, Ruhezustand, Neustart, Ausschalten (am Mac aus, bis eingeschaltet)")
        }
    }

    private func row(_ v: RemoteVerb) -> some View {
        Button { if v.cls == .power || v.cls == .panic { confirmPower = v } else if v.args.isEmpty { send(v.name, title: RemoteCatalog.title(v)) } else { values = RemoteForm.defaults(v.args); form = v } } label: {
            VStack(alignment: .leading) { Text(RemoteCatalog.title(v)); Text(v.name + (v.args.isEmpty ? "" : " " + v.args.map { "<\($0)>" }.joined(separator: " "))).font(.caption).foregroundStyle(.secondary) }
        }
        .swipeActions { Button(favs.contains(v.name) ? L("Unstar", "Entsternen") : L("Star", "Stern")) { toggle(v.name) }.tint(.yellow) }
    }
    private func toggle(_ n: String) { var f = favs; if f.contains(n) { f.remove(n) } else { f.insert(n) }; favRaw = f.sorted().joined(separator: ",") }

    private func argsForm(_ v: RemoteVerb) -> some View {
        NavigationStack {
            Form {
                ForEach(v.args, id: \.self) { a in field(a, v) }
                if v.cls == .live { Text(L("The Mac checks the pin, the deploy window and the waiting lines again.", "Der Mac prüft Pin, Deploy-Fenster und wartende Zeilen noch einmal.")).font(.caption) }
            }
            .navigationTitle(RemoteCatalog.title(v))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { form = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Send", "Senden")) {
                        let a = values; form = nil
                        if v.cls == .live { confirmLive = (v, a) } else { send(v.name, a, title: RemoteCatalog.title(v) + (a["project"].map { " " + $0 } ?? "")) }
                    }.disabled(v.args.contains { !RemoteCommand.shapeOK($0, values[$0] ?? "") })
                }
            }
        }
    }

    private func value(_ a: String) -> Binding<String> { Binding(get: { values[a] ?? "" }, set: { values[a] = $0 }) }

    /// The sessions of the last list the Mac sent.
    private var sessions: [RemoteRows.Row] {
        let list = box.log.entries.first { $0.verb == "session.list" && $0.stateName == "done" }
        return RemoteRows.parse(list?.output).filter { RemoteCommand.shapeOK("session", $0.id) }
    }

    @ViewBuilder private func field(_ a: String, _ v: RemoteVerb) -> some View {
        switch a {
        case "project" where !store.projects.isEmpty:
            Picker(RemoteForm.label(a), selection: Binding(get: { values[a] ?? "" }, set: { pick($0, v) })) {
                Text(L("Choose …", "Wählen …")).tag("")
                ForEach(store.projects, id: \.key) { p in Text(p.shownName).tag(RemoteForm.projectArg(p, in: store.projects)) }
            }
        case "platform":
            Picker(RemoteForm.label(a), selection: value(a)) {
                Text(L("Choose …", "Wählen …")).tag("")
                ForEach(ProviderKind.allCases, id: \.self) { k in Text(k.rawValue).tag(k.rawValue.lowercased()) }
            }
        case "name", "lines":
            Picker(RemoteForm.label(a), selection: value(a)) {
                if a == "name" { Text(L("Choose …", "Wählen …")).tag("") }
                ForEach(a == "name" ? RemoteVerb.jobs : ["50", "100", "200"], id: \.self) { Text($0).tag($0) }
            }
        case "state":
            Toggle(RemoteForm.label(a), isOn: Binding(get: { values[a] == "on" }, set: { values[a] = $0 ? "on" : "off" }))
        case "level":
            VStack(alignment: .leading) {
                LabeledContent(RemoteForm.label(a), value: values[a] ?? "")
                Slider(value: Binding(get: { Double(values[a] ?? "") ?? 50 }, set: { values[a] = String(Int($0)) }), in: 0...100, step: 1) { Text(RemoteForm.label(a)) }
            }
        case "session":
            if !sessions.isEmpty {
                Picker(RemoteForm.label(a), selection: value(a)) {
                    Text(L("Choose …", "Wählen …")).tag("")
                    ForEach(sessions) { r in Text(r.title).tag(r.id) }
                }
            } else {
                text(a)
                Button(L("Load the list", "Liste laden")) { Task { _ = await box.send("session.list", title: L("Sessions", "Sessions")) } }
            }
        case "pid": text(a).keyboardType(.numberPad)
        default: text(a)
        }
    }

    private func text(_ a: String) -> some View {
        LabeledContent(RemoteForm.label(a)) { TextField(RemoteForm.label(a), text: value(a)).textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing) }
    }

    /// Fills what follows from the project; a rollback's target is asked from the host, as for a rollback from here.
    private func pick(_ arg: String, _ v: RemoteVerb) {
        values["project"] = arg
        let p = store.projects.first { RemoteForm.projectArg($0, in: store.projects) == arg }
        values.merge(RemoteForm.filled(v.args, project: p)) { _, new in new }
        guard v.args.contains("id"), let p else { return }
        Task {
            guard let t = await store.rollbackTarget(p), values["project"] == arg, (values["id"] ?? "").isEmpty else { return }
            values["id"] = t.id
        }
    }
}
