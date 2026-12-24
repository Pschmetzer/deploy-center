// Deploy Center — Small types of the session list (app/SessionControl.swift): ids missing from it, ended sessions per folder, what a session was handed.

import Foundation

/// Which ids (labels, pins) were missing from the live list, since when and in how many answers in a row.
struct MissingTracker {
    static let minAnswers = 2
    static let minAge: TimeInterval = 24 * 3600
    private var seen: [String: (since: Date, answers: Int)] = [:]

    /// Feed one answer; returns the ids that were missing long enough to be dropped (and forgets them).
    mutating func update(known: Set<String>, live: Set<String>, now: Date = Date()) -> Set<String> {
        var drop: Set<String> = []
        for id in known where !live.contains(id) {
            let e = seen[id] ?? (now, 0)
            seen[id] = (e.since, e.answers + 1)
            if e.answers + 1 >= Self.minAnswers, now.timeIntervalSince(e.since) >= Self.minAge { drop.insert(id) }
        }
        for id in Array(seen.keys) where live.contains(id) || !known.contains(id) || drop.contains(id) { seen[id] = nil }
        return drop
    }
}

/// One folder of `deploys control history --summary --json`: the ended sessions, the most time first.
struct ControlHistoryRow: Decodable, Equatable, Identifiable {
    let folder: String
    let sessions: Int
    let runS: Double
    let tools: Double
    let failures: Double
    var id: String { folder }
}

/// What Deploy Center handed one session (`deploys control log <id> --json`), oldest first (IDEEN-20 3).
struct ControlLog: Decodable, Equatable {
    struct Entry: Decodable, Equatable { let at: Double?; let event: String; let text: String }
    let session: String
    let delivered: [Entry]
}
