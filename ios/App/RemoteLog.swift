// Deploy Center for iPhone — the outbox of the remote channel without UIKit (docs/REMOTE.md): what was sent, what the Mac
// answered, how it is shown. Checked by ios/test.sh.
import Foundation

struct RemoteEntry: Codable, Identifiable, Equatable {
    var id: String
    var verb: String
    var title: String
    var sentAt: Date
    /// sent, accepted, done, failed, rejected
    var stateName: String = "sent"
    var reason: String?
    var output: String?

    var state: RemoteState {
        switch stateName {
        case "accepted": return .accepted
        case "done": return .done
        case "failed": return .failed(reason ?? "")
        case "rejected": return .rejected(reason ?? "")
        default: return .sent
        }
    }
}

struct RemoteLog: Codable, Equatable {
    var entries: [RemoteEntry] = []
    static let keep = 60

    mutating func add(_ e: RemoteEntry) {
        entries.insert(e, at: 0)
        if entries.count > Self.keep { entries.removeLast(entries.count - Self.keep) }
    }
    /// The ids still waiting for the Mac to finish.
    var open: [String] { entries.filter { !$0.state.finished }.map(\.id) }

    /// An answer item. The output is masked (LogMask) and cut before it is kept; an answer never moves a finished command back.
    mutating func apply(_ ack: RemoteAck, now: Date = Date()) {
        guard let i = entries.firstIndex(where: { $0.id == ack.id }), !entries[i].state.finished else { return }
        switch ack.remoteState {
        case .sent: return
        case .accepted: entries[i].stateName = "accepted"
        case .done: entries[i].stateName = "done"
        case .failed(let r): entries[i].stateName = "failed"; entries[i].reason = r
        case .rejected(let r): entries[i].stateName = "rejected"; entries[i].reason = r
        }
        if let o = ack.output { entries[i].output = Self.safe(o) }
    }

    /// An answer that did not come within a day does not come any more: the entry is closed, so it is not waited for.
    mutating func expire(now: Date = Date()) {
        for i in entries.indices where !entries[i].state.finished && now.timeIntervalSince(entries[i].sentAt) > 86_400 {
            entries[i].stateName = "failed"
            entries[i].reason = L("expired without an answer", "ohne Antwort abgelaufen")
        }
    }

    /// Masked, cut at 20000 characters.
    static func safe(_ text: String) -> String {
        let cut = text.count > 20000 ? String(text.prefix(20000)) + "\n[cut]" : text
        return LogMask.mask(cut.components(separatedBy: "\n"))?.joined(separator: "\n") ?? "(output withheld: it could not be masked)"
    }

    /// A command that got no answer for this long is told as "no answer": the Mac may be asleep or off.
    func silent(_ e: RemoteEntry, now: Date = Date(), after: TimeInterval = 90) -> Bool { !e.state.finished && now.timeIntervalSince(e.sentAt) > after }

    /// The number of the next command: above the last one and above the clock, so a new install still counts up.
    static func nextSeq(last: Int, now: Date) -> Int { max(last + 1, Int(now.timeIntervalSince1970)) }

    /// "Mac last seen", from the Mac's `remote.state` item {v, at, classes}.
    static func macSeen(_ item: Data?) -> (at: Date, classes: [String: Bool])? {
        guard let d = item, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let at = o["at"] as? Int else { return nil }
        return (Date(timeIntervalSince1970: TimeInterval(at)), (o["classes"] as? [String: Bool]) ?? [:])
    }
}

/// The Mac's recent cuts and what became of an export asked for, from `remote.state` (class files switched on there).
struct RemoteVideo: Decodable, Equatable, Identifiable {
    let id: String, name: String
    var state: String?, note: String?
    /// nil when the Mac says nothing about videos: the class is off, or its Deploy Center is older.
    static func list(_ item: Data?) -> [RemoteVideo]? {
        struct State: Decodable { let video: [RemoteVideo]? }
        return item.flatMap { try? JSONDecoder().decode(State.self, from: $0) }?.video
    }
}

/// Wake-on-LAN: the Mac puts its card's address and its network's broadcast address into `remote.state`; the phone sends the magic packet
/// (6 x 0xFF, then the address 16 times) as a UDP datagram to port 9 on the local network.
enum RemoteWake {
    struct Target: Equatable { let mac: [UInt8]; let broadcast: String }
    static func target(_ item: Data?) -> Target? {
        guard let d = item, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let w = o["wol"] as? [String: String],
              let m = w["mac"], let b = w["bcast"] else { return nil }
        let parts = m.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6, b.split(separator: ".").count == 4, b.split(separator: ".").allSatisfy({ UInt8($0) != nil }) else { return nil }
        return Target(mac: parts, broadcast: b)
    }
    static func packet(_ mac: [UInt8]) -> Data { Data(Array(repeating: 0xFF, count: 6) + Array((0..<16).map { _ in mac }.joined())) }
    /// Sends over a BSD socket with SO_BROADCAST (Network.framework has no UDP broadcast). nil: it went out to at least
    /// one port; else what the system said.
    static func send(_ data: Data, to host: String, ports: [UInt16] = [9, 7]) -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return String(cString: strerror(errno)) }
        defer { close(fd) }
        var on: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return String(cString: strerror(errno)) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return L("bad address \(host)", "ungültige Adresse \(host)") }
        var sent = false, why = ""
        for port in ports {
            address.sin_port = port.bigEndian
            let n = data.withUnsafeBytes { bytes in
                withUnsafePointer(to: &address) { p in
                    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            }
            if n == data.count { sent = true } else { why = String(cString: strerror(errno)) }
        }
        return sent ? nil : why
    }
}

