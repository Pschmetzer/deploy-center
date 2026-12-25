// Deploy Center — Settings > Auto-deploy guard: `deploys guard` without a terminal.
// The guard (a launchd job every 30 minutes) turns auto-deploy off wherever it is on without a
// running allowance. An allowance turns it on for a few hours. All the work is in the script
// (docs/GUARD.md); this view only calls it.

import SwiftUI

struct GuardStatus: Decodable {
    struct Action: Decodable, Identifiable {
        let at: Double
        let platform: String
        let project: String?
        let action: String          // off | wouldOff | failed | error
        let error: String?
        var id: String { "\(platform)-\(project ?? "")-\(action)-\(at)" }
    }
    struct Allowance: Decodable, Identifiable {
        let platform: String        // vercel | render | all
        let project: String         // a name, or * for all of the platform
        let expiresAt: Double       // epoch seconds; the script may also send milliseconds or ISO 8601
        var id: String { "\(platform):\(project)" }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            platform = try c.decode(String.self, forKey: .platform)
            project = try c.decode(String.self, forKey: .project)
            expiresAt = try AutoDeployAllowance.expiry(c, .expiresAt).timeIntervalSince1970
        }
        private enum K: String, CodingKey { case platform, project, expiresAt }
    }
    let enabled: Bool
    let lastRun: Double?
    let lastDry: Bool?
    let lastActions: [Action]
    let allowances: [Allowance]
    /// Tools the scheduled job no longer finds on its PATH (newer scripts); `guard schedule on` renews it.
    let pathMissing: [String]
    /// Actions and allowances in the script's answer that could not be read.
    let unreadable: Int
    /// A broken entry is skipped; the rest of the section still shows.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        enabled = ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? false
        lastRun = (try? c.decodeIfPresent(Double.self, forKey: .lastRun)) ?? nil
        lastDry = (try? c.decodeIfPresent(Bool.self, forKey: .lastDry)) ?? nil
        let rawActions = ((try? c.decodeIfPresent([Lossy<Action>].self, forKey: .lastActions)) ?? nil) ?? []
        let rawAllowances = ((try? c.decodeIfPresent([Lossy<Allowance>].self, forKey: .allowances)) ?? nil) ?? []
        lastActions = rawActions.compactMap(\.value)
        allowances = rawAllowances.compactMap(\.value)
        let errors = rawActions.compactMap(\.error) + rawAllowances.compactMap(\.error)
        unreadable = errors.count
        if let first = errors.first { Log.write("guard status: \(errors.count) entries could not be read: \(LogTools.maskSecrets(first))") }
        pathMissing = ((try? c.decodeIfPresent([String].self, forKey: .pathMissing)) ?? nil) ?? []
    }
    private enum K: String, CodingKey { case enabled, lastRun, lastDry, lastActions, allowances, pathMissing }

    /// How long ago the guard last ran, when that is too long for a job that runs every 30 minutes; else nil.
    func overdue(now: Date = Date()) -> TimeInterval? {
        guard enabled, let lastRun else { return nil }
        let age = now.timeIntervalSince1970 - lastRun
        return age > 90 * 60 ? age : nil
    }
}

/// The running script call of the guard section. Kept outside the view: closing Settings neither loses
/// the result nor frees the buttons while the script still works.
@MainActor final class GuardJob: ObservableObject {
    static let shared = GuardJob()
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false
}

struct GuardSettings: View {
    @ObservedObject var store: Store
    @State private var status: GuardStatus?
    /// A failed read keeps the last good status, with this under it.
    @State private var readError: String?
    @ObservedObject private var job = GuardJob.shared
    private var busy: Bool { job.busy }

