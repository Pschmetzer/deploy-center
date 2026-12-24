// Deploy Center — Shortcuts actions for the Mac itself: pause or switch on the load brake (`deploys perf brake`), and
// "Relieve the Mac", which lists what would help and runs it only after the answer in Shortcuts.

import AppIntents
import AppKit

/// The answer of `deploys perf brake … --json`.
struct BrakeState: Decodable, Equatable {
    let paused: Bool
    let minutesLeft: Int?
}

@MainActor enum MacIntentText {
    static func brake(_ s: BrakeState) -> String {
        guard s.paused else { return L("The load brake is on: heavy commands wait while the Mac is overloaded.",
                                       "Die Lastbremse ist an: Schwere Befehle warten, solange der Mac überlastet ist.") }
        let m = s.minutesLeft ?? 0
        return L("The load brake is paused: heavy commands start at once. It is back on in \(m) min.",
                 "Die Lastbremse ist angehalten: Schwere Befehle starten sofort. In \(m) Min. ist sie wieder an.")
    }

    /// Without minutes the session runs until it is ended; a number below 1 counts as none.
    static func startKeepAwake(minutes: Int?) {
        if let m = minutes, m >= 1 { KeepAwake.shared.begin(minutes: m) } else { KeepAwake.shared.begin(.forever) }
    }

    static func keepAwake(minutes: Int?) -> String {
        guard let m = minutes, m >= 1 else { return L("The Mac stays awake until you end it.", "Der Mac bleibt wach, bis du es beendest.") }
        return L("The Mac stays awake for \(m) min.", "Der Mac bleibt \(m) Min. wach.")
    }

    /// What Shortcuts may run: no hints, and no Claude Code session is ended from here (the panel asks for that itself).
    static func runnable(_ plan: [ReliefSuggestion]) -> [ReliefSuggestion] { plan.filter { $0.action != .hint && $0.action != .endSession } }

    /// "• Quit: Xcode – frees about 3.1 GB" lines, or why there is nothing to do.
    static func relief(_ plan: [ReliefSuggestion], load: ReliefLoad?) -> String {
        let run = runnable(plan)
        guard let load else { return L("No fresh reading of the Mac's load yet. Try again in a minute.", "Noch keine frische Messung der Mac-Last. Versuche es in einer Minute erneut.") }
        guard !run.isEmpty else {
            return load.high ? L("The Mac is busy, but nothing idle is left to quit or pause. Open Relieve the Mac for the hints.",
                                 "Der Mac ist ausgelastet, aber es gibt nichts Untätiges mehr zum Beenden oder Pausieren. Öffne „Mac entlasten“ für die Hinweise.")
                             : L("The Mac is not overloaded: nothing to relieve.", "Der Mac ist nicht überlastet: nichts zu entlasten.")
        }
        return run.map { "• " + $0.action.title.replacingOccurrences(of: " …", with: "") + ": " + Demo.mask($0.name) + " – " + $0.frees }.joined(separator: "\n")
    }
}

/// How long the brake stays paused.
enum BrakePause: String, AppEnum {
    case min30, hour1, hour2, hour4
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Duration"
    static let caseDisplayRepresentations: [BrakePause: DisplayRepresentation] = [
        .min30: "30 minutes", .hour1: "1 hour", .hour2: "2 hours", .hour4: "4 hours",
    ]
    var cli: String { switch self { case .min30: return "30m"; case .hour1: return "1h"; case .hour2: return "2h"; case .hour4: return "4h" } }
}

enum Brake {
    static func run(_ args: [String]) async throws -> BrakeState {
        do { return try await Tool.json(["perf", "brake"] + args + ["--json"], as: BrakeState.self, timeout: 20) }
        catch { throw IntentMessage(text: L("The load brake could not be changed: ", "Die Lastbremse ließ sich nicht ändern: ") + error.localizedDescription) }
    }
}

