// Deploy Center — when "Everything merged is live" may be said, and what is said instead.

import Foundation

extension Lax {
    /// The script's UNKNOWN_RULE: why it could not tell where the branch stands ("" when it gave no reason); nil when it
    /// could, or when there is nothing to compare (no repo) or nothing to build (paused).
    func unknownWhy(repo: String?, head: Bool) -> String? {
        guard str("noRepo") == nil, bool("paused") != true else { return nil }
        return str("fetchError") ?? str("headError") ?? (repo != nil && !head ? "" : nil)
    }
}

extension Item {
    /// Whether anything waits is not known for this row: it never counts as live.
    var headUnknown: Bool { unknownWhy != nil && deployable }

    /// What to do about it, from the script's reason. Its git-host reasons name GitHub or GitLab (`head_why`); any
    /// other one is the platform's own read (`fetchError`), where `gh auth login` would not help.
    nonisolated static func unknownStep(_ why: String) -> String {
        let t = why.lowercased(), gitlab = t.contains("gitlab") || t.contains("glab")
        if !t.isEmpty, !gitlab, !t.contains("github"), !t.contains("gh auth login") {
            return L("Check this platform in \(SettingsTab.platforms.path), then reload.", "Diese Plattform unter \(SettingsTab.platforms.path) prüfen, dann neu laden.")
        }
        if t.isEmpty || t.contains("auth login") || t.contains("not installed") || t.contains("401") {
            return gitlab ? L("Run glab auth login in a terminal.", "Im Terminal glab auth login ausführen.")
                : L("Run gh auth login in a terminal.", "Im Terminal gh auth login ausführen.")
        }
        if t.contains("403") || t.contains("cannot see") {
            return L("Check the branch name and that this login may see the repo (SSO).", "Branch-Namen prüfen und ob diese Anmeldung das Repo sehen darf (SSO).")
        }
        return L("Reload in a few minutes.", "In ein paar Minuten neu laden.")
    }

    /// State, reason and next step in one, for the row's help, VoiceOver, the details and Siri.
    var unknownText: String {
        let why = unknownWhy ?? ""
        return L("State unknown", "Stand unbekannt") + (why.isEmpty ? "" : ": " + LogTools.maskSecrets(why)) + ". " + Item.unknownStep(why)
    }
}

enum LiveDoubt {
    /// What to say instead of "everything is live"; nil when it may be said. Pure. `unread`: platforms in use whose list
    /// could not be read; `asOf`: the time of the oldest list that is only a copy (saved, or the Mac is offline).
    static func text(unread: [String], asOf: Date?, unknown: [String], now: Date = Date()) -> String? {
        var parts: [String] = []
        if !unread.isEmpty {
            let names = unread.joined(separator: ", ")
            parts.append(L("\(names) not read", "\(names) nicht gelesen"))
        }
        if let asOf {
            let when = uiTimeOrDay(asOf, now: now)
            parts.append(L("As of \(when)", "Stand von \(when)"))
        }
        if !unknown.isEmpty {
            let names = unknown.prefix(3).joined(separator: ", ")
                + (unknown.count > 3 ? L(" and \(unknown.count - 3) more", " und \(unknown.count - 3) weitere") : "")
            parts.append(L("State unknown: \(names)", "Stand unbekannt: \(names)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension Store {
    private func usedPlatforms(_ platforms: [Platform]) -> [Platform] {
        platforms.filter { isEnabled($0) && (canLoad($0) || loadedAt[$0] != nil) }
    }
    private func unreadPlatforms(_ used: [Platform]) -> [Platform] {
        used.filter { !canLoad($0) || lastLoadError[$0] != nil || loadedAt[$0] == nil }
    }
    /// Why "no deploy failed" may not be said; nil when every list in use was read. A commit that could not be
    /// read (`headUnknown`) says nothing about a failed build, so it does not count here.
    func failureDoubt() -> String? {
        let used = usedPlatforms(Platform.allCases)
        guard !used.isEmpty else { return L("Nothing read yet", "Noch nichts gelesen") }
        return LiveDoubt.text(unread: unreadPlatforms(used).map(\.rawValue), asOf: nil, unknown: [])
    }
    /// What the widgets' snapshot has to admit. `unread`: platforms in use that were not read and have no rows at all
    /// (all enabled ones while none is in use: nothing was read). `copyFrom`: the oldest list whose old rows are still
    /// shown (a failed read, a saved copy, offline); the snapshot is only vouched for from that time.
    func snapshotReads() -> (unread: [String], copyFrom: Date?) {
        let used = usedPlatforms(Platform.allCases), notRead = unreadPlatforms(used)
        let bare = used.isEmpty ? Platform.allCases.filter { isEnabled($0) } : notRead.filter { (items[$0] ?? []).isEmpty }
        let copies = used.filter { !(items[$0] ?? []).isEmpty && (notRead.contains($0) || fromCache.contains($0) || !online) }
        return (bare.map(\.rawValue), copies.compactMap { loadedAt[$0] }.min())
    }
    /// `LiveDoubt` for these platforms. In use: connected, or read before (a saved list): one never used does not count.
    /// `dated: false` where the answer names its own time (Shortcuts). Hidden projects stay out, as in the counts.
    func liveDoubt(_ platforms: [Platform] = Platform.allCases, dated: Bool = true) -> String? {
        let used = usedPlatforms(platforms)
        guard !used.isEmpty else { return L("Nothing read yet", "Noch nichts gelesen") }
        // One reason for every row beats a list of them.
        if ghMissing { return liveCaveat }
        let unread = unreadPlatforms(used)
        let copies = used.filter { !unread.contains($0) && (fromCache.contains($0) || !online) }
        return LiveDoubt.text(unread: unread.map(\.rawValue), asOf: dated ? copies.compactMap { loadedAt[$0] }.min() : nil,
                              unknown: used.flatMap { items[$0] ?? [] }.filter { !isHidden($0) && $0.headUnknown }.map { Demo.mask($0.name) })
            ?? (platforms.count == Platform.allCases.count ? liveCaveat : nil)
    }
}
