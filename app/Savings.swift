// Deploy Center — Savings: the simulator (what auto-deploy would cost, before anything is turned off)
// and the ledger (what turning it off saved since). Both read `deploys simulate --json` and
// `deploys ledger --json` (lib/savings.sh). Every number here is an estimate and shows "≈".
//
// Hooks into the rest of the app, kept to two: `SavingsEntry` under the cost bar in the main
// window (a first-run banner, later the ledger total) and `SavingsLink` in Settings > Costs.

import SwiftUI
import AppKit

// MARK: - What the script says

/// Builds, minutes and dollars for one stretch of time. Any of them may be unknown.
struct SavingsAmount: Decodable {
    var builds: Double? = nil
    var minutes: Double? = nil
    var usd: Double? = nil
    var vercelMinutes: Double? = nil
    var renderMinutes: Double? = nil
    init() {}
    init(from decoder: Decoder) throws {
        let l = Lax(decoder)
        builds = l.num("builds"); minutes = l.num("minutes"); usd = l.num("usd")
        vercelMinutes = l.num("vercelMinutes"); renderMinutes = l.num("renderMinutes")
    }
}

struct SimulateReport: Decodable {
    struct Row: Decodable, Identifiable {
        let platform: String, name: String, auto: Bool, unit: String
        let basis: String?, problem: String?
        let pushes: Double, activeDays: Double, pushesPerDay: Double?
        let avgBuildMinutes: Double?, usdPerBuild: Double?, priceSource: String?
        let autoMonth: SavingsAmount, dailyMonth: SavingsAmount, savingMonth: SavingsAmount
        var id: String { platform + "/" + name }

        init(from decoder: Decoder) throws {
            let l = Lax(decoder)
            guard let n = l.str("name"), !n.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a row without a name"))
            }
            let plat = l.str("platform") ?? "vercel"
            name = n; platform = plat; auto = l.bool("auto") ?? false
            unit = l.str("unit") ?? (plat == "render" ? "pipeline minutes" : "build minutes")
            basis = l.str("basis"); problem = l.str("problem")
            pushes = l.num("pushes") ?? 0; activeDays = l.num("activeDays") ?? 0; pushesPerDay = l.num("pushesPerDay")
            avgBuildMinutes = l.num("avgBuildMinutes"); usdPerBuild = l.num("usdPerBuild"); priceSource = l.str("priceSource")
            autoMonth = l.obj("autoMonth") ?? SavingsAmount()
            dailyMonth = l.obj("dailyMonth") ?? SavingsAmount()
            savingMonth = l.obj("savingMonth") ?? SavingsAmount()
        }
    }
    let days: Double, method: String, generatedAt: Double?
    let projects: [Row]
    let autoMonth: SavingsAmount, dailyMonth: SavingsAmount, savingMonth: SavingsAmount
    /// False when a project with pushes has no price: the dollar totals leave it out.
    let usdComplete: Bool

    init(from decoder: Decoder) throws {
        let l = Lax(decoder), t = l.sub("total")
        days = l.num("days") ?? 30; method = l.str("method") ?? ""; generatedAt = l.num("generatedAt")
        projects = l.list("projects")
        autoMonth = t.obj("autoMonth") ?? SavingsAmount()
        dailyMonth = t.obj("dailyMonth") ?? SavingsAmount()
        savingMonth = t.obj("savingMonth") ?? SavingsAmount()
        usdComplete = t.bool("usdComplete") ?? true
    }

    /// What if a project went live up to `perDay` times on each day it had pushes (FEA-006)? One a
    /// day is the script's "once a day"; more never counts more builds than there were pushes. Per
    /// month, like the rest; the dollars cover the priced projects only (`complete` says whether all).
    func whatIf(perDay: Int) -> (builds: Double, usd: Double, complete: Bool) {
        let k = days > 0 ? 30 / days : 1
        var builds = 0.0, usd = 0.0, complete = true
        for r in projects where r.pushes > 0 {
            let b = min(r.pushes, r.activeDays * Double(max(1, perDay))) * k
            builds += b
            if let p = r.usdPerBuild { usd += b * p } else { complete = false }
        }
        return (builds, usd, complete)
    }
}

struct LedgerReport: Decodable {
    struct SkippedPush: Decodable { let day: String; let sha: String
        init(from decoder: Decoder) throws { let l = Lax(decoder); day = l.str("day") ?? ""; sha = l.str("sha") ?? "" }
    }
    struct DayCount: Decodable { let day: String; let n: Int
        init(from decoder: Decoder) throws { let l = Lax(decoder); day = l.str("day") ?? ""; n = Int(max(0, min(l.num("n") ?? 0, 1e9))) }
    }
    struct Row: Decodable, Identifiable {
        let platform: String, name: String, unit: String, offDay: String?
        let basis: String?, problem: String?
        let pushes: Double, builds: Double, skipped: Double
        let avgBuildMinutes: Double?, usdPerBuild: Double?, priceSource: String?
        let savedMinutes: Double?, savedUsd: Double?
        let skippedPushes: [SkippedPush]
        /// All skipped pushes by day; empty from an older script (`skippedPushes` holds 20 at most).
        let skippedDays: [DayCount]
        var id: String { platform + "/" + name }

