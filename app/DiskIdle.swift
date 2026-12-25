import SwiftUI

/// `deploys disk idle --json`: project folders under the clean roots that nobody changed for a while, each with a
/// rating (green: safe, yellow: your call, red: keep), the reasons and a plan of what goes and what stays.
struct DiskIdle: Decodable {
    struct Reason: Decodable, Hashable {
        let code: String
        let n: Int?
        let kb: Int?
        let arg: String?
        /// The CLI's English line, for a code this app does not know yet.
        let text: String?
    }
    struct Part: Decodable, Hashable { let path: String; let kb: Int }
    struct Folder: Decodable, Identifiable {
        let path: String
        let name: String
        let kb: Int
        let newest: Int
        let rating: String
        let reasons: [Reason]
        let goes: [Part]
        let stays: [Part]
        let freesKB: Int
        var id: String { path }
    }
    let days: Int
    let greenKB: Int
    let yellowKB: Int
    var folders: [Folder]
    let cached: Bool?
    let ageSec: Int?
}

/// The apply result: `deploys disk idle apply <folder> --yes --json`.
struct DiskIdleApplied: Decodable { let moved: Bool; let count: Int?; let failed: Int?; let movedKB: Int? }

enum DiskIdleText {
    /// "0.4 GB", or MB below 0.1 GB.
    static func size(_ kb: Int) -> String { DiskText.size(kb, gbFrom: 0.1) }

    /// Why a folder stays in the list after "carry out": nothing moved, or some paths did not. Nil when all went.
    static func problem(_ r: DiskIdleApplied, name: String) -> String? {
        if !r.moved { return L("Nothing was moved from \(name). Rate the folders again.", "Aus \(name) wurde nichts verschoben. Bewerte die Ordner neu.") }
        let n = r.failed ?? 0
        guard n > 0 else { return nil }
        let what = n == 1 ? L("1 path", "1 Pfad") : L("\(n) paths", "\(n) Pfade")
        return L("Not moved to the Trash: \(what) of \(name). Rate the folders again.",
                 "Nicht in den Papierkorb gelegt: \(what) von \(name). Bewerte die Ordner neu.")
    }

    static func badge(_ rating: String) -> (title: String, color: Color, icon: String) {
        switch rating {
        case "green": return (L("Safe", "Sicher"), Color.good, "checkmark.circle.fill")
        case "red": return (L("Keep", "Behalten"), .red, "hand.raised.fill")
        default: return (L("Your call", "Deine Entscheidung"), .orange, "questionmark.circle.fill")
        }
    }

    /// One reason as a short line.
    static func reason(_ r: DiskIdle.Reason) -> String {
        let n = r.n ?? 0, a = r.arg ?? "", s = size(r.kb ?? 0)
        switch r.code {
        case "marker": return L("Marker file \(a)", "Markierungsdatei \(a)")
        case "git-changes": return L("Git repository \(a) has uncommitted changes", "Git-Repo \(a) hat nicht committete Änderungen")
        case "git-unreadable": return L("Git repository \(a) cannot be read", "Git-Repo \(a) ist nicht lesbar")
        case "git-stash": return L("Git repository \(a) has a stash", "Git-Repo \(a) hat einen Stash")
        case "git-unpushed": return n == 1 ? L("Git repository \(a) has 1 commit on no remote", "Git-Repo \(a) hat 1 Commit, der auf keinem Remote liegt")
                                          : L("Git repository \(a) has \(n) commits on no remote", "Git-Repo \(a) hat \(n) Commits, die auf keinem Remote liegen")
        case "referenced": return L("Named in \(a), which changed lately", "Genannt in \(a), das kürzlich geändert wurde")
        case "unchecked": return L("The search for \(a) ran out of time", "Die Suche nach \(a) wurde nicht rechtzeitig fertig")
        case "models": return L("\(n) trained weights (\(s)) with no other copy", "\(n) trainierte Gewichte (\(s)) ohne andere Kopie")
        case "checkpoints":
            return a == "final"
                ? L("\(n) intermediate checkpoints (\(s)); the final file stays", "\(n) Zwischen-Checkpoints (\(s)); die finale Datei bleibt")
                : L("\(n) intermediate checkpoints (\(s)); the last step stays", "\(n) Zwischen-Checkpoints (\(s)); der letzte Schritt bleibt")
        case "duplicates": return L("\(n) weights (\(s)) byte-identical elsewhere, e.g. \(a)", "\(n) Gewichte (\(s)) byte-gleich anderswo, z. B. \(a)")
        case "caches": return L("Caches and build output (\(s)): \(a)", "Caches und Build-Reste (\(s)): \(a)")
        case "bench": return L("Result written in \(a); the data (\(s)) can go, docs and small scripts stay", "Ergebnis steht in \(a); die Daten (\(s)) dürfen weg, Doku und kleine Skripte bleiben")
        case "keeps-models": return L("\(n) trained weights (\(s)) with no other copy stay", "\(n) trainierte Gewichte (\(s)) ohne andere Kopie bleiben")
        case "linked": return L("\(n) weights (\(s)) are hard links to files elsewhere: removing them would free nothing",
                                "\(n) Gewichte (\(s)) sind Hardlinks auf Dateien anderswo: Sie zu entfernen, würde nichts freigeben")
        case "media": return L("Finished media in out/ (\(s)) stays", "Fertige Medien in out/ (\(s)) bleiben")
        case "data": return L("Measurement data (\(s))", "Messdaten (\(s))")
        case "unmatched": return L("\(s) that no rule recognizes", "\(s), die keine Regel erkennt")
        case "nothing": return L("Nothing recognized to drop", "Nichts erkannt, das weg kann")
        default: return r.text ?? r.code
        }
    }
}

