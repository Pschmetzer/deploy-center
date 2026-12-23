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
        case .waiting: p.group == .waiting
        case .building: p.building || running
        case .failed: p.failed
        case .pinned: pinned
        case .host(let h): p.provider == h
        case .repo(let r): (p.repo ?? RepoGroups.noRepo) == r
        }
    }

    /// The number beside the row: what the list shows there. <away>: hidden until later (not counted, like the list).
    func count(_ projects: [PhoneProject], pins: Set<String>,running: Set<String>, away: Set<String>) -> Int {
        projects.filter { !away.contains($0.key) && contains($0, pinned: pins.contains($0.key), running: running.contains($0.key)) }.count
    }
}