        init(from decoder: Decoder) throws {
            let l = Lax(decoder)
            guard let n = l.str("name"), !n.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a row without a name"))
            }
            let plat = l.str("platform") ?? "vercel"
            name = n; platform = plat
            unit = l.str("unit") ?? (plat == "render" ? "pipeline minutes" : "build minutes")
            offDay = l.str("offDay"); basis = l.str("basis"); problem = l.str("problem")
            pushes = l.num("pushes") ?? 0; builds = l.num("builds") ?? 0; skipped = l.num("skipped") ?? 0
            avgBuildMinutes = l.num("avgBuildMinutes"); usdPerBuild = l.num("usdPerBuild"); priceSource = l.str("priceSource")
            savedMinutes = l.num("savedMinutes"); savedUsd = l.num("savedUsd")
            skippedPushes = l.list("skippedPushes")
            skippedDays = l.list("skippedDays")
        }
    }
    let since: String?, days: Double, method: String
    let projects: [Row]
    let skipped: Double, pushes: Double, builds: Double
    let usd: Double?, builtUsd: Double?, vercelMinutes: Double, renderMinutes: Double, usdComplete: Bool

    init(from decoder: Decoder) throws {
        let l = Lax(decoder), t = l.sub("total")
        since = l.str("since"); days = l.num("days") ?? 0; method = l.str("method") ?? ""
        projects = l.list("projects")
        skipped = t.num("skipped") ?? 0; pushes = t.num("pushes") ?? 0; builds = t.num("builds") ?? 0
        usd = t.num("usd"); builtUsd = t.num("builtUsd")
        vercelMinutes = t.num("vercelMinutes") ?? 0; renderMinutes = t.num("renderMinutes") ?? 0
        usdComplete = t.bool("usdComplete") ?? true
    }

    /// Something was turned off here: there is a ledger to show.
    var hasStarted: Bool { since != nil }

    /// Per day for the share card: what builds would have cost (skipped + built) and what the
    /// builds that ran cost. Only after a whole day and with a price.
    var perDay: (before: Double, after: Double)? {
        // A missing price of the built ones is not $0: "after" would look free and the saving 100 %.
        // Both sums cover the priced projects only, so a partial price list still compares like with like.
        guard days >= 1, let usd, usd > 0, let built = builtUsd else { return nil }
        return ((usd + built) / days, built / days)
    }

    /// Every skipped build has a known duration; otherwise the minutes are a floor, not a total
    /// (a project without a measured build yet counts 0 in the script's sum).
    var minutesComplete: Bool { projects.allSatisfy { $0.skipped == 0 || $0.savedMinutes != nil } }
    private var minutesTotal: Double { vercelMinutes + renderMinutes }

    /// What was saved in a few words: dollars when priced, else minutes; nil when nothing is known
    /// yet (nothing skipped, or skipped builds of unknown duration), never "≈ 0 minutes".
    var savedAmount: String? {
        guard skipped > 0 else { return nil }
        if let usd, usd > 0 { return SavingsFormat.usdShort(usd) }
        guard minutesTotal > 0 else { return nil }
        return SavingsFormat.minutes(minutesTotal) + " " + L("minutes", "Minuten")
    }

    /// The folded Savings line: "Savings ≈ $4.20".
    var foldedTitle: String { L("Savings", "Ersparnis") + (savedAmount.map { " " + $0 } ?? "") }

    /// The headline of the ledger.
    var headline: String {
        if skipped == 0 { return L("Nothing skipped yet – every push was built", "Noch nichts übersprungen – jeder Push wurde gebaut") }
        if let a = savedAmount { return L("\(a) saved", "\(a) gespart") }
        let n = SavingsFormat.count(skipped)
        return L("\(counted(n, "build", "builds")) skipped, duration not known yet", "\(counted(n, "Build", "Builds")) übersprungen, Dauer noch unbekannt")
    }

    /// The banner line in the main window.
    var bannerText: String {
        let since = SavingsFormat.day(self.since), n = SavingsFormat.count(skipped)
        guard let a = savedAmount else {
            return skipped == 0
                ? L("Auto-deploy off since \(since) · nothing skipped yet", "Auto-Deploy aus seit \(since) · noch nichts übersprungen")
                : L("\(counted(n, "build", "builds")) skipped since \(since) · duration not known yet", "\(counted(n, "Build", "Builds")) übersprungen seit \(since) · Dauer noch unbekannt")
        }
        return L("\(a) saved since \(since) · \(counted(n, "build", "builds")) skipped", "\(a) gespart seit \(since) · \(counted(n, "Build", "Builds")) übersprungen")
    }
}

// MARK: - Loading (shared by the banner, Settings and the sheet)

@MainActor
final class SavingsModel: ObservableObject {
    static let shared = SavingsModel()

    @Published var simulation: SimulateReport?
    @Published var ledger: LedgerReport?
    @Published var loadingSimulation = false
    @Published var loadingLedger = false
    @Published var simulationError: String?
    @Published var ledgerError: String?
    @Published var simulatedAt: Date?
    @Published var ledgerAt: Date?

    private let defaults = UserDefaults.standard

    /// The last answers, as files in Application Support (0600: they name projects): with every skipped
    /// push they grow too big for the preferences, which are read whole on the main thread.
    nonisolated static var simulationURL: URL { AppDirs.support.appendingPathComponent("savings-simulation.json") }
    nonisolated static var ledgerURL: URL { AppDirs.support.appendingPathComponent("savings-ledger.json") }

    private init() {
        // The last answers stay for the next start: both take many API calls. The times are small
        // and read at once (`refreshLedgerIfOld` needs them); the reports are decoded off the main thread.
        let s = defaults.double(forKey: "savingsSimulationAt"), g = defaults.double(forKey: "savingsLedgerAt")
        simulatedAt = s > 0 ? Date(timeIntervalSince1970: s) : nil
        ledgerAt = g > 0 ? Date(timeIntervalSince1970: g) : nil
        Self.moveOutOfDefaults(defaults)
        Task.detached(priority: .utility) {
            let sim = (try? Data(contentsOf: Self.simulationURL)).flatMap { try? JSONDecoder().decode(SimulateReport.self, from: $0) }
            let led = (try? Data(contentsOf: Self.ledgerURL)).flatMap { try? JSONDecoder().decode(LedgerReport.self, from: $0) }
            await MainActor.run {
                // A load that finished meanwhile is newer.
                let m = SavingsModel.shared
                if m.simulation == nil { m.simulation = sim }
                if m.ledger == nil { m.ledger = led }
            }
        }
    }