@MainActor
final class DiskIdleModel: ObservableObject {
    static let shared = DiskIdleModel()
    @Published var idle: DiskIdle?
    @Published var searching = false
    @Published var applying: String?
    @Published var error: String?
    @Published var done: String?

    private var scan: Task<Data, Error>?
    func cancel() { scan?.cancel() }

    func load(refresh: Bool) async {
        guard !searching else { return }
        searching = true; error = nil
        DiskModel.shared.started["idle"] = Date()
        let task = Task { try await Tool.run(["disk", "idle", "--json"] + (refresh ? ["--refresh"] : []), timeout: 3600) }
        scan = task
        var ok = false
        do { idle = try JSONDecoder().decode(DiskIdle.self, from: try await task.value); ok = true }
        catch { if !task.isCancelled { self.error = error.localizedDescription } }
        if let t = DiskModel.shared.started.removeValue(forKey: "idle"), ok {
            UserDefaults.standard.set(Date().timeIntervalSince(t), forKey: "diskDuration.idle")
            DiskScanNotice.finished(L("Idle folders", "Ruhende Ordner"), since: t)
        }
        searching = false
    }

    /// Carries out the plan of one folder: the CLI measures it again and moves exactly what goes to the Trash.
    func apply(_ f: DiskIdle.Folder) async {
        guard applying == nil else { return }
        applying = f.path; error = nil; done = nil
        var args = ["disk", "idle", "apply", f.path, "--yes", "--json"]
        if f.rating == "yellow" { args.append("--include-yellow") }
        do {
            let r = try JSONDecoder().decode(DiskIdleApplied.self, from: try await Tool.run(args, timeout: 1800))
            let kb = r.movedKB ?? 0
            if r.moved, (r.count ?? 0) > 0 || (r.failed ?? 0) == 0 {
                done = L("Moved to the Trash: \(DiskIdleText.size(kb)) from \(f.name)", "In den Papierkorb gelegt: \(DiskIdleText.size(kb)) aus \(f.name)")
            }
            if let problem = DiskIdleText.problem(r, name: f.name) { error = problem }
            else { idle?.folders.removeAll { $0.path == f.path } }
            DiskModel.shared.poll()
        } catch { self.error = error.localizedDescription }
        applying = nil
    }
}