extension Roles {
    /// The listed projects <arg> means, as the Mac's `deploys` reads it: a name or the host's id, maybe after "vercel:".
    static func remoteProjects(_ arg: String?, in projects: [PhoneProject]) -> [PhoneProject] {
        let parts = arg?.split(separator: ":", maxSplits: 1).map(String.init) ?? []
        guard let n = parts.last else { return [] }
        return projects.filter { p in
            (parts.count == 1 || p.provider.rawValue.lowercased() == parts[0]) && (p.id == n || p.name.caseInsensitiveCompare(n) == .orderedSame)
        }
    }

    /// Why this iPhone may not send <v> to the Mac (the MDM, then the role), or nil. A deploy or rollback through the Mac
    /// is held to what a direct one is; a free command can deploy as well, so it needs that right too.
    static func remoteRefusal(_ v: RemoteVerb, project: String? = nil, _ e: Effective, managed: ManagedConfig, now: Date = Date()) -> String? {
        if let why = managed.refusal(.macRemote) { return why }
        switch v.cls {
        case .shell: return refusal(.deploy, e, managed: managed)
        case .live:
            let back = v.name == "rollback"
            let name = project.map { $0.split(separator: ":").last.map(String.init) ?? $0 }    // "vercel:shop" is "shop"
            return refusal(back ? .rollback : .deploy, e, managed: managed, project: name)
                ?? managed.refusal(back ? .rollback : .deploy, project: name, now: now)    // freezes and work hours
        default: return nil
        }
    }
}

/// What the argument forms of "All commands" call a field and fill in, so little has to be typed.
enum RemoteForm {
    static func label(_ arg: String) -> String {
        switch arg {
        case "project": return L("Project", "Projekt")
        case "platform": return L("Host", "Anbieter")
        case "sha": return L("Commit", "Commit")
        case "id": return L("Deploy to go back to", "Ziel-Deploy")
        case "session": return L("Session", "Session")
        case "text": return L("Text", "Text")
        case "command": return L("Command", "Befehl")
        case "lines": return L("Lines", "Zeilen")
        case "level": return L("Level", "Stufe")
        case "state": return L("On", "An")
        case "name": return L("Background job", "Hintergrund-Job")
        case "app": return L("App name", "Name der App")
        case "pid": return L("Process number (PID)", "Prozessnummer (PID)")
        case "shortcut": return L("Shortcut name", "Name des Kurzbefehls")
        case "query": return L("Search for", "Suche nach")
        case "path": return L("File path", "Dateipfad")
        case "data": return L("Content (Base64)", "Inhalt (Base64)")
        case "key": return L("Talk key", "Sprech-Schlüssel")
        case "cut": return L("Cut id", "Schnitt-ID")
        default: return arg
        }
    }
    /// What a switch, a slider and a picker show before they are touched.
    static func defaults(_ args: [String]) -> [String: String] {
        let start = ["state": "off", "level": "50", "lines": "100"]
        return Dictionary(uniqueKeysWithValues: args.compactMap { a in start[a].map { (a, $0) } })
    }
    /// How <p> is named to the Mac: its name, "vercel:name" when another host has the same, its id when the name
    /// has a character the Mac does not take.
    static func projectArg(_ p: PhoneProject, in projects: [PhoneProject]) -> String {
        let name = RemoteCommand.shapeOK("project", p.name) && !p.name.contains(":") ? p.name : p.id
        let twin = projects.contains { $0.key != p.key && $0.name.caseInsensitiveCompare(p.name) == .orderedSame }
        return twin ? p.provider.rawValue.lowercased() + ":" + name : name
    }
    /// The fields that follow from the picked project. The commit and the deploy of an earlier pick never stay.
    static func filled(_ args: [String], project p: PhoneProject?) -> [String: String] {
        var out: [String: String] = [:]
        if args.contains("platform") { out["platform"] = p?.provider.rawValue.lowercased() ?? "" }
        if args.contains("sha") { out["sha"] = p?.headSha ?? "" }
        if args.contains("id") { out["id"] = "" }    // asked from the host: PhoneStore.rollbackTarget
        return out
    }
}

/// The rows of a JSON answer (a list of sessions, projects ...): an array, or an object holding one; each element with an id.
enum RemoteRows {
    struct Row: Equatable, Identifiable { let id: String; let title: String; let detail: String }
    static func parse(_ output: String?) -> [Row] {
        guard let d = output?.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: d) else { return [] }
        var list: [[String: Any]] = []
        if let a = any as? [[String: Any]] { list = a }
        else if let o = any as? [String: Any], let a = o.values.compactMap({ $0 as? [[String: Any]] }).first { list = a }
        func pick(_ o: [String: Any], _ keys: [String]) -> String? { keys.compactMap { o[$0] as? String }.first { !$0.isEmpty } }
        return list.compactMap { o in
            guard let id = pick(o, ["id", "session", "sessionId", "name"]) else { return nil }
            return Row(id: id, title: pick(o, ["folder", "title", "project", "name"]) ?? id, detail: pick(o, ["state", "status", "result"]) ?? "")
        }
    }
    /// The lines that contain `query` (not case-sensitive); all of them for an empty query.
    static func filter(_ text: String, _ query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return text }
        return text.components(separatedBy: "\n").filter { $0.range(of: q, options: .caseInsensitive) != nil }.joined(separator: "\n")
    }
}

extension RemoteLog {
    /// What the result page shows: the output, cut to the lines that hold the search text.
    static func shown(_ output: String?, query: String) -> String { RemoteRows.filter(output ?? "", query) }
}