    /// Older versions kept both reports in the preferences: moved once into the files.
    nonisolated static func moveOutOfDefaults(_ d: UserDefaults) {
        for (key, url) in [("savingsSimulation", simulationURL), ("savingsLedger", ledgerURL)] {
            guard let data = d.data(forKey: key) else { continue }
            if !FileManager.default.fileExists(atPath: url.path) { save(data, to: url) }
            if FileManager.default.fileExists(atPath: url.path) { d.removeObject(forKey: key) }
        }
    }
    nonisolated static func save(_ data: Data, to url: URL) {
        do { try PrivateFile.write(data, to: url) }
        catch { Log.write("savings: report not saved (\(error.localizedDescription))") }
    }

    /// When the running simulation started (for "running for 40 s"); nil when none runs.
    @Published var simulationStartedAt: Date?
    private var simulationTask: Task<Void, Never>?
    /// Stops a running simulation; the last result stays.
    func cancelSimulation() { simulationTask?.cancel() }

    func loadSimulation(days: Int = 30) async {
        guard !loadingSimulation else { return }
        // Set before the task exists: two quick calls (two clicks, window opening plus "Recalculate") must not
        // both pass the guard and run two expensive simulations, one of which "Cancel" could not stop.
        loadingSimulation = true; simulationStartedAt = Date()
        let t = Task { await runSimulation(days: days) }
        simulationTask = t
        await t.value
        // Only this call's own handle: a newer call may have stored its task in the meantime.
        if simulationTask == t { simulationTask = nil }
    }

    private func runSimulation(days: Int) async {
        defer { loadingSimulation = false; simulationStartedAt = nil }
        do {
            let data = try await Tool.run(["simulate", "--json", "--days", "\(days)"], timeout: 300)
            simulation = try Self.decode(SimulateReport.self, data, what: "simulate")
            simulationError = nil; simulatedAt = Date()
            Self.save(data, to: Self.simulationURL); defaults.set(Date().timeIntervalSince1970, forKey: "savingsSimulationAt")
        } catch is CancellationError {
        } catch { simulationError = error.localizedDescription }
    }

    func loadLedger() async {
        guard !loadingLedger else { return }
        loadingLedger = true; defer { loadingLedger = false }
        do {
            let data = try await Tool.run(["ledger", "--json"], timeout: 300)
            ledger = try Self.decode(LedgerReport.self, data, what: "ledger")
            ledgerError = nil; ledgerAt = Date()
            if let l = ledger { noteMilestone(l); Achievements.note(l, defaults: defaults) }
            Self.save(data, to: Self.ledgerURL); defaults.set(Date().timeIntervalSince1970, forKey: "savingsLedgerAt")
        } catch is CancellationError {
        } catch { ledgerError = error.localizedDescription }
    }

    /// The part of a goal the saved dollars reach, 0…1; nil without a goal or a price.
    nonisolated static func goalShare(saved: Double?, goal: Double) -> Double? {
        guard goal > 0, goal.isFinite, let s = saved else { return nil }
        return min(1, max(0, s / goal))
    }
    /// Dollar marks worth a word (FEA-099): $10, 25, 50, 100, 250, 500, 1000, then every 1000.
    nonisolated static func milestone(saved: Double) -> Double? {
        let marks: [Double] = [10, 25, 50, 100, 250, 500, 1000]
        if saved >= 2000 { return (saved / 1000).rounded(.down) * 1000 }
        return marks.last { saved >= $0 }
    }
    /// The highest mark said so far is kept; the first read only notes where it stands, so an
    /// old ledger does not announce itself.
    private func noteMilestone(_ l: LedgerReport) {
        let key = "savingsMilestone"
        guard !demoMode, let usd = l.usd, usd > 0, let m = Self.milestone(saved: usd) else { return }
        let first = defaults.object(forKey: key) == nil
        guard first || m > defaults.double(forKey: key) else { return }
        // A mark is spent only when it can be seen; with the window in front it waits for later.
        guard first || Notify.wouldShow else { return }
        defaults.set(m, forKey: key)
        guard !first else { return }
        let since = SavingsFormat.day(l.since)
        Notify.post(L("\(SavingsFormat.usdShort(m)) saved", "\(SavingsFormat.usdShort(m)) gespart"),
                    L("Since auto-deploy went off on \(since): \(SavingsFormat.usdShort(usd)) in builds that did not run.",
                      "Seit Auto-Deploy am \(since) aus ist: \(SavingsFormat.usdShort(usd)) an Builds, die nicht liefen."))
    }
    private var demoMode: Bool { defaults.bool(forKey: "demoMode") }

    /// The ledger by itself once a week (it pages through GitHub and asks each platform per
    /// project); opening the ledger or "Estimate again" reads it any time. Not with less than a
    /// fifth of GitHub's hourly budget left.
    /// The last GitHub budget the store saw, for the ledger that is opened later.
    var lastBudget: Store.Budget?
    /// Whether the budget leaves room for the many calls of a ledger run (not with under a fifth left).
    nonisolated static func budgetAllows(_ b: Store.Budget?) -> Bool {
        guard let b, b.limit > 0 else { return true }
        return Double(b.remaining) >= Double(b.limit) * 0.2
    }
    func refreshLedgerIfOld(budget: Store.Budget?) async {
        lastBudget = budget
        if !Self.ledgerDue(at: ledgerAt, budget: budget) { return }
        await loadLedger()
    }
    nonisolated static func ledgerDue(at: Date?, budget: Store.Budget?, now: Date = Date()) -> Bool {
        if let at, now.timeIntervalSince(at) < 7 * 24 * 3600 { return false }
        if let b = budget, b.limit > 0, Double(b.remaining) < Double(b.limit) * 0.2 { return false }
        return true
    }

    nonisolated static func decode<T: Decodable>(_ type: T.Type, _ data: Data, what: String) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            Log.write("deploys \(what): unexpected answer (\(error)); it began: \(String(decoding: data.prefix(300), as: UTF8.self))")
            throw ToolError(message: L("Unexpected answer from deploys \(what) – details in the log.",
                                       "Unerwartete Antwort von deploys \(what) – Details im Log."))
        }
    }
}