/// "Idle folders": each folder under the clean roots unchanged for a while, as a card with a traffic light.
struct DiskIdleSection: View {
    @ObservedObject var model = DiskIdleModel.shared
    @State private var toApply: DiskIdle.Folder?
    /// Cards that list every path, not only the first six.
    @State private var showingAll: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Idle folders", "Ruhende Ordner")).font(.title2.bold())
                Spacer()
                if model.searching {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); DiskElapsed(op: "idle", short: true)
                    Button(L("Cancel", "Abbrechen")) { model.cancel() }.controlSize(.small)
                }
                Button(model.idle == nil ? L("Rate folders", "Ordner bewerten") : L("Rate again", "Neu bewerten")) { Task { await model.load(refresh: true) } }
                    .disabled(model.searching || model.applying != nil)
            }
            Text(L("Project folders under the cleanup roots that nothing changed in for \(model.idle?.days ?? 14) days, each with a recommendation: green is safe to clean up, yellow is your call, red stays. Nothing is deleted by itself; the plan moves files to the Trash only on your click.",
                   "Projektordner unter den Aufräum-Ordnern, in denen sich \(model.idle?.days ?? 14) Tage nichts geändert hat, jeder mit einer Empfehlung: Grün kann sicher aufgeräumt werden, Gelb entscheidest du, Rot bleibt. Von selbst wird nichts gelöscht; der Plan legt Dateien nur auf deinen Klick in den Papierkorb."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = model.error { Text(Demo.text(e)).foregroundStyle(Color.dangerText).font(.callout).textSelection(.enabled) }
            if let d = model.done { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText) }
            if let i = model.idle {
                if i.folders.isEmpty {
                    Text(L("No idle folders found.", "Keine ruhenden Ordner gefunden.")).font(.callout).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Label(L("Green plans free \(DiskIdleText.size(i.greenKB))", "Grüne Pläne geben \(DiskIdleText.size(i.greenKB)) frei"), systemImage: "leaf.fill")
                            .font(.headline).foregroundStyle(Color.successText)
                        if i.yellowKB > 0 {
                            Text(L("yellow ones \(DiskIdleText.size(i.yellowKB)) more", "gelbe weitere \(DiskIdleText.size(i.yellowKB))")).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(i.folders) { f in card(f) }
                }
                if let age = i.ageSec, i.cached == true {
                    Text(L("Rated \(age / 60) min ago", "Vor \(age / 60) Min. bewertet")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { if model.idle == nil { Task { await model.load(refresh: false) } } }
        .alert(L("Carry out the recommendation?", "Empfehlung umsetzen?"),
               isPresented: Binding(get: { toApply != nil }, set: { if !$0 { toApply = nil } }), presenting: toApply) { f in
            Button(L("Move to the Trash", "In den Papierkorb legen"), role: .destructive) { Task { await model.apply(f) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { f in
            Text(f.goes.map { "\(Demo.path($0.path)) (\(DiskIdleText.size($0.kb)))" }.joined(separator: "\n") + "\n\n" + L("\(f.goes.count) paths of “\(Demo.file(f.name))” (\(DiskIdleText.size(f.freesKB))) go to the Trash; \(f.stays.count) stay. The folder is checked again first; if its plan changed, nothing is moved. The space comes back when you empty the Trash.",
                   "\(f.goes.count) Pfade aus „\(Demo.file(f.name))“ (\(DiskIdleText.size(f.freesKB))) kommen in den Papierkorb, \(f.stays.count) bleiben. Der Ordner wird vorher neu geprüft; hat sich sein Plan geändert, wird nichts verschoben. Der Platz wird frei, wenn du den Papierkorb leerst."))
        }
    }

    private func card(_ f: DiskIdle.Folder) -> some View {
        let b = DiskIdleText.badge(f.rating)
        let all = showingAll.contains(f.path)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(b.title, systemImage: b.icon)
                    .font(.caption.bold()).foregroundStyle(b.color == .orange ? Color.black : Color.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(b.color))
                Text(DiskMapText.short(f.path)).bold().lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(DiskIdleText.size(f.kb)).monospacedDigit()
            }
            if let owner = LocalCheckout.belongs(folder: f.path, projects: (Store.current?.allItems ?? []).map { ($0.name, $0.repo, $0.domain ?? $0.link) }, mask: Demo.mask) {
                Label(owner, systemImage: "globe").font(.caption).foregroundStyle(Color.warningText)
            }
            Text(L("Last change ", "Zuletzt geändert ") + Date(timeIntervalSince1970: TimeInterval(f.newest)).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(uiLocale)))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(f.reasons, id: \.self) { r in
                Text("• " + Demo.text(DiskIdleText.reason(r))).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if !f.goes.isEmpty {
                Text(L("Goes: ", "Kommt weg: ") + f.goes.prefix(all ? f.goes.count : 6).map { "\(Demo.path($0.path)) (\(DiskIdleText.size($0.kb)))" }.joined(separator: ", ") + (!all && f.goes.count > 6 ? " …" : ""))
                    .font(.caption).foregroundStyle(Color.warningText).lineLimit(all ? nil : 3)
            }
            if f.rating != "red", !f.stays.isEmpty {
                Text(L("Stays: ", "Bleibt: ") + f.stays.prefix(all ? f.stays.count : 6).map { Demo.path($0.path) }.joined(separator: ", ") + (!all && f.stays.count > 6 ? " …" : ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(all ? nil : 3)
            }
            if f.goes.count > 6 || f.stays.count > 6 {
                Button(all ? L("Show fewer", "Weniger anzeigen") : L("Show all", "Alle anzeigen")) {
                    if all { showingAll.remove(f.path) } else { showingAll.insert(f.path) }
                }
                .buttonStyle(.link).font(.caption)
            }
            HStack {
                if f.rating != "red", !f.goes.isEmpty {
                    if model.applying == f.path {
                        ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                    } else {
                        Button(L("Carry out recommendation", "Empfehlung umsetzen") + " (" + DiskIdleText.size(f.freesKB) + ")") { toApply = f }
                            .controlSize(.small)
                            .disabled(model.applying != nil || model.searching)
                            .accessibilityLabel(L("Carry out recommendation for \(f.name)", "Empfehlung für \(f.name) umsetzen"))
                    }
                }
                Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(b.color.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(b.color.opacity(0.35)))
    }
}