    var body: some View {
        Section {
            Text(L("Every 30 minutes the guard turns auto-deploy off wherever it was turned on again (in a dashboard, by a Blueprint, by hand). An allowance below keeps it on for a while. The first run only reports.",
                   "Alle 30 Minuten schaltet der Wächter Auto-Deploy überall dort ab, wo es wieder eingeschaltet wurde (im Dashboard, per Blueprint, von Hand). Eine Erlaubnis unten lässt es eine Zeit lang an. Der erste Lauf meldet nur."))
                .font(.caption).foregroundStyle(.secondary)

            Toggle(L("Guard auto-deploy every 30 minutes", "Auto-Deploy alle 30 Minuten bewachen"), isOn: Binding(
                get: { status?.enabled ?? false },
                set: { on in Task {
                    if !on, !(await OwnerCheck.confirm(L("switch the auto-deploy guard off", "den Auto-Deploy-Wächter ausschalten"))) { return }
                    await run(["guard", "schedule", on ? "on" : "off"])
                } }))
                .disabled(busy || status == nil)
                // On one row, not the section (there every row would run it). Read again every minute
                // while shown: the guard runs on its own.
                .task {
                    while !Task.isCancelled {
                        if status == nil || NSApp.isActive { await reload() }
                        try? await Task.sleep(nanoseconds: 60_000_000_000)
                    }
                }
                // A call started before Settings were closed and opened again has ended.
                .onChange(of: job.busy) { _, b in if !b { Task { await reload() } } }

            GuardLastRun(status: status, readFailed: readError != nil, builds: store.costs?.projects ?? [])
            Button(L("Open log", "Protokoll öffnen")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/DeployCenter-guard.log"))
            }
            .disabled(status?.lastRun == nil)
            if let n = status?.unreadable, n > 0 {
                Text(n == 1 ? L("1 entry of the guard status could not be read (see the log).", "1 Eintrag des Wächter-Status ist nicht lesbar (siehe Log).")
                            : L("\(n) entries of the guard status could not be read (see the log).", "\(n) Einträge des Wächter-Status sind nicht lesbar (siehe Log)."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            if let s = status, s.enabled, !s.pathMissing.isEmpty {
                PathMissingLine(missing: s.pathMissing, busy: busy) { Task { await run(["guard", "schedule", "on"]) } }
            } else if let age = status?.overdue() {
                HStack {
                    Text(L("The guard last ran \(Int(age / 60)) min ago. It should run every 30 minutes; this shows after 90.",
                           "Der letzte Wächter-Lauf ist \(Int(age / 60)) Min. her. Er soll alle 30 Minuten laufen; der Hinweis kommt nach 90."))
                        .font(.caption).foregroundStyle(Color.warningText)
                    Spacer()
                    Button(L("Set up again", "Neu einrichten")) { Task { await run(["guard", "schedule", "on"]) } }.disabled(busy)
                }
            }

            HStack {
                Button(L("Test (changes nothing)", "Testen (ändert nichts)")) { Task { await run(["guard", "--dry-run"], show: true) } }
                    .disabled(busy)
                Button(L("Last 30 days", "Letzte 30 Tage")) { Task { await run(["guard", "report", "--days", "30"], show: true) } }
                    .disabled(busy)
                    .help(L("How often the guard stepped in, and where.", "Wie oft der Wächter eingegriffen hat, und wo."))
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let readError {
                ErrorText(L("Could not read the guard status: ", "Wächter-Status nicht lesbar: ") + readError)
            }
            if let message = job.message {
                if job.failed { ErrorText(message) }
                else { Text(message).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary) }
            }

            GuardAllowances(allowances: status?.allowances ?? [], busy: busy, expired: { Task { await reload(); await store.loadAgentStatus() } }) { a in
                Task {
                    // A name from an answer that starts with "-" would be read as an option by the script: not handed over.
                    guard a.project == "*" || Store.safeArg(a.project) else { refuseDashName(); return }
                    guard await OwnerCheck.confirm(L("revoke an auto-deploy allowance", "eine Auto-Deploy-Erlaubnis widerrufen")) else { return }
                    await run(["autodeploy", "revoke", a.platform, a.project == "*" ? "--all" : a.project], show: true, only: a.platform)
                }
            }

            GuardAllowForm(store: store, busy: busy) { platform, project, hours, reason in
                Task {
                    guard project == "--all" || Store.safeArg(project) else { refuseDashName(); return }
                    guard await OwnerCheck.confirm(L("allow auto-deploy for \(hours) h", "Auto-Deploy für \(hours) h erlauben")) else { return }
                    await run(["autodeploy", "allow", platform, project, String(hours)], show: true, only: platform)
                    if !job.failed {
                        AllowanceReason.set(reason, for: AllowanceReason.id(platform: platform, project: project))
                        // Without a status that was read, nothing is reconciled: that would drop every reason.
                        if readError == nil, let s = status { AllowanceReason.sync(s.allowances) }
                    }
                }
            }
        } header: {
            Text(L("Auto-deploy guard", "Auto-Deploy-Wächter"))
        }
    }

    /// A name that starts with "-" would be read as an option by the script: said once, the same way in both places.
    private func refuseDashName() {
        job.message = L("The name starts with \"-\": not handed to the script.", "Der Name beginnt mit \"-\": nicht ans Skript übergeben."); job.failed = true
    }

    private func reload() async {
        do {
            let s = try await Tool.json(["guard", "status", "--json"], as: GuardStatus.self, timeout: 20)
            status = s
            readError = nil
            AllowanceReason.sync(s.allowances)
        } catch { readError = LogTools.maskSecrets(error.localizedDescription) }
    }

    /// A script call; with `show` its output is shown under the buttons. Auto-deploy may have
    /// changed, so the lists are read again too.
    private func run(_ args: [String], show: Bool = false, only: String? = nil) async {
        let job = GuardJob.shared
        job.busy = true; defer { job.busy = false }
        do {
            let out = String(data: try await Tool.run(args, timeout: 300), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Only the names are replaced in demo mode; the rest of the report stays readable.
            let shown = Demo.scrub(LogTools.maskSecrets(out), items: store.allItems)
            job.message = show ? (out.isEmpty ? L("Nothing to do.", "Nichts zu tun.") : shown) : (out.isEmpty ? nil : shown)
            job.failed = false
        } catch { job.message = LogTools.maskSecrets(error.localizedDescription); job.failed = true }
        await reload()
        // A test run and the report change nothing; allow, revoke and the schedule do.
        guard !args.contains("--dry-run"), !args.contains("report") else { return }
        // The window's "allowed until" badges at once, not at the next refresh.
        await store.loadAgentStatus()
        await withTaskGroup(of: Void.self) { g in
            // `only`: the one platform the call was about.
            for p in Platform.allCases where store.canLoad(p) && (only == nil || only == "all" || only == p.cli) { g.addTask { await store.load(p) } }
        }
    }
}

/// When the guard last ran and what it did.
extension GuardStatus {
    /// One formatter for all action rows (a DateFormatter is costly to make).
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    /// Builds skipped on a project since the guard turned its auto-deploy off again: what the connection would have built.
    static func wouldHaveBuilt(_ a: Action, ledger: LedgerReport?) -> Int? {
        guard a.action == "off", let name = a.project,
              let row = ledger?.projects.first(where: { $0.platform == a.platform && $0.name == name }) else { return nil }
        let day = dayFormatter.string(from: Date(timeIntervalSince1970: a.at))
        let n = row.skippedPushes.filter { $0.day >= day }.count
        return n > 0 ? n : nil
    }
}

private struct GuardLastRun: View {
    let status: GuardStatus?
    var readFailed = false
    /// What each Vercel project's builds cost in the last 14 days.
    var builds: [Costs.Project] = []
    @ObservedObject private var savings = SavingsModel.shared

    var body: some View {
        if let s = status, let t = s.lastRun {
            DisclosureGroup(title(s, t)) {
                if s.lastActions.isEmpty {
                    Text(L("Nothing was on without an allowance.", "Nichts war ohne Erlaubnis an."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                // By position: two actions of the same second on the same project have the same id.
                ForEach(Array(s.lastActions.enumerated()), id: \.offset) { _, a in
                    HStack {
                        Text(ProviderInfo.label(for: a.platform)).foregroundStyle(.secondary)
                        Text(Demo.mask(a.project ?? "–"))
                        Spacer()
                        let bad = a.action == "failed" || a.action == "error"
                        if bad { Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.dangerText).accessibilityHidden(true) }
                        Text(label(a)).foregroundStyle(bad ? Color.dangerText : Color.secondary)
                    }
                    .font(.caption)
                    .help(a.error ?? "")
                    .accessibilityElement(children: .combine)
                    if let n = GuardStatus.wouldHaveBuilt(a, ledger: savings.ledger) {
                        Text(n == 1 ? L("Still connected, it would have started 1 build since.", "Noch verbunden, hätte es seither 1 Build ausgelöst.")
                                    : L("Still connected, it would have started \(n) builds since.", "Noch verbunden, hätte es seither \(n) Builds ausgelöst."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    // The price of leaving it on: what this project's builds cost lately (Vercel names them).
                    if a.platform == "vercel", let c = builds.first(where: { $0.name == a.project }), c.build >= 0.01 {
                        Text(L("Its builds cost \(uiMoney(c.build)) in the last 14 days.", "Seine Builds kosteten \(uiMoney(c.build)) in den letzten 14 Tagen."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            LabeledContent(L("Last run", "Letzter Lauf"), value: status != nil ? L("never", "noch nie")
                           : (readFailed ? L("unknown (status not read)", "unbekannt (Status nicht gelesen)") : L("reading …", "wird gelesen …")))
        }
    }

    private func title(_ s: GuardStatus, _ t: Double) -> String {
        let when = uiDate(Date(timeIntervalSince1970: t), date: .abbreviated, time: .shortened)
        let dry = s.lastDry == true ? L(" (report only)", " (nur Bericht)") : ""
        let n = s.lastActions.count
        return L("Last run: ", "Letzter Lauf: ") + when + dry + " · " + (n == 1 ? L("1 match", "1 Treffer") : L("\(n) matches", "\(n) Treffer"))
    }

    private func label(_ a: GuardStatus.Action) -> String {
        switch a.action {
        case "off": return L("turned off", "abgeschaltet")
        case "wouldOff": return L("would be turned off", "würde abgeschaltet")
        case "failed": return L("could not turn off", "Abschalten fehlgeschlagen")
        case "error": return L("could not be read", "nicht lesbar")
        default: return unknownCode(a.action, L("result", "Ergebnis"))
        }
    }
}

/// The running allowances, with the time left and "revoke now".
private struct GuardAllowances: View {
    let allowances: [GuardStatus.Allowance]
    let busy: Bool
    /// One ran out: the lists are read again (the guard turns it off at its next run).
    var expired: () -> Void = {}
    let revoke: (GuardStatus.Allowance) -> Void

    var body: some View {
        if !allowances.isEmpty {
            TimelineView(.periodic(from: .now, by: 60)) { ctx in
                let live = allowances.filter { $0.expiresAt > ctx.date.timeIntervalSince1970 }
                VStack(alignment: .leading, spacing: 6) {
                    if !live.isEmpty { Text(L("Allowed right now", "Gerade erlaubt")).font(.caption.bold()) }
                    ForEach(live) { a in
                        row(a, now: ctx.date)
                    }
                }
                // At once too: one may have run out before the view was built.
                .onChange(of: live.count, initial: true) { _, n in if n < allowances.count { expired() } }
            }
        }
    }

    private func row(_ a: GuardStatus.Allowance, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            line(a, now: now)
            if let r = AllowanceReason.all()[a.id] {
                Text(Demo.mask(r)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func line(_ a: GuardStatus.Allowance, now: Date) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityLabel(L("Warning", "Warnung"))
            Text(scope(a))
            Spacer()
            Text(left(a, now: now)).foregroundStyle(.secondary).monospacedDigit()
            Button(L("Revoke now", "Jetzt widerrufen")) { revoke(a) }.disabled(busy)
        }
        .font(.caption)
    }

    private func scope(_ a: GuardStatus.Allowance) -> String {
        if a.platform == "all" { return L("All projects", "Alle Projekte") }
        if a.project == "*" { return L("All of ", "Alles bei ") + ProviderInfo.label(for: a.platform) }
        return ProviderInfo.label(for: a.platform) + " · " + Demo.mask(a.project)
    }

    private func left(_ a: GuardStatus.Allowance, now: Date) -> String {
        let secs = a.expiresAt - now.timeIntervalSince1970
        // Rounded up: the last minute still says "1 min", the last seconds "less than a minute" (IDEEN-11 253).
        if secs > 0 && secs < 60 { return L("less than 1 min left", "weniger als 1 min") }
        let m = max(0, Int((secs / 60).rounded(.up)))
        // Under an hour only the minutes: "5 min", not "0 h 5 min".
        if m < 60 { return L("\(m) min left", "noch \(m) min") }
        return L("\(m / 60) h \(m % 60) min left", "noch \(m / 60) h \(m % 60) min")
    }
}

/// The emergency switch: auto-deploy on for one project or all, for 1 to 24 hours.
private struct GuardAllowForm: View {
    @ObservedObject var store: Store
    let busy: Bool
    let allow: (_ platform: String, _ project: String, _ hours: Int, _ reason: String) -> Void
    @State private var reason = ""
    @State private var target = "all"          // "all" or "<cli platform>\t<name>"
    @State private var hours = 1
    @State private var confirming = false

    private var projects: [Item] {
        store.enabledProviders.compactMap(\.platform).flatMap { store.items[$0] ?? [] }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    var body: some View {
        Picker(L("Allow auto-deploy for", "Auto-Deploy erlauben für"), selection: $target) {
            Text(L("All projects", "Alle Projekte")).tag("all")
            ForEach(projects) { i in
                Text("\(Demo.mask(i.name)) (\(i.platform.rawValue))").tag("\(i.platform.cli)\t\(i.name)")
            }
        }
        // A project that left the list (reloaded, platform off) is no choice any more.
        .onChange(of: projects.map { "\($0.platform.cli)\t\($0.name)" }) { _, keys in
            if target != "all" && !keys.contains(target) { target = "all" }
        }
        Picker(L("For", "Für"), selection: $hours) {
            ForEach([1, 2, 4, 8, 24], id: \.self) { Text("\($0) h").tag($0) }
        }
        .pickerStyle(.segmented)
        TextField(L("Why (optional, shown with the allowance)", "Warum (optional, steht bei der Erlaubnis)"), text: $reason)
        Button(L("Allow auto-deploy …", "Auto-Deploy erlauben …"), role: .destructive) { confirming = true }
            .disabled(busy)
            .confirmationDialog(target == "all" ? L("Allow auto-deploy for all projects for \(hours) h?", "Auto-Deploy für alle Projekte \(hours) h erlauben?")
                                : L("Allow auto-deploy for \(hours) h?", "Auto-Deploy für \(hours) h erlauben?"), isPresented: $confirming) {
                Button(L("Allow and turn on", "Erlauben und einschalten"), role: .destructive) { submit() }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(warning)
            }
        Text(L("While allowed, every push and every merged fix PR builds and costs money.",
               "Solange erlaubt, baut jeder Push und jeder gemergte Fix-PR und kostet Geld."))
            .font(.caption).foregroundStyle(Color.warningText)
    }

    private var warning: String {
        let base = L("Until then every push, and every merged fix PR, builds on Vercel or Render and costs money. When the allowance ends, the guard turns auto-deploy off again.",
                     "Bis dahin baut jeder Push und jeder gemergte Fix-PR auf Vercel oder Render und kostet Geld. Wenn die Erlaubnis endet, schaltet der Wächter Auto-Deploy wieder ab.")
        guard target == "all" else { return base }
        // "All" in numbers and names, so one click is not a surprise.
        let names = projects.filter(\.deployable).map { Demo.mask($0.name) }
        let shown = names.prefix(8).joined(separator: ", ") + (names.count > 8 ? L(" and \(names.count - 8) more", " und \(names.count - 8) weitere") : "")
        var head = L("\(plural(names.count, "project", "projects")) will build on every push: ", "\(plural(names.count, "Projekt", "Projekte")) bauen bei jedem Push: ") + shown + "."
        if let c = store.costs, c.days.count > 0 {
            // The dearest 7 days of the history, not the last 7: with auto-deploy off (the guard's normal
            // state) those are close to nothing and the warning would play it down (IDEEN-11 165).
            let b = c.days.map(\.build), n = min(7, b.count)
            let peak = (0...(b.count - n)).map { b[$0..<($0 + n)].reduce(0, +) }.max() ?? 0
            let perHour = peak / Double(n) / 24
            if perHour >= 0.01 {
                let cost = uiMoney(perHour)
                // With less than a week of history it is not "the dearest week".
                head += " " + (n < 7
                    ? L("Vercel builds cost ≈ \(cost) an hour (history: only \(plural(n, "day", "days"))).",
                        "Vercel-Builds kosteten ≈ \(cost) pro Stunde (Verlauf: nur \(plural(n, "Tag", "Tage"))).")
                    : L("Vercel builds cost ≈ \(cost) an hour in the dearest week of the history.",
                        "Vercel-Builds kosteten in der teuersten Woche des Verlaufs ≈ \(cost) pro Stunde."))
            }
        }
        return head + "\n\n" + base
    }

    private func submit() {
        if target == "all" { allow("all", "--all", hours, reason); reason = ""; return }
        let parts = target.split(separator: "\t", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        allow(parts[0], parts[1], hours, reason); reason = ""
    }
}

/// The scheduled job (launchd) runs with the PATH it got when it was set up; a tool that moved
/// since (a node or gh upgrade) is no longer found. Setting the schedule up again renews it.
struct PathMissingLine: View {
    let missing: [String]
    let busy: Bool
    let renew: () -> Void
    var body: some View {
        HStack {
            Text(L("The scheduled run no longer finds \(missing.joined(separator: ", ")). Install what is missing, then set it up again.",
                   "Der geplante Lauf findet \(missing.joined(separator: ", ")) nicht mehr. Installiere, was fehlt, und richte ihn dann neu ein."))
                .font(.caption).foregroundStyle(Color.warningText)
            Spacer()
            Button(L("Set up again", "Neu einrichten"), action: renew).disabled(busy)
        }
    }
}
