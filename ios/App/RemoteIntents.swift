// Deploy Center for iPhone — Siri for the Mac: how it is, stop every session, lock it. Each sends a signed command through the
// same channel as the Remote screen (Face ID for the ones that change something) and waits a short while for the Mac's answer.
// Nothing here deploys, and a class that is off on the Mac rejects the command: the answer says so.

import AppIntents
import Foundation

enum RemoteIntentRun {
    /// Sends `verb` and waits up to ~24 s for the Mac. Returns the finished entry, or nil if the Mac has not answered yet.
    @MainActor static func run(_ verb: String, title: String) async throws -> RemoteEntry? {
        let box = RemoteOutbox.shared
        guard let id = await box.send(verb, title: title) else {
            throw IntentRejected(text: box.problem ?? L("The command could not be sent.", "Der Befehl konnte nicht gesendet werden."))
        }
        for _ in 0..<8 {
            try? await Task.sleep(for: .seconds(3))
            box.refresh()
            if let e = box.log.entries.first(where: { $0.id == id }), e.state.finished { return e }
        }
        return nil
    }
    static func say(_ e: RemoteEntry?, done: String) -> String {
        guard let e else { return L("Sent. The Mac has not answered yet; look in Deploy Center, Remote.", "Gesendet. Der Mac hat noch nicht geantwortet; sieh in Deploy Center unter Fernsteuerung nach.") }
        switch e.state {
        case .done: return done
        case .rejected(let r), .failed(let r): return L("The Mac said no: ", "Der Mac sagt nein: ") + r
        default: return L("Sent.", "Gesendet.")
        }
    }
}

struct MacStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "How is the Mac"
    static let description = IntentDescription("Asks your computer how full it is (load, memory, swap).")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let e = try await RemoteIntentRun.run("perf.status", title: L("How is the Mac", "Wie geht's dem Mac"))
        let first = (e?.output ?? "").split(separator: "\n").first.map(String.init)
        return .result(dialog: IntentDialog(stringLiteral: first ?? RemoteIntentRun.say(e, done: L("The Mac answered.", "Der Mac hat geantwortet."))))
    }
}

struct StopAllSessionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop all sessions"
    static let description = IntentDescription("Asks every Claude session on your computer to stop and report. Face ID first.")
    static let openAppWhenRun = true    // Face ID needs the app in front
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let e = try await RemoteIntentRun.run("session.stopall", title: L("Stop all sessions", "Alle Sessions stoppen"))
        return .result(dialog: IntentDialog(stringLiteral: RemoteIntentRun.say(e, done: e?.output ?? L("Asked every session to stop.", "Alle Sessions gebeten zu stoppen."))))
    }
}

struct LockMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock the Mac"
    static let description = IntentDescription("Locks your computer (the class Lock, sleep, restart must be on there). Face ID first.")
    static let openAppWhenRun = true    // Face ID needs the app in front
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let e = try await RemoteIntentRun.run("mac.lock", title: L("Lock the Mac", "Mac sperren"))
        return .result(dialog: IntentDialog(stringLiteral: RemoteIntentRun.say(e, done: L("The Mac is locked.", "Der Mac ist gesperrt."))))
    }
}
