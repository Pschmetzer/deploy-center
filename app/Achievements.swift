// Deploy Center — small badges for what went well: the first saved dollar, 100 builds saved, a month without a
// failed deploy. Counted on this Mac from the ledger and the journal, said once each, and can be turned off.

import SwiftUI

enum Achievements {
    static let key = "achievements"
    private static let earnedKey = "achievementsEarned"

    enum Badge: String, CaseIterable {
        case firstDollar, hundredBuilds, cleanMonth
        var title: String {
            switch self {
            case .firstDollar: return L("First dollar saved", "Erster gesparter Dollar")
            case .hundredBuilds: return L("100 builds saved", "100 Builds gespart")
            case .cleanMonth: return L("A month without a failure", "Ein Monat ohne Fehlschlag")
            }
        }
    }

    static func earned(usd: Double, skipped: Double, entries: [JournalEntry], now: Date = Date()) -> [Badge] {
        var out: [Badge] = []
        if usd >= 1 { out.append(.firstDollar) }
        if skipped >= 100 { out.append(.hundredBuilds) }
        let month = now.addingTimeInterval(-30 * 24 * 3600)
        let outcomes = JournalStats.outcomes(entries)
        let recent = outcomes.filter { $0.at >= month }
        // The history has to reach back a month, else a new install would be "clean".
        if !recent.isEmpty, recent.count < outcomes.count, !recent.contains(where: { $0.kind == .failed }) { out.append(.cleanMonth) }
        return out
    }

    /// The badges to say now. The first look (`already` nil) only notes where things stand.
    static func fresh(_ earned: [Badge], already: [String]?) -> [Badge] {
        guard let already else { return [] }
        return earned.filter { !already.contains($0.rawValue) }
    }

    @MainActor static func note(_ ledger: LedgerReport, defaults d: UserDefaults) {
        guard d.object(forKey: key) as? Bool != false, !d.bool(forKey: "demoMode") else { return }
        let all = earned(usd: ledger.usd ?? 0, skipped: ledger.projects.reduce(0) { $0 + $1.skipped }, entries: Journal.load(limit: 2000))
        let already = d.stringArray(forKey: earnedKey)
        let new = fresh(all, already: already)
        // A badge is spent only when it can be seen.
        guard already == nil || (!new.isEmpty && Notify.wouldShow) else { return }
        d.set((already ?? []) + (already == nil ? all : new).map(\.rawValue), forKey: earnedKey)
        for b in new {
            Notify.post(b.title, L("Counted on this Mac. Turn these off in Settings.", "Auf diesem Mac gezählt. Abschaltbar in den Einstellungen."))
        }
    }
}

struct AchievementsToggle: View {
    @AppStorage(Achievements.key) private var on = true
    var body: some View {
        Toggle(L("Small badges (first dollar saved, 100 builds, a clean month)", "Kleine Abzeichen (erster Dollar, 100 Builds, ein Monat ohne Fehler)"), isOn: $on)
    }
}