struct PauseBrakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause the load brake"
    static let description = IntentDescription("Lets heavy commands start at once for a while, even when the Mac is busy. It switches itself back on.")
    @Parameter(title: "For", default: .hour1) var duration: BrakePause
    static var parameterSummary: some ParameterSummary { Summary("Pause the load brake for \(\.$duration)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await Brake.run(["pause", duration.cli])
        return .result(dialog: IntentDialog(stringLiteral: MacIntentText.brake(s)))
    }
}

struct ResumeBrakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch the load brake on"
    static let description = IntentDescription("Heavy commands wait again while the Mac is overloaded.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = try await Brake.run(["on"])
        return .result(dialog: IntentDialog(stringLiteral: MacIntentText.brake(s)))
    }
}

/// Keeps the Mac awake, for a number of minutes or until it is ended. Like the weekly report it has no Siri phrase of its
/// own (macOS allows ten): it is in the Shortcuts app and in automations. The lid-closed mode is not offered here.
struct KeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Keep the Mac awake"
    static let description = IntentDescription("Keeps the Mac from sleeping, for the minutes you give or until you end it. Does not keep it awake with the lid closed.")
    @Parameter(title: "Minutes (empty: until ended)", inclusiveRange: (1, 1440)) var minutes: Int?
    static var parameterSummary: some ParameterSummary { Summary("Keep the Mac awake for \(\.$minutes) minutes") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        MacIntentText.startKeepAwake(minutes: minutes)
        return .result(dialog: IntentDialog(stringLiteral: MacIntentText.keepAwake(minutes: minutes)))
    }
}

/// Ends the keep-awake session started in the app or by "Keep the Mac awake".
struct StopKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop keeping the Mac awake"
    static let description = IntentDescription("Ends keeping the Mac awake: it may sleep again.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        KeepAwake.shared.end()
        return .result(dialog: IntentDialog(stringLiteral: L("The Mac may sleep again.", "Der Mac darf wieder schlafen.")))
    }
}

/// Lists what would relieve the Mac now, asks in Shortcuts, and only then runs it, the same way as "Relieve now" in
/// the panel (fresh figures after the answer; only what is still suggested runs).
struct RelieveMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Relieve the Mac"
    static let description = IntentDescription("Lists the idle apps, dev servers and Docker stacks that would free the Mac now, and quits or pauses them after you confirm. Paused processes resume by themselves.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let c = ReliefCenter.shared
        // A fresh reading first: the app may have just been started by this action.
        await PerfMonitor.shared.refresh()
        await PerfMonitor.shared.refreshRuns(force: true)
        await AppQuitter.shared.refreshApps()
        await c.tick()
        await c.replan()
        let chosen = MacIntentText.runnable(c.suggestions)
        let list = MacIntentText.relief(c.suggestions, load: c.load)
        guard !chosen.isEmpty else { return .result(dialog: IntentDialog(stringLiteral: list)) }
        // Cancelling here throws: nothing is quit or paused.
        try await requestConfirmation(result: .result(dialog: IntentDialog(stringLiteral: L("Relieve the Mac now?", "Mac jetzt entlasten?") + "\n" + list)),
                                      confirmationActionName: .go)
        await PerfMonitor.shared.refreshDocker(force: true)
        await PerfMonitor.shared.refreshRuns(force: true)
        await LocalSessionsMonitor.shared.refresh()
        await AppQuitter.shared.refreshApps()
        await c.replan()
        var done = 0, tried = 0
        for s in c.suggestions where chosen.contains(where: { $0.id == s.id && $0.action == s.action }) {
            tried += 1
            if await c.perform(s, s.action) { done += 1 }
        }
        return .result(dialog: IntentDialog(stringLiteral: tried == 0 ? L("Everything changed meanwhile: nothing was done.", "Inzwischen hat sich alles geändert: Nichts wurde getan.")
                                                        : L("Done: \(done) of \(chosen.count).", "Erledigt: \(done) von \(chosen.count).")))
    }
}
