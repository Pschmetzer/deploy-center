// Deploy Center — messages sent to a running session (`deploys control send`), as bubbles in its chat. They reach the
// session as hook context, so its transcript does not hold them: they are read from the session's inbox (waiting) and
// from the delivery log its hook writes (handed over). Only reads.

import Foundation

enum ChatMail {
    enum State: String, Codable { case waiting, delivered, withdrawn, refused }
    struct Entry: Hashable, Sendable { let at: Double; let text: String }
    struct Box: Sendable { var waiting: [Entry] = [], delivered: [Entry] = [] }

    /// `control/inbox/<session>.jsonl`: one message object per line.
    static func inbox(_ data: Data) -> [Entry] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let at = o["at"] as? NSNumber, let text = o["text"] as? String else { return nil }
            return Entry(at: at.doubleValue, text: text)
        }
    }

    /// `control/delivered-<session>.log`: "time<tab>event<tab>text" per line.
    static func delivered(_ data: Data) -> [Entry] {
        String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count == 3, let at = Double(f[0]) else { return nil }
            return Entry(at: at, text: String(f[2]))
        }
    }

    /// The chat with the last 20 handed over messages at their time and the waiting ones at the end. `seen`: what
    /// waited at an earlier look; one that left the inbox with nothing handed over since was withdrawn (a hand-over
    /// takes the whole inbox).
    static func merged(_ chat: [AgentMessage], box: Box, seen: [Entry]) -> [AgentMessage] {
        func bubble(_ e: Entry, _ state: State) -> AgentMessage {
            AgentMessage(role: "user", text: e.text, at: Date(timeIntervalSince1970: e.at), mail: state)
        }
        var past = box.delivered.suffix(20).map { bubble($0, $0.text.hasPrefix("inbox refused") ? .refused : .delivered) }
        past += seen.filter { e in !box.waiting.contains(e) && !box.delivered.contains { $0.at >= e.at } }.map { bubble($0, .withdrawn) }
        var out = chat
        // Older than the part of the chat that is shown: not piled up at its top.
        let from = chat.first?.at ?? .distantPast
        for m in past.sorted(by: { $0.at < $1.at }) where m.at >= from { out.insert(m, at: out.firstIndex { $0.at > m.at } ?? out.count) }
        return out + box.waiting.map { bubble($0, .waiting) }
    }

    /// The line under a bubble.
    static func line(_ state: State, at: Date) -> String {
        switch state {
        case .waiting: return L("waiting", "wartet")
        case .delivered: return L("delivered at \(uiTimeOrDay(at))", "zugestellt um \(uiTimeOrDay(at))")
        case .withdrawn: return L("withdrawn", "zurückgezogen")
        case .refused: return L("not delivered", "nicht zugestellt")
        }
    }

    private static func files(_ session: String) -> (inbox: URL, delivered: URL) {
        let dir = QuitApps.configDir.appendingPathComponent("control")
        return (dir.appendingPathComponent("inbox/\(session).jsonl"), dir.appendingPathComponent("delivered-\(session).log"))
    }
    /// Changes when one of the two files does.
    static func signature(_ session: String) -> String {
        let f = files(session)
        return (Transcript.signature(f.inbox) ?? "-") + " " + (Transcript.signature(f.delivered) ?? "-")
    }
    static func read(_ session: String) -> Box {
        let f = files(session)
        return Box(waiting: (try? Data(contentsOf: f.inbox)).map { inbox($0) } ?? [],
                   delivered: (try? Data(contentsOf: f.delivered)).map { delivered($0) } ?? [])
    }

    /// What was seen waiting, per session; only while the app runs.
    @MainActor private static var seen: [String: [Entry]] = [:]
    @MainActor static func add(_ box: Box, to chat: [AgentMessage], session: String) -> [AgentMessage] {
        let known = seen[session] ?? []
        let all = known + box.waiting.filter { !known.contains($0) }
        if !all.isEmpty { seen[session] = all }
        return merged(chat, box: box, seen: all)
    }
}
