// Deploy Center — "Since yesterday 18:04: 3 live, 1 failed, 5 waiting": a card at the top of the window when you come
// back after a long break, from the journal (the same counts as `deploys since`, lib/x-since.sh). Each figure opens
// its group. Nothing when nothing happened and nothing waits; no notification, no sound. It starts nothing.

import SwiftUI

enum SinceDigest {
    static let key = "sinceLastActive"
    /// Shorter breaks say nothing: the rows already show what changed.
    static let gap: TimeInterval = 8 * 3600

    struct Counts: Equatable {
        var live = 0, failed = 0, rollbacks = 0
        var failedNames: [String] = []
        var isEmpty: Bool { live + failed + rollbacks == 0 }
    }

    /// What ended between `since` and `now`. Pure.
    static func counts(_ entries: [JournalEntry], since: Date, now: Date) -> Counts {
        var c = Counts()
        for e in entries where !e.isHousekeeping && e.at > since && e.at <= now {
            switch e.result {
            case "live": c.live += 1
            case "failed": c.failed += 1; if !c.failedNames.contains(e.name) { c.failedNames.append(e.name) }
            case "rollback": c.rollbacks += 1
            default: break
            }
        }
        return c
    }

    /// The toast's text; nil when nothing happened. Pure.
    static func text(_ c: Counts, since: Date, now: Date = Date()) -> String? {
        guard !c.isEmpty else { return nil }
        let f = DateFormatter(); f.locale = uiLocale; f.setLocalizedDateFormatFromTemplate("EEE jmm")
        var parts: [String] = []
        if c.live > 0 { parts.append(c.live == 1 ? L("1 deploy went live", "1 Deploy ging live") : L("\(c.live) deploys went live", "\(c.live) Deploys gingen live")) }
        if c.failed > 0 {
            let names = c.failedNames.prefix(3).map { Demo.mask($0) }.joined(separator: ", ")
            parts.append(L("\(c.failed) failed (\(names))", "\(c.failed) fehlgeschlagen (\(names))"))
        }
        if c.rollbacks > 0 { parts.append(c.rollbacks == 1 ? L("1 rollback", "1 Rollback") : L("\(c.rollbacks) rollbacks", "\(c.rollbacks) Rollbacks")) }
        return L("Since \(f.string(from: since)): ", "Seit \(f.string(from: since)): ") + parts.joined(separator: ", ")
    }

    /// Whether the break was long enough to say something. Pure.
    static func due(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return false }
        return now.timeIntervalSince(last) >= gap
    }

    /// The card's heading, "Since Thu 18:04". Pure.
    static func title(since: Date) -> String {
        let f = DateFormatter(); f.locale = uiLocale; f.setLocalizedDateFormatFromTemplate("EEE jmm")
        return L("Since \(f.string(from: since))", "Seit \(f.string(from: since))")
    }

    /// The groups of the card, in order; a group with nothing in it is left out. Pure.
    enum Group: Equatable {
        case live(Int), failed(Int), waiting(Int)
        var title: String {
            switch self {
            case .live(let n): return L("\(n) went live", "\(n) live")
            case .failed(let n): return L("\(n) failed", "\(n) fehlgeschlagen")
            case .waiting(let n): return n == 1 ? L("1 project waits", "1 Projekt wartet") : L("\(n) projects wait", "\(n) Projekte warten")
            }
        }
        var symbol: String {
            switch self {
            case .live: return "checkmark.circle.fill"
            case .failed: return "xmark.octagon.fill"
            case .waiting: return "clock.fill"
            }
        }
        var help: String {
            switch self {
            case .live: return L("Shows the deploys that went live in the history", "Zeigt die Live-Deploys im Verlauf")
            case .failed: return L("Shows the failed deploys in the history", "Zeigt die fehlgeschlagenen Deploys im Verlauf")
            case .waiting: return L("Shows only the projects with changes", "Zeigt nur die Projekte mit Änderungen")
            }
        }
    }

    static func groups(_ c: Counts, waiting: Int) -> [Group] {
        [c.live > 0 ? Group.live(c.live) : nil, c.failed > 0 ? .failed(c.failed) : nil, waiting > 0 ? .waiting(waiting) : nil].compactMap { $0 }
    }

    /// Watches the app going to the background and coming back; called once by the store. The break before the app
    /// was opened counts too.
    @MainActor static func install(_ store: Store) {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.set(Date(), forKey: key)
        }
        nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.set(Date(), forKey: key)
        }
        nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { look() }
        }
        look()
    }

    @MainActor private static func look() {
        let last = UserDefaults.standard.object(forKey: key) as? Date
        UserDefaults.standard.set(Date(), forKey: key)
        guard let last, due(last: last) else { return }
        Task { @MainActor in
            let now = Date()
            let c = await Task.detached(priority: .utility) { counts(Journal.load(limit: 5000), since: last, now: now) }.value
            SinceCard.shared.card = .init(since: last, counts: c)
        }
    }
}

/// The card waiting to be shown; dismissed with its ×, replaced after the next long break.
@MainActor final class SinceCard: ObservableObject {
    static let shared = SinceCard()
    struct Content: Equatable { let since: Date; let counts: SinceDigest.Counts }
    @Published var card: Content?
}

struct SinceCardView: View {
    @ObservedObject var model = SinceCard.shared
    let waiting: Int
    /// Opens the history on one kind of entry.
    let history: (JournalEntry.Kind) -> Void
    let showWaiting: () -> Void

    var body: some View {
        if let c = model.card {
            let groups = SinceDigest.groups(c.counts, waiting: waiting)
            if !groups.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { heading(c); buttons(groups); Spacer(); close }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { heading(c); Spacer(); close }
                        VStack(alignment: .leading, spacing: 4) { buttons(groups) }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.08))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(SinceDigest.text(c.counts, since: c.since) ?? SinceDigest.title(since: c.since))
            }
        }
    }

    private func heading(_ c: SinceCard.Content) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(SinceDigest.title(since: c.since)).font(.callout.weight(.semibold))
            if !c.counts.failedNames.isEmpty {
                Text(c.counts.failedNames.prefix(3).map { Demo.mask($0) }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    @ViewBuilder private func buttons(_ groups: [SinceDigest.Group]) -> some View {
        ForEach(groups, id: \.title) { g in
            Button { act(g) } label: { Label(g.title, systemImage: g.symbol) }
                .controlSize(.small).help(g.help).fixedSize()
        }
    }

    private var close: some View {
        Button { model.card = nil } label: { Image(systemName: "xmark") }
            .buttonStyle(.borderless).help(L("Close this card", "Diese Karte schließen"))
            .accessibilityLabel(L("Close this card", "Diese Karte schließen"))
    }

    private func act(_ g: SinceDigest.Group) {
        switch g {
        case .live: history(.live)
        case .failed: history(.failed)
        case .waiting: showWaiting()
        }
    }
}