// MARK: - Formatting

enum SavingsFormat {
    static func usd(_ v: Double?) -> String {
        guard let v else { return "–" }
        return "≈ " + uiMoney(v)
    }
    static func usdShort(_ v: Double?) -> String {
        guard let v else { return "–" }
        return "≈ " + uiMoney(v, digits: v >= 100 ? 0 : 2)
    }
    /// The slider's result. `usdShort` brings its own "≈"; with no priced project a sum of 0 would read as "costs nothing".
    static func whatIfLine(builds: Double, usd: Double, complete: Bool) -> String {
        let n = count(builds.rounded())
        if !complete && usd == 0 { return L("\(n) builds a month, price unknown", "\(n) Builds im Monat, Preis unbekannt") }
        return L("\(usdShort(usd)) a month, \(n) builds", "\(usdShort(usd)) im Monat, \(n) Builds")
            + (complete ? "" : L(" (priced projects only)", " (nur Projekte mit Preis)"))
    }
    static func minutes(_ v: Double?) -> String {
        guard let v else { return "–" }
        return "≈ " + uiInt(Int(v.rounded()))
    }
    /// "≈ 2.5" (one decimal at most), with a suffix such as " min".
    static func approx(_ v: Double?, suffix: String = "") -> String {
        guard let v else { return "–" }
        return "≈ " + uiNumber(v, digits: 0...1) + suffix
    }
    static func count(_ v: Double) -> String {
        v == v.rounded() ? uiInt(Int(v)) : uiNumber(v, digits: 1...1)
    }
    /// "build minutes" / "pipeline minutes" in the reader's language.
    static func unit(_ u: String) -> String {
        u.hasPrefix("pipeline") ? L("pipeline minutes", "Pipeline-Minuten") : L("build minutes", "Build-Minuten")
    }
    /// "2026-01-20" as a date in words, the same day everywhere: read and written in UTC, so a Mac
    /// west of UTC does not show the 19th.
    /// The script's method in German for the two texts it has (simulation, ledger); a text the app
    /// does not know is shown as the script wrote it, so the German window never says something else.
    static func methodGerman(_ method: String) -> String {
        let price = "Jeder Build kostet den Schnitt des Projekts: Minuten aus den letzten fertigen Builds (bis zu 20), Dollar aus Vercels Abrechnung pro Build (7 Tage), sonst aus dem Minutenpreis des Teams, sonst aus DEPLOYS_VERCEL_USD_PER_MIN / DEPLOYS_RENDER_USD_PER_MIN."
        if method.isEmpty || method.hasPrefix("Estimate. Pushes to the deploy branch") {
            return "Schätzung. Jeder Push auf den Deploy-Branch im Zeitraum zählt als ein Build (GitHub-Aktivität; wo Pushes fehlen, Commits, eine Obergrenze). "
                + price + " „1× am Tag“ zählt einen Build an jedem Tag mit Push. Pro Monat = Zeitraum auf 30 Tage hochgerechnet."
        }
        if method.hasPrefix("Estimate. Since auto-deploy was turned off") {
            return "Schätzung. Seit Auto-Deploy aus ist, zählt jeder Push auf den Deploy-Branch, dessen Commit nie gebaut wurde, als gesparter Build (GitHub-Aktivität; wo Pushes fehlen, Commits, eine Obergrenze). " + price
        }
        return method
    }

    /// Made once: the ledger asks for every skipped push.
    private static let dayParser: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    static func day(_ s: String?) -> String {
        guard let s else { return "–" }
        guard let d = dayParser.date(from: s) else { return s }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = TimeZone(identifier: "UTC")!
        style.locale = uiLocale
        return d.formatted(style)
    }
    static func name(_ n: String) -> String { Demo.mask(n) }
    static func problem(_ p: String) -> String {
        if p.hasPrefix("GitHub") { return L("GitHub could not be read (is gh logged in?)", "GitHub nicht lesbar (ist gh angemeldet?)") }
        if p.hasPrefix("no GitHub repo") { return L("no GitHub repo and branch known", "kein GitHub-Repo und Branch bekannt") }
        if p.hasPrefix("no finished build") { return L("no finished build to measure", "kein fertiger Build zum Messen") }
        return p
    }
    static func basis(_ b: String?) -> String? {
        b == "commits" ? L("commits counted (GitHub pushes not readable): an upper bound",
                           "Commits gezählt (GitHub-Pushes nicht lesbar): eine Obergrenze") : nil
    }
}

// MARK: - The two hooks

/// "1 build", "≈ 3 builds": the word that fits a formatted count ("1" is the only singular).
private func counted(_ formatted: String, _ one: String, _ other: String) -> String { formatted + " " + (formatted == "1" ? one : other) }

/// Nothing saved yet: under a minute and no skipped build. Then the app says so plainly.
private func nothingSaved(_ l: LedgerReport) -> Bool { l.vercelMinutes + l.renderMinutes < 1 && l.skipped < 1 && (l.usd ?? 0) < 0.01 }

struct SavingsEntry: View {
    @ObservedObject var store: Store
    @ObservedObject private var model = SavingsModel.shared
    @AppStorage("savingsBannerDismissed") private var dismissed = false
    /// Folded to one slim line; remembered between launches (the "Savings" bar is always there once auto-deploy was off).
    @AppStorage(SavingsEntry.collapsedKey) private var collapsed = true
    static let collapsedKey = "savingsBannerCollapsed"
    @State private var sheet: SavingsSheet.Tab?
    @Environment(\.colorSchemeContrast) private var contrast

    private var items: [Item] { Platform.allCases.flatMap { store.items[$0] ?? [] } }
    /// Auto-deploy was turned off here at least once.
    private var everOff: Bool { store.costs?.offDay != nil || model.ledger?.hasStarted == true }

