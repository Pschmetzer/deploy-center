// Deploy Center for iPhone — More questions for Shortcuts: freeze, on call, deploys today, the month's cost (all from
// the Mac's phone feed) and "do the keys still answer?". Reads only. No spoken phrase of their own: iOS allows ten App
// Shortcuts, so these are found in the Shortcuts app. The sentences are in Spoken.swift.

import AppIntents
import Foundation

@MainActor private func feedNow() -> PhoneFeed? {
    let store = PhoneStore.shared
    if store.demo { return DemoData.feed() }
    return store.ignoreLink ? nil : store.feed
}

struct FreezeTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Is there a freeze?"
    static let description = IntentDescription("Whether deploys are closed right now, from what the Mac said last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let text = Spoken.freeze(feedNow())
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct OnCallIntent: AppIntent {
    static let title: LocalizedStringResource = "Who is on call?"
    static let description = IntentDescription("Who is on call, from what the Mac said last.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let text = Spoken.onCall(feedNow(), hideNames: PhoneStore.hideNames)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

/// Read only, so not named like the intents that act on a host (check-security.py holds those to opening the app).
struct TodayCountIntent: AppIntent {
    static let title: LocalizedStringResource = "Deploys today"
    static let description = IntentDescription("How many deploys ran today, from what the Mac counted.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// Not known is an error, not 0: an automation would read 0 as "nothing ran".
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let a = Spoken.deploysToday(feedNow())
        guard let n = a.total else { throw IntentRejected(text: a.text) }
        return .result(value: n, dialog: IntentDialog(stringLiteral: a.text))
    }
}

struct MonthCostIntent: AppIntent {
    static let title: LocalizedStringResource = "What does it cost this month?"
    static let description = IntentDescription("The month's build costs, from what the Mac worked out.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Double> {
        guard ManagedConfig.current.costs(user: true) else {
            throw IntentRejected(text: L("Your organization does not show costs on this iPhone.", "Deine Organisation zeigt auf diesem iPhone keine Kosten."))
        }
        let a = Spoken.monthCost(feedNow())
        guard let usd = a.usd else { throw IntentRejected(text: a.text) }
        return .result(value: usd, dialog: IntentDialog(stringLiteral: a.text))
    }
}

/// Reads every account once and says which key is refused or which host is silent.
struct CheckAccountsIntent: AppIntent {
    static let title: LocalizedStringResource = "Check all accounts"
    static let description = IntentDescription("Reads your projects now and says which key a host refuses. Returns the number of refused keys.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let store = PhoneStore.shared
        if !store.demo {
            guard Keychain.mayRead(inBackground: true) else {
                throw IntentRejected(text: L("Strict protection of the keys is on: open Deploy Center to read your projects.", "Der strenge Schutz der Schlüssel ist an: Öffne Deploy Center, um deine Projekte zu lesen."))
            }
            store.forgetKeptTokens()
            await store.refreshLink()
            guard store.hasAccount else {
                throw IntentRejected(text: L("Nothing is connected yet: open Deploy Center and connect an account.", "Noch nichts verbunden: öffne Deploy Center und verbinde ein Konto."))
            }
            _ = await store.reload(inBackground: true)
            await store.updateBadge()
        }
        let refused = store.demo ? [] : store.refusedBy
        let silent = store.demo ? [] : ProviderKind.allCases.filter { store.stale.contains($0) }.map(\.rawValue).filter { !refused.contains($0) }
        let text = Spoken.accounts(refused: refused, silent: silent)
        return .result(value: refused.count, dialog: IntentDialog(stringLiteral: text))
    }
}
