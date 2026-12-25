// Deploy Center for iPad — The groups of the leading column (three columns on a wide window). Pure: ios/Tests checks it.

import Foundation

enum SidebarGroup: Hashable {
    case all, waiting, building, failed, pinned
    case host(ProviderKind)
    case repo(String)    // RepoGroups.noRepo for projects without one

    /// Kept per window (@SceneStorage); anything unknown is "all".
    var raw: String {
        switch self {
        case .all: "all"
        case .waiting: "waiting"
        case .building: "building"
        case .failed: "failed"
        case .pinned: "pinned"
        case .host(let h): "host:" + h.rawValue
        case .repo(let r): "repo:" + r
        }
    }
    init(raw: String) {
        switch raw {
        case "waiting": self = .waiting
        case "building": self = .building
        case "failed": self = .failed
        case "pinned": self = .pinned
        default:
            if raw.hasPrefix("host:"), let h = ProviderKind(rawValue: String(raw.dropFirst(5))) { self = .host(h) }
            else if raw.hasPrefix("repo:") { self = .repo(String(raw.dropFirst(5))) }
            else { self = .all }
        }
    }

    /// <running>: this device follows an action of the project.
    func contains(_ p: PhoneProject, pinned: Bool, running: Bool) -> Bool {
        switch self {
        case .all: true
        case .waiting: p.waits
        case .building: p.building || running
        case .failed: p.failed
        case .pinned: pinned
        case .host(let h): p.provider == h
        case .repo(let r): (p.repo ?? RepoGroups.noRepo) == r
        }
    }

    /// The number beside each row: what the list shows there. <away>: hidden until later (not counted, like the list).
    /// One pass for all rows: with a row per repository, counting row by row took several frames for 500 projects.
    /// A group that is not in the answer has 0.
    static func counts(_ projects: [PhoneProject], pins: Set<String>, running: Set<String>, away: Set<String>) -> [SidebarGroup: Int] {
        var out: [SidebarGroup: Int] = [:]
        for p in projects where !away.contains(p.key) {
            let pinned = pins.contains(p.key), runs = running.contains(p.key)
            for g in [all, waiting, building, failed, SidebarGroup.pinned, host(p.provider), repo(p.repo ?? RepoGroups.noRepo)]
            where g.contains(p, pinned: pinned, running: runs) {
                out[g, default: 0] += 1
            }
        }
        return out
    }

    func count(_ projects: [PhoneProject], pins: Set<String>, running: Set<String>, away: Set<String>) -> Int {
        Self.counts(projects, pins: pins, running: running, away: away)[self] ?? 0
    }
}
