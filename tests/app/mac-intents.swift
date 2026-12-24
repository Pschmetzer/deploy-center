// The Shortcuts actions for the Mac itself (app/MacIntents.swift): the load brake's answer, what "Relieve the Mac" lists.
import Foundation

@MainActor func suite_mac_intents() {
    // The brake: on, and paused with the minutes left.
    expect("mac intents: brake on", MacIntentText.brake(BrakeState(paused: false, minutesLeft: 0))
           .hasPrefix(L("The load brake is on", "Die Lastbremse ist an")), true)
    expect("mac intents: brake paused says the minutes", MacIntentText.brake(BrakeState(paused: true, minutesLeft: 42)).contains("42"), true)
    let decoded = try? JSONDecoder().decode(BrakeState.self, from: Data(#"{"paused":true,"until":1765440000,"minutesLeft":30}"#.utf8))
    expect("mac intents: decodes deploys perf brake --json", decoded == BrakeState(paused: true, minutesLeft: 30), true)

    // Brake.run calls `deploys perf brake <args> --json`; a failing script becomes the action's message.
    let seen = Box<[String]>()
    Tool.testRunner = { args in seen.value = args; return Data(#"{"paused":true,"until":1,"minutesLeft":60}"#.utf8) }
    let r = waitFor { try? await Brake.run(["pause", BrakePause.hour1.cli]) }
    expect("mac intents: brake pause arguments", seen.value ?? [], ["perf", "brake", "pause", "1h", "--json"])
    expect("mac intents: brake pause answer", r?.minutesLeft ?? -1, 60)
    Tool.testRunner = { _ in throw ToolError(message: "no script") }
    let failed = waitFor { () -> String in
        do { _ = try await Brake.run(["on"]); return "no error" } catch let e as IntentMessage { return e.text } catch { return "other" }
    }
    expect("mac intents: a failing script is said", failed.contains("no script"), true)
    Tool.testRunner = nil
    expect("mac intents: durations for the script", [BrakePause.min30, .hour1, .hour2, .hour4].map(\.cli), ["30m", "1h", "2h", "4h"])

    // Relieve the Mac: hints and ending a Claude Code session are never run from Shortcuts.
    func s(_ a: ReliefAction, _ k: ReliefKind, _ name: String) -> ReliefSuggestion {
        ReliefSuggestion(kind: k, action: a, target: name, name: name, detail: "", mb: 1200, cpu: 30)
    }
    let plan = [s(.quitApp, .app, "Editor"), s(.hint, .system, "Spotlight"), s(.endSession, .session, "claude"), s(.pause, .background, "vite")]
    expect("mac intents: runnable leaves out hints and sessions", MacIntentText.runnable(plan).map(\.name), ["Editor", "vite"])
    let text = MacIntentText.relief(plan, load: ReliefLoad(perCore: 2.0))
    expect("mac intents: one line per runnable", text.split(separator: "\n").count, 2)
    expect("mac intents: the line names it", text.contains("Editor") && !text.contains("Spotlight"), true)
    expect("mac intents: no reading yet", MacIntentText.relief(plan, load: nil).contains(L("No fresh reading", "Noch keine frische Messung")), true)
    expect("mac intents: calm Mac", MacIntentText.relief([], load: ReliefLoad(perCore: 0.2)), L("The Mac is not overloaded: nothing to relieve.", "Der Mac ist nicht überlastet: nichts zu entlasten."))
    expect("mac intents: busy but nothing idle", MacIntentText.relief([s(.hint, .system, "Spotlight")], load: ReliefLoad(perCore: 3.0))
           .contains(L("nothing idle", "nichts Untätiges")), true)

    // Keep awake: no minutes (or none below 1) runs until it is ended; minutes say so.
    expect("mac intents: keep awake without minutes", MacIntentText.keepAwake(minutes: nil), L("The Mac stays awake until you end it.", "Der Mac bleibt wach, bis du es beendest."))
    expect("mac intents: keep awake with zero minutes", MacIntentText.keepAwake(minutes: 0), MacIntentText.keepAwake(minutes: nil))
    expect("mac intents: keep awake says the minutes", MacIntentText.keepAwake(minutes: 45).contains("45"), true)
}
