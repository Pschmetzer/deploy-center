// Deploy Center — how full a session's context is: the input of its last answer (with cache read and write), read from
// the end of its transcript. The same figure and limit as `deploys long-sessions` (lib/x-model-check.sh).

import SwiftUI

struct SessionContext: Equatable, Sendable {
    let tokens: Int
    let max: Int
    /// The transcript's size when it was read: unchanged, it is not read again.
    let size: UInt64
    var full: Bool { tokens > max }

    static let tail: UInt64 = 512 * 1024

    var text: String {
        let k = tokens >= 1000 ? "\(tokens / 1000)k" : "\(tokens)"
        return L("Context \(k)", "Kontext \(k)")
    }

    /// The last answer of the session itself (not of a helper agent) in these transcript lines. Pure.
    static func tokens(tail: Data) -> Int? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], o["type"] as? String == "assistant",
                  o["isSidechain"] as? Bool != true, let m = o["message"] as? [String: Any], m["model"] as? String != "<synthetic>",
                  let u = m["usage"] as? [String: Any] else { continue }
            return ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + (u[$1] as? Int ?? 0) }
        }
        return nil
    }

    /// `contextMax` of long-sessions.json; `deploys long-sessions limits` shows the same.
    static func limit(file: String = (ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"] ?? NSHomeDirectory() + "/.config/deploys") + "/long-sessions.json") -> Int {
        let o = FileManager.default.contents(atPath: file).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let n = o?["contextMax"] as? Int ?? -1
        return n >= 0 ? n : 200_000
    }

    static func read(_ path: String?, known: SessionContext?) async -> SessionContext? {
        guard let path, !path.isEmpty, let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return nil }
        let max = limit()
        if let known, known.size == size, known.max == max { return known }
        guard (try? h.seek(toOffset: size > tail ? size - tail : 0)) != nil, let data = try? h.readToEnd() else { return known }
        // A huge tool result can fill the whole end: the figure read before stays then.
        guard let n = tokens(tail: data) else { return known.map { SessionContext(tokens: $0.tokens, max: max, size: size) } }
        return SessionContext(tokens: n, max: max, size: size)
    }
}

extension ControlSession {
    func with(_ context: SessionContext?) -> ControlSession { var s = self; s.context = context; return s }
}

extension SessionControlText {
    /// A quiet hint to start afresh (IDEEN-24 7): the context is over the limit; without a known context, after eight
    /// hours. Only a hint; nothing is ended.
    static func longHint(_ s: ControlSession, now: Date) -> String? {
        guard s.live else { return nil }
        if let c = s.context { return c.full ? L("\(c.text) – maybe time to start afresh", "\(c.text) – vielleicht neu beginnen") : nil }
        guard let start = s.startedAt, start > 0 else { return nil }
        let run = Int(now.timeIntervalSince1970 - start)
        guard run >= 8 * 3600 else { return nil }
        return L("Running for \(span(run)) – maybe time to start afresh", "Läuft seit \(span(run)) – vielleicht neu beginnen")
    }
}

/// The row's line: the context, orange over the limit with the hint; a long run without a known context as before.
struct SessionContextLine: View {
    let session: ControlSession

    var body: some View {
        if let h = SessionControlText.longHint(session, now: Date()) {
            Label(h, systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(session.context == nil ? Color.secondary : Color.orange)
                .help(L("A long session carries a long context; a new one is often quicker. Nothing is ended here.",
                        "Eine lange Sitzung trägt viel Kontext; eine neue ist oft schneller. Hier wird nichts beendet."))
        } else if let c = session.context, session.live {
            Text(c.text).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help(L("What the session's last answer read", "Was die letzte Antwort der Session gelesen hat"))
        }
    }
}