    var body: some View {
        Group {
            if let l = model.ledger, l.hasStarted {
                ledgerLine(l)
            } else if everOff {
                // Only after it was turned off here: someone who never had it on has nothing to see.
                bar(icon: "chart.line.downtrend.xyaxis", text: L("Auto-deploy is off. See what it saved so far.",
                                                                "Auto-Deploy ist aus. Sieh nach, was es bisher gespart hat."),
                    button: L("Ledger …", "Bilanz …")) { sheet = .ledger }
            } else if !dismissed, items.contains(where: { $0.auto }) {
                bar(icon: "sparkles", text: L("What does auto-deploy cost you? Simulate it before you switch anything off.",
                                              "Was kostet dich Auto-Deploy? Simuliere es, bevor du etwas ausschaltest."),
                    button: L("Simulate …", "Simulieren …"), close: { dismissed = true }) { sheet = .simulator }
            }
        }
        .sheet(item: $sheet) { tab in SavingsSheet(start: tab) }
        .task(id: everOff) { if everOff { await model.refreshLedgerIfOld(budget: store.githubBudget) } }
        // A menu-bar app runs for weeks: the weekly balance is looked at again whenever the app comes forward (IDEEN-11 166).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if everOff { Task { await model.refreshLedgerIfOld(budget: store.githubBudget) } }
        }
    }

    private func ledgerLine(_ l: LedgerReport) -> some View {
        // No green bar while nothing is saved (or its size is not known yet).
        // The ledger is read weekly: an older one says how old it is.
        let age = model.ledgerAt.flatMap { Self.age($0) }
        return bar(icon: "leaf", text: l.bannerText + (age.map { " · " + $0 } ?? ""), button: L("Ledger …", "Bilanz …"), neutral: l.savedAmount == nil, folded: l.foldedTitle, figures: figures(l, age: age),
                   refresh: age == nil ? nil : { Task { await model.loadLedger() } }) { sheet = .ledger }
    }

    /// "≈ $4.20 saved since 3 Nov · 12 builds skipped" with both figures opening a popover; nil while no amount is known.
    /// "as of 5 days ago"; nil for a reading of today.
    nonisolated static func age(_ at: Date, now: Date = Date()) -> String? {
        let days = Int(now.timeIntervalSince(at) / 86400)
        guard days >= 1 else { return nil }
        return L("as of \(plural(days, "day", "days")) ago", "Stand vor \(plural(days, "Tag", "Tagen"))")
    }

    private func figures(_ l: LedgerReport, age: String?) -> AnyView? {
        guard let a = l.savedAmount else { return nil }
        let since = SavingsFormat.day(l.since), n = SavingsFormat.count(l.skipped)
        return AnyView(HStack(spacing: 4) {
            FigureButton(title: a, lines: SavingsDetail.amountLines(l))
            Text(L("saved since \(since) ·", "gespart seit \(since) ·")).font(.callout)
            FigureButton(title: L(counted(n, "build", "builds"), counted(n, "Build", "Builds")),
                         lines: SavingsDetail.skippedLines(l, mask: { Demo.mask($0) }))
            Text(L("skipped", "übersprungen")).font(.callout)
            if let age { Text("· " + age).font(.callout).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .contain))
    }

    private func bar(icon: String, text: String, button: String, neutral: Bool = false, folded: String? = nil, figures: AnyView? = nil, close: (() -> Void)? = nil, refresh: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        let title = folded ?? L("Savings", "Ersparnis")
        let mark = Image(systemName: icon).foregroundStyle(neutral ? Color.secondary : Color.good).accessibilityHidden(true)
        return HStack(spacing: 8) {
            // Folded, the whole line opens it; open, the line holds buttons of its own.
            Button { collapsed.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down").foregroundStyle(.secondary).frame(width: 10)
                    if collapsed {
                        mark
                        Text(title).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(collapsed ? L("Show the savings line", "Ersparnis-Zeile zeigen") : L("Fold the savings line", "Ersparnis-Zeile einklappen"))
            .accessibilityLabel(collapsed ? title : L("Fold the savings line", "Ersparnis-Zeile einklappen"))
            .accessibilityHint(collapsed ? L("Show the savings line", "Ersparnis-Zeile zeigen") : "")
            .accessibilityValue(collapsed ? L("folded", "eingeklappt") : L("shown", "sichtbar"))
            if !collapsed {
                mark
                if let figures { figures } else { Text(text).font(.callout) }
                Spacer()
                // An old reading ("as of 4 days ago") can be read again at once (IDEEN-NACHTRAG 12).
                if let refresh {
                    if model.loadingLedger { ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt")) }
                    else { Button(L("Recalculate", "Neu berechnen"), action: refresh).buttonStyle(.link)
                        .help(L("Reads the ledger again now; it takes a moment.", "Liest die Bilanz jetzt neu; das dauert einen Moment.")) }
                }
                Button(button, action: action).buttonStyle(.link)
            }
            if let close, !collapsed {
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background((neutral ? Color.secondary : Color.good).opacity(contrast == .increased ? 0.2 : 0.08))
    }
}

/// Settings > Costs: the way to the simulator and the ledger at any time.
struct SavingsLink: View {
    @ObservedObject private var model = SavingsModel.shared
    @State private var sheet: SavingsSheet.Tab?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Savings", "Ersparnis"))
                Text(L("Estimate what auto-deploy costs, and what turning it off saved.",
                       "Schätzt, was Auto-Deploy kostet und was das Ausschalten gespart hat."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Simulator …", "Simulator …")) { sheet = .simulator }
            Button(L("Ledger …", "Bilanz …")) { sheet = .ledger }
        }
        .sheet(item: $sheet) { tab in SavingsSheet(start: tab) }
    }
}

// MARK: - The sheet

struct SavingsSheet: View {
    enum Tab: String, Identifiable, CaseIterable { case simulator, ledger; var id: String { rawValue } }
    @State private var tab: Tab
    @Environment(\.dismiss) private var dismiss

    init(start: Tab) { _tab = State(initialValue: start) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker(L("Savings view", "Ersparnis-Ansicht"), selection: $tab) {
                    Text(L("Simulator", "Simulator")).tag(Tab.simulator)
                    Text(L("Ledger", "Bilanz")).tag(Tab.ledger)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            ScrollView {
                switch tab {
                case .simulator: SimulatorView()
                case .ledger: LedgerView(showSimulator: { tab = .simulator })
                }
            }
        }
        .frame(minWidth: 640, idealWidth: 700, minHeight: 500, idealHeight: 600)
    }
}

/// "How this is estimated", folded away, and the state of the last load.
private struct EstimateFooter: View {
    enum Kind { case simulator, ledger }
    let kind: Kind
    let method: String
    let at: Date?
    let loading: Bool
    let reload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DisclosureGroup(L("How this is estimated", "Wie das geschätzt wird")) {
                Text(L(method.isEmpty ? "Pushes on the deploy branch times the average build of each project." : method,
                       SavingsFormat.methodGerman(method)))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            HStack {
                if let at {
                    Text(L("Estimated ", "Geschätzt ") + at.formatted(Date.RelativeFormatStyle(presentation: .named, locale: uiLocale)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Estimate again", "Neu schätzen"), action: reload).disabled(loading)
            }
        }
    }
}

// MARK: - Simulator

struct SimulatorView: View {
    @ObservedObject private var model = SavingsModel.shared
    @AppStorage("savingsDays") private var days = 30
    @AppStorage("whatIfPerDay") private var perDay = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let s = model.simulation {
                report(s)
            } else if model.loadingSimulation {
                loading
            } else {
                start
            }
            if let e = model.simulationError { ErrorText(e) }
            if model.simulation != nil {
                // The look-back can be changed after a result too, not only at the start (IDEEN-11 167).
                Picker(L("Look back", "Zurückschauen"), selection: $days) {
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text(L("\($0) days", "\($0) Tage")).tag($0) }
                }
                .frame(width: 220).disabled(model.loadingSimulation)
            }
            if let s = model.simulation {
                EstimateFooter(kind: .simulator, method: s.method, at: model.simulatedAt, loading: model.loadingSimulation) {
                    Task { await model.loadSimulation(days: days) }
                }
                if model.loadingSimulation { HStack { Spacer(); SimulationProgress(model: model) } }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("What would auto-deploy cost?", "Was würde Auto-Deploy kosten?")).font(.title2.weight(.semibold))
            Text(L("Counts the pushes to each project's deploy branch on GitHub and prices each as one build, at the project's average. Nothing is changed.",
                   "Zählt die Pushes auf den Deploy-Branch jedes Projekts auf GitHub und rechnet jeden als einen Build zum Durchschnitt des Projekts. Es wird nichts geändert."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker(L("Look back", "Zurückschauen"), selection: $days) {
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text(L("\($0) days", "\($0) Tage")).tag($0) }
                }
                .frame(width: 220)
                Button(L("Simulate", "Simulieren")) { Task { await model.loadSimulation(days: days) } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    /// A slider: deploying up to N times a day, between once a day and every push.
    @ViewBuilder private func whatIf(_ s: SimulateReport) -> some View {
        let w = s.whatIf(perDay: perDay)
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L("What if: up to \(perDay)× a day", "Was wäre, wenn: bis zu \(perDay)× am Tag")).font(.callout)
                Slider(value: Binding(get: { Double(perDay) }, set: { perDay = Int($0.rounded()) }), in: 1...8, step: 1)
                    .frame(width: 180)
                    .accessibilityLabel(L("Deploys a day", "Deploys am Tag")).accessibilityValue("\(perDay)")
            }
            Text(SavingsFormat.whatIfLine(builds: w.builds, usd: w.usd, complete: w.complete))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private var loading: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            Text(L("Counting pushes and measuring builds … (this takes a minute)", "Zähle Pushes und messe Builds … (das dauert eine Minute)"))
                .foregroundStyle(.secondary)
            SimulationProgress(model: model)
        }
    }

    @ViewBuilder private func report(_ s: SimulateReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Estimate from the last \(Int(s.days)) days, per month", "Schätzung aus den letzten \(Int(s.days)) Tagen, pro Monat"))
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 28) {
                headline(L("Auto-deploy would cost", "Auto-Deploy würde kosten"), s.autoMonth, color: .red)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                headline(L("Deploying once a day", "Einmal am Tag deployen"), s.dailyMonth, color: Color.good)
            }
            if let d = s.savingMonth.usd, d > 0 {
                Text(L("\(SavingsFormat.usdShort(d)) a month less", "\(SavingsFormat.usdShort(d)) im Monat weniger"))
                    .font(.title3.weight(.semibold)).foregroundStyle(Color.good)
            }
            whatIf(s)
            if !s.usdComplete {
                Text(L("Some projects have no price yet (Render has no billing API: set DEPLOYS_RENDER_USD_PER_MIN). Their minutes count, their dollars do not.",
                       "Manche Projekte haben noch keinen Preis (Render hat keine Abrechnungs-API: DEPLOYS_RENDER_USD_PER_MIN setzen). Ihre Minuten zählen, ihre Dollar nicht."))
                    .font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
            }
        }
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Text(L("Project", "Projekt")); Text(L("Pushes/day", "Pushes/Tag")); Text(L("Build", "Build"))
                Text(L("Auto-deploy", "Auto-Deploy")); Text(L("Once a day", "1× am Tag"))
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Divider().gridCellUnsizedAxes(.horizontal)
            if s.projects.isEmpty {
                Text(L("No pushes in this time, so nothing to compare. Pick a longer time, or check that GitHub (gh) is logged in.",
                       "Keine Pushes in dieser Zeit, also nichts zu vergleichen. Wähle eine längere Zeit oder prüfe, ob GitHub (gh) angemeldet ist."))
                    .foregroundStyle(.secondary)
            }
            ForEach(s.projects) { r in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(SavingsFormat.name(r.name)).lineLimit(1)
                            Text(providerLabel(r.platform)).font(.caption2).foregroundStyle(.secondary)
                            if !r.auto { Text(L("off", "aus")).font(.caption2).foregroundStyle(Color.good) }
                        }
                        if let p = r.problem { Text(SavingsFormat.problem(p)).font(.caption2).foregroundStyle(Color.warningText) }
                        else if let b = SavingsFormat.basis(r.basis) { Text(b).font(.caption2).foregroundStyle(.secondary) }
                    }
                    // VoiceOver reads the row as one sentence, not five loose cells.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([rowSentence(r), r.problem.map(SavingsFormat.problem) ?? SavingsFormat.basis(r.basis)]
                        .compactMap { $0 }.joined(separator: ". "))
                    Text(SavingsFormat.approx(r.pushesPerDay)).monospacedDigit().accessibilityHidden(true)
                    Text(SavingsFormat.approx(r.avgBuildMinutes, suffix: " min")).monospacedDigit().accessibilityHidden(true)
                    amount(r.autoMonth, unit: r.unit).accessibilityHidden(true)
                    amount(r.dailyMonth, unit: r.unit).accessibilityHidden(true)
                }
            }
        }
        .font(.callout)
    }

    private func rowSentence(_ r: SimulateReport.Row) -> String {
        L("\(SavingsFormat.name(r.name)), \(providerLabel(r.platform))\(r.auto ? "" : ", auto-deploy off"): \(SavingsFormat.approx(r.pushesPerDay)) pushes a day, builds of \(SavingsFormat.approx(r.avgBuildMinutes, suffix: " min")); auto-deploy \(SavingsFormat.usd(r.autoMonth.usd)) a month, once a day \(SavingsFormat.usd(r.dailyMonth.usd))",
          "\(SavingsFormat.name(r.name)), \(providerLabel(r.platform))\(r.auto ? "" : ", Auto-Deploy aus"): \(SavingsFormat.approx(r.pushesPerDay)) Pushes am Tag, Builds von \(SavingsFormat.approx(r.avgBuildMinutes, suffix: " min")); Auto-Deploy \(SavingsFormat.usd(r.autoMonth.usd)) im Monat, einmal am Tag \(SavingsFormat.usd(r.dailyMonth.usd))")
    }

    private func headline(_ title: String, _ a: SavingsAmount, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(SavingsFormat.usdShort(a.usd)).font(.largeTitle.weight(.bold).monospacedDigit()).foregroundStyle(color)
            Text(minutesLine(a)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func minutesLine(_ a: SavingsAmount) -> String {
        var parts: [String] = []
        if let v = a.vercelMinutes, v > 0 { parts.append(SavingsFormat.minutes(v) + " " + L("Vercel build minutes", "Vercel-Build-Minuten")) }
        if let r = a.renderMinutes, r > 0 { parts.append(SavingsFormat.minutes(r) + " " + L("Render pipeline minutes", "Render-Pipeline-Minuten")) }
        if let b = a.builds { let c = SavingsFormat.count(b); parts.append("≈ " + L(counted(c, "build", "builds"), counted(c, "Build", "Builds"))) }
        return parts.joined(separator: " · ")
    }

    private func amount(_ a: SavingsAmount, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(SavingsFormat.usd(a.usd)).monospacedDigit()
            Text(SavingsFormat.minutes(a.minutes) + " " + SavingsFormat.unit(unit)).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// How long the simulation runs so far, and a way to stop it (the last result stays).
private struct SimulationProgress: View {
    @ObservedObject var model: SavingsModel
    var body: some View {
        if let start = model.simulationStartedAt {
            TimelineView(.periodic(from: start, by: 1)) { ctx in
                Text(L("\(Int(ctx.date.timeIntervalSince(start))) s", "\(Int(ctx.date.timeIntervalSince(start))) s"))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(L("Simulation running", "Simulation läuft")).accessibilityHidden(false).font(.caption).foregroundStyle(.secondary)
            Button(L("Cancel", "Abbrechen")) { model.cancelSimulation() }
        }
    }
}

// MARK: - Ledger

struct LedgerView: View {
    let showSimulator: () -> Void
    @ObservedObject private var model = SavingsModel.shared
    @State private var sharing = false
    @AppStorage("savingsGoal") private var savingsGoal = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let l = model.ledger, l.hasStarted {
                report(l)
            } else if model.loadingLedger {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                    Text(L("Counting the pushes that did not build …", "Zähle die Pushes, die nicht gebaut haben …")).foregroundStyle(.secondary)
                }
            } else if model.ledger != nil {
                notStarted
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("What did turning off auto-deploy save?", "Was hat das Ausschalten von Auto-Deploy gespart?")).font(.title2.weight(.semibold))
                    Text(L("Counts the pushes since then that did not build, at each project's average build.",
                           "Zählt die Pushes seitdem, die nicht gebaut haben, zum durchschnittlichen Build jedes Projekts."))
                        .foregroundStyle(.secondary)
                    Button(L("Show the ledger", "Bilanz zeigen")) { Task { await model.loadLedger() } }.buttonStyle(.borderedProminent)
                }
            }
            if let e = model.ledgerError { ErrorText(e) }
            if let l = model.ledger {
                EstimateFooter(kind: .ledger, method: l.method, at: model.ledgerAt, loading: model.loadingLedger) {
                    Task { await model.loadLedger() }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Opening the ledger reads it again when the last answer is older than half a day
        // (the automatic run is weekly, see refreshLedgerIfOld).
        .task { if let at = model.ledgerAt, Date().timeIntervalSince(at) > 12 * 3600, SavingsModel.budgetAllows(model.lastBudget) { await model.loadLedger() } }
    }

    /// A goal of the person's own (FEA-013): how far the dollars saved since the start have come.
    @ViewBuilder private func goal(_ l: LedgerReport) -> some View {
        HStack(spacing: 8) {
            Text(L("Goal (USD)", "Ziel (USD)")).font(.callout)
            TextField(L("Goal", "Ziel"), value: $savingsGoal, format: .number, prompt: Text("0"))
                .labelsHidden().frame(width: 70).multilineTextAlignment(.trailing)
                .onChange(of: savingsGoal) { _, v in if v < 0 || !v.isFinite { savingsGoal = 0 } }
            if let share = SavingsModel.goalShare(saved: l.usd, goal: savingsGoal) {
                ProgressView(value: share).frame(width: 140)
                    .accessibilityLabel(L("Goal reached to", "Ziel erreicht zu")).accessibilityValue("\(Int(share * 100)) %")
                Text(share >= 1 ? L("reached", "erreicht") : "\(Int(share * 100)) %").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private var notStarted: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Nothing turned off yet", "Noch nichts ausgeschaltet")).font(.title2.weight(.semibold))
            Text(L("The ledger starts on the day auto-deploy is turned off for the first project. The simulator shows what that could save.",
                   "Die Bilanz beginnt am Tag, an dem Auto-Deploy für das erste Projekt ausgeschaltet wird. Der Simulator zeigt, was das sparen könnte."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(L("Open the simulator", "Simulator öffnen"), action: showSimulator)
        }
    }

    @ViewBuilder private func report(_ l: LedgerReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if nothingSaved(l) {
                // A zero is not celebrated in 40 pt green.
                Text(L("Nothing saved yet", "Noch nichts gespart")).font(.title2.weight(.semibold))
                Text(L("It takes a push to a project with auto-deploy off: that build is then skipped and counted here.",
                       "Es braucht einen Push auf ein Projekt mit ausgeschaltetem Auto-Deploy: dieser Build wird dann übersprungen und hier gezählt."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if l.savedAmount == nil {
                // Skipped builds of unknown duration: a sentence, not a 40 pt number.
                Text(bigNumber(l)).font(.title2.weight(.semibold))
            } else {
                Text(bigNumber(l))
                    .font(.system(size: 40, weight: .bold).monospacedDigit()).foregroundStyle(Color.good)
            }
            Text(L("since \(SavingsFormat.day(l.since))", "seit \(SavingsFormat.day(l.since))")).font(.title3).foregroundStyle(.secondary)
            Text(totalsLine(l)).font(.callout).foregroundStyle(.secondary)
            goal(l)
            if !l.usdComplete {
                Text(L("Some skipped builds have no price (Render: set DEPLOYS_RENDER_USD_PER_MIN); their minutes count, their dollars do not.",
                       "Manche übersprungenen Builds haben keinen Preis (Render: DEPLOYS_RENDER_USD_PER_MIN setzen); ihre Minuten zählen, ihre Dollar nicht."))
                    .font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
            }
            if let d = l.perDay, d.before > d.after {
                Button(L("Share the saving …", "Ersparnis teilen …")) { sharing = true }
                    .buttonStyle(.link)
                    .popover(isPresented: $sharing) { SavingShare(before: d.before, after: d.after) }
                    .help(L("Copies a picture and a sentence with your saving, without project names",
                            "Kopiert ein Bild und einen Satz mit deiner Ersparnis, ohne Projektnamen"))
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(l.projects) { r in LedgerRow(row: r) }
            LedgerExportButton(ledger: l)
        }
    }

    /// "≈ $12.40 saved", or the minutes when no build has a price.
    private func bigNumber(_ l: LedgerReport) -> String { l.headline }

    private func totalsLine(_ l: LedgerReport) -> String {
        let s = SavingsFormat.count(l.skipped), p = SavingsFormat.count(l.pushes)
        var parts = [L("≈ \(counted(s, "build", "builds")) skipped of \(counted(p, "push", "pushes"))",
                       "≈ \(counted(s, "Build", "Builds")) übersprungen von \(counted(p, "Push", "Pushes"))")]
        if l.vercelMinutes > 0 { parts.append(SavingsFormat.minutes(l.vercelMinutes) + " " + L("Vercel build minutes", "Vercel-Build-Minuten")) }
        if l.renderMinutes > 0 { parts.append(SavingsFormat.minutes(l.renderMinutes) + " " + L("Render pipeline minutes", "Render-Pipeline-Minuten")) }
        return parts.joined(separator: " · ")
    }
}

private struct LedgerRow: View {
    let row: LedgerReport.Row

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 2) {
                if row.skippedPushes.isEmpty {
                    Text(L("No skipped push yet.", "Noch kein übersprungener Push.")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(row.skippedPushes.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 8) {
                        Text(SavingsFormat.day(p.day)).frame(width: 110, alignment: .leading)
                        Text(p.sha).font(.caption.monospaced())
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                if row.skipped > Double(row.skippedPushes.count) {
                    Text(L("… and \(SavingsFormat.count(row.skipped - Double(row.skippedPushes.count))) earlier",
                           "… und \(SavingsFormat.count(row.skipped - Double(row.skippedPushes.count))) frühere"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let b = SavingsFormat.basis(row.basis) { Text(b).font(.caption2).foregroundStyle(.secondary) }
            }
            .padding(.leading, 4)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(SavingsFormat.name(row.name)).lineLimit(1)
                        Text(providerLabel(row.platform)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(L("off since \(SavingsFormat.day(row.offDay)) · \(SavingsFormat.count(row.skipped)) of \(SavingsFormat.count(row.pushes)) pushes not built",
                           "aus seit \(SavingsFormat.day(row.offDay)) · \(SavingsFormat.count(row.skipped)) von \(SavingsFormat.count(row.pushes)) Pushes nicht gebaut"))
                        .font(.caption).foregroundStyle(.secondary)
                    if let p = row.problem { Text(SavingsFormat.problem(p)).font(.caption2).foregroundStyle(Color.warningText) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(SavingsFormat.usd(row.savedUsd)).monospacedDigit().foregroundStyle(row.savedUsd == nil ? .secondary : .primary)
                    Text(SavingsFormat.minutes(row.savedMinutes) + " " + SavingsFormat.unit(row.unit)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
