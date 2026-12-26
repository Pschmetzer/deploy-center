// Deploy Center for iPhone — What a deploycenter:// link asks the window for, and which project the window shows first.
// Pure: ios/test.sh checks it. A link never starts anything: "deploy" only opens the question (IDEEN-12 C34).

import Foundation

/// The parts of the settings a link can scroll to: deploycenter://settings/keys and …/notifications.
enum SettingsPart {
    static let keys = "keys", notifications = "notifications"
    static let all = [keys, notifications]
}

enum AppLink: Equatable {
    /// The settings, at the top or at one of `SettingsPart.all`.
    case settings(String?)
    case insights, history, recent, reload
    /// Private mode for a presentation: hides names, authors and commit titles. A link only ever turns it on.
    case hideNames
    /// The list "Waiting for your approval" (the Approvals widget).
    case approvals
    /// The deploy question of a project; nil when the link names none.
    case deploy(String?)
    /// The list with this search (`ListQuery`), e.g. "is:failed".
    case search(String)
    case show(key: String)
    /// The build log of a project (read only).
    case log(key: String)
    case showName(String, platform: String?)
    /// Only opens the app: deploycenter:// alone, and links the Mac's widgets and setup codes use.
    case home
    case unsupported(String)

    /// The query names a link may carry (the widgets, the Mac, shortcuts). Setup links are SetupLink's (it refuses keys).
    static let names: Set<String> = ["key", "project", "platform", "q"]
    static let maxLength = 2048

    /// Nil for any other scheme. Hardened against links from a web page or a message (IDEEN-74 F491): too long, an unknown
    /// query name, a value over 500 characters or with control or hidden characters is `.unsupported`, never half read.
    static func parse(_ url: URL) -> AppLink? {
        guard url.scheme?.lowercased() == "deploycenter" else { return nil }
        guard url.absoluteString.count <= maxLength else { return .unsupported("too long") }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let host = (url.host ?? "").lowercased()
        if !["setup", "sessions", "disk", "log"].contains(host) {
            if let bad = items.first(where: { !names.contains($0.name) }) { return .unsupported("parameter " + String(bad.name.prefix(40))) }
            if items.contains(where: { ($0.value ?? "").count > 500 || TextSafety.hadTricks($0.value ?? "") }) { return .unsupported("value") }
        }
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        let sub = url.pathComponents.first(where: { $0 != "/" })?.lowercased()
        switch (url.host ?? "").lowercased() {
        case "settings": return .settings(sub.flatMap { SettingsPart.all.contains($0) ? $0 : nil })
        case "insights": return .insights
        case "history", "inbox": return .history
        case "recent": return .recent
        case "approvals": return .approvals
        case "reload": return .reload
        case "private": return .hideNames
        case "deploy": return .deploy(value("key"))
        case "search": return .search(value("q") ?? "")
        case "log":
            // Without a key it is a Mac link and only opens the app.
            guard let k = value("key"), k.count <= 500, !TextSafety.hadTricks(k) else { return .home }
            return .log(key: k)
        case "setup", "sessions", "disk", "info": return .home
        case "", "select", "open", "project":
            if let k = value("key") { return .show(key: k) }
            if let n = value("project") { return .showName(n, platform: value("platform")) }
            return .home
        case let other: return .unsupported(other)
        }
    }

    /// A link or a domain dragged onto the window ("shop-web.example.app", "https://shop-web.example.app/x"):
    /// the project whose domain or name it is. Nil when none or several fit.
    static func dropped(_ text: String, in projects: [PhoneProject]) -> PhoneProject? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let host = (URL(string: t)?.host ?? t.split(separator: "/").first.map(String.init) ?? t).lowercased()
        let byDomain = projects.filter { p in
            guard let d = p.domain?.lowercased(), !d.isEmpty else { return false }
            return d == host || URL(string: d)?.host == host || d.hasSuffix("//" + host)
        }
        if byDomain.count == 1 { return byDomain[0] }
        let byName = projects.filter { DeepLink.sameName($0.name, t) }
        return byName.count == 1 ? byName[0] : nil
    }
}

/// The project a wide window shows when none is selected (IDEEN-74 ui 1538): a failed one, a waiting one,
/// then the first pinned one, then the first of the list. Nil for an empty list.
enum FirstShown {
    static func pick(_ projects: [PhoneProject], pins: Set<String>) -> PhoneProject? {
        projects.first { $0.group == .attention } ?? projects.first { $0.group == .waiting }
            ?? projects.first { pins.contains($0.key) } ?? projects.first
    }
}

/// The words of the undo bar (IDEEN-74 ui 1540): one or two names, or how many from three on.
enum UndoWords {
    static func text(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return L("\(names[0]) starts in a moment …", "\(names[0]) startet gleich …")
        case 2: return L("\(PhoneProject.nameList(names)) start in a moment …", "\(PhoneProject.nameList(names)) starten gleich …")
        default: return L("\(names.count) projects start in a moment …", "\(names.count) Projekte starten gleich …")
        }
    }
    /// What VoiceOver says when the bar appears.
    static func announcement(_ names: [String], seconds: Int) -> String {
        names.count == 1 ? L("\(names[0]) starts in \(seconds) seconds. You can cancel it.", "\(names[0]) startet in \(seconds) Sekunden. Abbrechen möglich.")
            : L("\(names.count) projects start in \(seconds) seconds. You can cancel them.", "\(names.count) Projekte starten in \(seconds) Sekunden. Abbrechen möglich.")
    }
}

/// The page a note without a project, a quick action or the "Open Settings" button of a note leads to (IDEEN-74 ui 1583, 1584, 1593).
enum AppPage {
    static let keys = "keys", insights = "insights", history = "history", recent = "recent", approvals = "approvals", sessions = "sessions"
    /// The id of the note "a key was refused".
    static let keyNote = "key-refused"
    /// A tapped note about no project: its id says where it goes on.
    static func forNote(_ id: String) -> String {
        if id == keyNote || id.hasPrefix(keyNote + ".") { return keys }
        if id == "morning-summary" || id == "evening-summary" { return insights }
        if id.hasPrefix("approval:") { return approvals }
        if id.hasPrefix("claudewait:") { return sessions }
        return history
    }
}

/// Words of the quick actions and of the note about a refused key.
enum QuickWords {
    /// "3 waiting · 1 failed" without a name, for the quick action while names are hidden (IDEEN-74 ui 1585); nil when nothing waits.
    static func counts(waiting: Int, failed: Int) -> String? {
        var parts: [String] = []
        if waiting > 0 { parts.append(L("\(waiting) waiting", "\(waiting) warten")) }
        if failed > 0 { parts.append(L("\(failed) failed", "\(failed) Fehler")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// Names the host whose key was refused, never a project (IDEEN-74 ui 1592).
    static func refused(by hosts: [String]) -> String {
        guard !hosts.isEmpty else {
            return L("A key was refused. Open Deploy Center and check the keys in Settings.",
                     "Ein Schlüssel wurde abgelehnt. Öffne Deploy Center und prüfe die Schlüssel in den Einstellungen.")
        }
        let who = hosts.joined(separator: L(" and ", " und "))
        return hosts.count == 1 ? L("\(who) refused the key. Open Deploy Center and check the keys in Settings.",
                                    "\(who) hat den Schlüssel abgelehnt. Öffne Deploy Center und prüfe die Schlüssel in den Einstellungen.")
            : L("\(who) refused their keys. Open Deploy Center and check the keys in Settings.",
                "\(who) haben ihre Schlüssel abgelehnt. Öffne Deploy Center und prüfe die Schlüssel in den Einstellungen.")
    }
}
