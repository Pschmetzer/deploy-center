// Deploy Center — what notifications need beyond Notify.swift: a sound switch per kind of event, the repos
// whose session notes are muted, and the reason and end reminder of an auto-deploy allowance.

import SwiftUI

/// Settings → General → Mitteilungen: which kinds of notification make a sound. All on by default.
enum NotifySound: String, CaseIterable, Identifiable {
    case live, failed, rollback
    var id: String { rawValue }
    var key: String { "sound." + rawValue }
    var title: String {
        switch self {
        case .live: return L("Sound when something goes live", "Ton, wenn etwas live geht")
        case .failed: return L("Sound when a deploy fails", "Ton, wenn ein Deploy fehlschlägt")
        case .rollback: return L("Sound for the rollback countdown", "Ton beim Rollback-Countdown")
        }
    }
    /// The kind of a notification from its category and id; nil (reminders, sessions) keeps the default sound.
    @MainActor static func of(category: String?, id: String) -> NotifySound? {
        if category == NotifyRouter.rollbackCategory { return .rollback }
        if category == NotifyRouter.failedCategory || category == NotifyRouter.brokenCategory || category == NotifyRouter.unknownCategory
            || id.hasPrefix(Notify.failNotePrefix) || id.hasPrefix(Notify.escalationPrefix) { return .failed }
        if category == NotifyRouter.liveCategory || id == Notify.batchId { return .live }
        return nil
    }
    @MainActor static func on(category: String?, id: String, _ d: UserDefaults = .standard) -> Bool {
        guard let kind = of(category: category, id: id) else { return true }
        return d.object(forKey: kind.key) as? Bool ?? true
    }
}

struct NotifySoundToggles: View {
    var body: some View {
        ForEach(NotifySound.allCases) { NotifySoundToggle(kind: $0) }
    }
}

private struct NotifySoundToggle: View {
    let kind: NotifySound
    @AppStorage private var on: Bool
    init(kind: NotifySound) {
        self.kind = kind
        _on = AppStorage(wrappedValue: true, kind.key)
    }
    var body: some View { Toggle(kind.title, isOn: $on) }
}

/// The note "session seems stuck / pull request waits": its repo and branch are read from the id that
/// SessionsNews gives it ("sessions-owner/name#branch:state").
struct SessionNote: Equatable {
    let repo: String
    let branch: String

    static func parse(_ id: String) -> SessionNote? {
        guard id.hasPrefix("sessions-"), let colon = id.lastIndex(of: ":") else { return nil }
        guard ["stuck", "waiting"].contains(String(id[id.index(after: colon)...])) else { return nil }
        let rowId = id[..<colon].dropFirst("sessions-".count)
        guard let hash = rowId.firstIndex(of: "#") else { return nil }
        let repo = String(rowId[..<hash]), branch = String(rowId[rowId.index(after: hash)...])
        guard repo.contains("/"), !branch.isEmpty else { return nil }
        return SessionNote(repo: repo, branch: branch)
    }
    /// The pull requests of the branch, when the report has no address of its own.
    var searchURL: URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = "github.com"; c.path = "/" + repo + "/pulls"
        c.queryItems = [URLQueryItem(name: "q", value: "is:pr head:" + branch)]
        return c.url
    }
}

/// Repos whose "stuck" and "waiting" notes are not shown ("Mute for this repo" in the notification).
enum SessionMute {
    static let key = "sessionMutedRepos"
    static func all(_ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: key) ?? [] }
    static func add(_ repo: String, _ d: UserDefaults = .standard) {
        if !all(d).contains(repo) { d.set(all(d) + [repo], forKey: key) }
    }
    static func remove(_ repo: String, _ d: UserDefaults = .standard) { d.set(all(d).filter { $0 != repo }, forKey: key) }
}

struct SessionMuteList: View {
    // Read at once: an empty group never appears, so onAppear alone would not fill it.
    @State private var repos = SessionMute.all()
    var body: some View {
        Group {
            ForEach(repos, id: \.self) { r in
                HStack {
                    Text(L("Session notes muted: \(Demo.mask(r))", "Sitzungs-Meldungen stumm: \(Demo.mask(r))"))
                    Spacer()
                    Button(L("Unmute", "Wieder melden")) { SessionMute.remove(r); repos = SessionMute.all() }
                }
            }
        }
        .onAppear { repos = SessionMute.all() }
    }
}

/// Why an auto-deploy allowance was given, and the reminder shortly before it ends. Kept on this Mac.
enum AllowanceReason {
    static let key = "allowanceReasons"
    static let scheduledKey = "allowanceReminders"
    static let lead: TimeInterval = 15 * 60

    /// "platform:project", as the guard's status names it ("*" for all of a platform).
    static func id(platform: String, project: String) -> String { platform + ":" + (project == "--all" ? "*" : project) }
    static func clean(_ s: String) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)) }
    static func all(_ d: UserDefaults = .standard) -> [String: String] { d.dictionary(forKey: key) as? [String: String] ?? [:] }
    /// An empty reason clears an older one.
    static func set(_ reason: String, for id: String, _ d: UserDefaults = .standard) {
        var m = all(d)
        let r = clean(reason)
        m[id] = r.isEmpty ? nil : r
        d.set(m, forKey: key)
    }
    /// Seconds until the reminder; nil when the allowance ends too soon for one (or is over).
    static func fireIn(expiresAt: Double, now: Double) -> TimeInterval? {
        let s = expiresAt - lead - now
        return s > 0 ? s : nil
    }

    /// A running allowance, from either read of the guard's status (`expiresAt` in epoch seconds).
    struct Running {
        let platform: String, project: String, expiresAt: Double
        var id: String { platform + ":" + project }
    }
    @MainActor static func sync(_ list: [GuardStatus.Allowance], now: Date = Date(), _ d: UserDefaults = .standard) {
        syncRunning(list.map { Running(platform: $0.platform, project: $0.project, expiresAt: $0.expiresAt) }, now: now, d)
    }
    @MainActor static func sync(_ list: [AutoDeployAllowance], now: Date = Date(), _ d: UserDefaults = .standard) {
        syncRunning(list.map { Running(platform: $0.platform, project: $0.project, expiresAt: $0.expiresAt.timeIntervalSince1970) }, now: now, d)
    }

    /// After a status read that worked: reminders for the running allowances, none (and no reason) for the ones that are gone.
    @MainActor private static func syncRunning(_ list: [Running], now: Date, _ d: UserDefaults) {
        let live = list.filter { $0.expiresAt > now.timeIntervalSince1970 }
        let ids = Set(live.map(\.id))
        for old in d.stringArray(forKey: scheduledKey) ?? [] where !ids.contains(old) { Notify.remove("allow-end|" + old) }
        let reasons = all(d)
        d.set(reasons.filter { ids.contains($0.key) }, forKey: key)
        for a in live {
            guard let wait = fireIn(expiresAt: a.expiresAt, now: now.timeIntervalSince1970) else { continue }
            let what = a.platform == "all" ? L("all projects", "alle Projekte")
                : a.project == "*" ? ProviderInfo.label(for: a.platform) : Demo.mask(a.project)
            var body = what
            if let r = reasons[a.id] { body += " · " + Demo.mask(r) }
            Notify.schedule(L("Auto-deploy allowance ends in 15 minutes", "Erlaubnis für Auto-Deploy endet in 15 Minuten"), body,
                            id: "allow-end|" + a.id, after: wait)
        }
        d.set(Array(ids), forKey: scheduledKey)
    }
}
