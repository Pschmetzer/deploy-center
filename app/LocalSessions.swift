// Deploy Center — The session counter in the menu: how many Claude Code sessions run on this Mac, a green or yellow
// dot against a high threshold (20-30 sessions are fine), and a "Bundle tasks" menu: sessions started together on one
// repo beyond the first few (they should have been one to three sessions), the same task twice, two in one folder, idle. The figures come from `deploys local-sessions --json` (lib/localsessions.sh). Read-only: a session is
// ended only after a click and a confirmation (`deploys local-sessions stop <pid> --yes`). Cloud sessions are app/Sessions.swift.

import AppKit
import SwiftUI

struct LocalSessionsSnapshot: Decodable, Equatable {
    struct Count: Decodable, Equatable { let count: Int; let max: Int; let over: Bool }
    struct Cloud: Decodable, Equatable { let count: Int?; let max: Int; let status: String }
    struct Twin: Decodable, Equatable { let title: String; let pids: [Int] }
    struct Folder: Decodable, Equatable { let cwd: String; let folder: String; let pids: [Int] }
    /// More than `keep` sessions started within burstMin minutes on one repo; `extra` are the ones beyond `keep`.
    struct Burst: Decodable, Equatable { let repo: String; let folder: String; let count: Int; let keep: Int; let pids: [Int]; let extra: [Int]; let from: Int; let to: Int }
    let level: String
    let local: Count
    let cloud: Cloud
    let idleMin: Int
    let burstMin: Int
    let bundleTo: Int
    let sessions: [LocalClaudeSession]
    let bursts: [Burst]
    let duplicates: [Twin]
    let sameFolder: [Folder]
    let idle: [Int]
    let hint: String?
}

struct LocalClaudeSession: Decodable, Equatable, Identifiable {
    let pid: Int
    let sessionId: String
    let cwd: String
    let title: String
    let state: String
    let folder: String
    let idleMin: Int?
    let cpu: Double
    let mb: Int
    let duplicate: Bool
    let sameFolder: Bool
    let burst: Bool
    let burstExtra: Bool
    let idle: Bool
    /// When the task was created (epoch seconds); older scripts do not send it.
    var created: Double? = nil
    var id: Int { pid }
}

/// Which model each running session answers with, from the end of its transcript on this Mac. Read-only.
enum LocalSessionModels {
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String: (size: UInt64, model: String)] = [:]
        func get(_ p: String) -> (size: UInt64, model: String)? { lock.lock(); defer { lock.unlock() }; return seen[p] }
        func set(_ p: String, _ size: UInt64, _ model: String) { lock.lock(); defer { lock.unlock() }; seen[p] = (size, model) }
    }
    private static let cache = Cache()
    /// The model of the newest answer of the session itself (not of a subagent) in a transcript's tail.
    nonisolated static func model(inTail text: String) -> String? {
        for line in text.split(separator: "\n").reversed() where line.contains("\"model\"") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  o["type"] as? String == "assistant", o["isSidechain"] as? Bool != true,
                  let m = (o["message"] as? [String: Any])?["model"] as? String, m.hasPrefix("claude-") else { continue }
            return m
        }
        return nil
    }

    /// "claude-sonnet-4-5-20250929" → "Sonnet 4.5".
    nonisolated static func name(_ id: String) -> String {
        let parts = id.split(separator: "-").dropFirst().map(String.init)
        let family = parts.first { $0.first?.isLetter ?? false } ?? id
        let version = parts.filter { $0.count < 4 && $0.allSatisfy(\.isNumber) }.joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " " + version)
    }

    /// "Models: Sonnet 5.5 ×3 · Opus 5.5 ×1"; nil when none is known.
    nonisolated static func line(_ counts: [String: Int]) -> String? {
        guard !counts.isEmpty else { return nil }
        let list = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        return L("Models: ", "Modelle: ") + list.map { "\($0.key) ×\($0.value)" }.joined(separator: " · ")
    }

    nonisolated private static func transcript(session: String, cwd: String, projects: URL) -> URL? {
        guard !session.isEmpty, !session.contains("/"), !session.contains("..") else { return nil }
        let file = session + ".jsonl", fm = FileManager.default
        let enc = String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "-" })
        let direct = projects.appendingPathComponent(enc).appendingPathComponent(file)
        if fm.fileExists(atPath: direct.path) { return direct }
        // A session found by listing the project folders is remembered: the next poll goes straight to it.
        found.lock(); let known = foundPaths[projects.path + "|" + file]; found.unlock()
        if let known, fm.fileExists(atPath: known.path) { return known }
        let dirs = (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        let hit = dirs.map { $0.appendingPathComponent(file) }.first { fm.fileExists(atPath: $0.path) }
        if let hit {
            found.lock(); if foundPaths.count > 500 { foundPaths = [:] }; foundPaths[projects.path + "|" + file] = hit; found.unlock()
        }
        return hit
    }
    nonisolated private static let found = NSLock()
    nonisolated(unsafe) private static var foundPaths: [String: URL] = [:]

    /// Sessions per model name.
    nonisolated static func counts(_ sessions: [(id: String, cwd: String)]) -> [String: Int] {
        let base = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let projects = base.appendingPathComponent("projects")
        var out: [String: Int] = [:]
        for s in sessions {
            guard let f = transcript(session: s.id, cwd: s.cwd, projects: projects),
                  let h = try? FileHandle(forReadingFrom: f) else { continue }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            // An unchanged transcript (same size) keeps its model: the tail is not read again.
            if let c = cache.get(f.path), c.size == size { out[name(c.model), default: 0] += 1; continue }
            try? h.seek(toOffset: size - min(size, 262_144))
            guard let data = try? h.readToEnd(), let m = model(inTail: String(decoding: data, as: UTF8.self)) else { continue }
            cache.set(f.path, size, m)
            out[name(m), default: 0] += 1
        }
        return out
    }
}

enum LocalSessionsText {
    /// "Claude Code: 9 on this Mac · 4.2 GB" (the cloud sessions have their own line, app/Sessions.swift)
    static func summary(_ s: LocalSessionsSnapshot) -> String {
        let mb = s.sessions.reduce(0) { $0 + $1.mb }
        return L("Claude Code: \(s.local.count) on this Mac", "Claude Code: \(s.local.count) auf diesem Mac") + (mb > 0 ? " · " + PerfText.gb(mb) : "")
    }

    static func threshold(_ s: LocalSessionsSnapshot) -> String {
        s.local.over ? L("Yellow from \(s.local.max): bundle tasks into fewer sessions", "Gelb ab \(s.local.max): Aufgaben in weniger Sitzungen bündeln")
                     : L("Yellow from \(s.local.max)", "Gelb ab \(s.local.max)")
    }

    /// "Shop: 6 started within 4 min – should be 3 at most"
    static func burst(_ b: LocalSessionsSnapshot.Burst) -> String {
        let min = max(0, (b.to - b.from) / 60)
        return L("\(Demo.mask(b.folder)): \(b.count) started within \(min) min – \(b.keep) at most",
                 "\(Demo.mask(b.folder)): \(b.count) innerhalb von \(min) min gestartet – höchstens \(b.keep)")
    }

    static func age(_ m: Int?) -> String {
        guard let m else { return "?" }
        if m < 60 { return "\(m) min" }
        if m < 2880 { return "\(m / 60) h" }
        return L("\(m / 1440) d", "\(m / 1440) T")
    }

    /// The sessions worth closing, each once, in this order: started together beyond the first few, the same task
    /// twice, two in one folder, idle.
    static func candidates(_ s: LocalSessionsSnapshot) -> [LocalClaudeSession] {
        let order: (LocalClaudeSession) -> Int = { $0.burstExtra ? 0 : ($0.duplicate ? 1 : ($0.sameFolder ? 2 : 3)) }
        return s.sessions.filter { $0.burstExtra || $0.duplicate || $0.sameFolder || $0.idle }
            .sorted { (order($0), -($0.idleMin ?? 0)) < (order($1), -($1.idleMin ?? 0)) }
    }

    /// The biggest first, at most 30.
    static func bundlePrompt(_ s: LocalSessionsSnapshot) -> String {
        let lines = candidates(s).map { "- " + line($0) }.joined(separator: "\n")
        return L("Several Claude Code sessions run on this Mac. Bundle their tasks into at most \(s.bundleTo) sessions that work them one after another, and tell me which to end. Change nothing yet.\n\(lines)",
                 "Auf diesem Mac laufen mehrere Claude-Code-Sitzungen. Bündle ihre Aufgaben in höchstens \(s.bundleTo) Sitzungen, die sie nacheinander abarbeiten, und sag mir, welche ich beenden kann. Ändere noch nichts.\n\(lines)")
    }
    static func byMemory(_ s: [LocalClaudeSession]) -> [LocalClaudeSession] { s.sorted { $0.mb > $1.mb } }

    /// Why a session is in the list: "twice", "same folder", "idle 3 h".
    static func reason(_ c: LocalClaudeSession) -> String {
        var r: [String] = []
        if c.burstExtra { r.append(L("started together", "zusammen gestartet")) }
        if c.duplicate { r.append(L("twice", "doppelt")) }
        if c.sameFolder { r.append(L("same folder", "selber Ordner")) }
        if c.idle { r.append(L("idle \(age(c.idleMin))", "untätig \(age(c.idleMin))")) }
        return r.joined(separator: ", ")
    }

    /// Busy right now (its status says so, or more than 20 % CPU): ending it throws away running work.
    static func isWorking(_ c: LocalClaudeSession) -> Bool { c.state == "busy" || c.cpu > 20 }

    static func workingWarning(_ c: LocalClaudeSession) -> String {
        L("This session is working right now (\(Int(c.cpu)) % CPU). Ending it loses what it is doing.",
          "Diese Sitzung arbeitet gerade (\(Int(c.cpu)) % CPU). Beenden verliert, was sie gerade tut.")
    }

    static func name(_ c: LocalClaudeSession) -> String {
        Demo.mask(c.title.isEmpty ? c.folder : c.title)
    }

    static func line(_ c: LocalClaudeSession) -> String {
        "\(name(c)) – \(Demo.mask(c.folder)) – \(reason(c)) – \(PerfText.gb(c.mb))"
    }
}

@MainActor
final class LocalSessionsMonitor: ObservableObject {
    static let shared = LocalSessionsMonitor()
    static let key = "localSessionsIndicator"
    @Published private(set) var snapshot: LocalSessionsSnapshot?
    /// Sessions per model, for the menu.
    @Published private(set) var models: [String: Int] = [:]
    /// What the last click did. The title is kept raw and masked when shown, so turning demo mode on later still hides it.
    enum Outcome: Equatable { case ended(String), failed(String) }
    @Published private(set) var outcome: Outcome?
    var message: String? {
        switch outcome {
        case .ended(let t)?: return L("Ended \(Demo.mask(t))", "\(Demo.mask(t)) beendet")
        case .failed(let e)?: return e
        case nil: return nil
        }
    }
    private var task: Task<Void, Never>?

    var level: PerfLevel? { snapshot.map { $0.level == "yellow" ? .yellow : .green } }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                // A minute, longer on battery in the background or under load (PollPace).
                let f = await MainActor.run { PollPace.now }
                try? await Task.sleep(nanoseconds: 60_000_000_000 * UInt64(f))
            }
        }
    }

    /// One `deploys local-sessions --json` a minute (less often per PollPace) while the line is switched on. When it fails the old figures are
    /// dropped instead of shown as current (the section disappears until the next answer).
    private var failures = 0

    func refresh() async {
        guard UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true else { return }
        do {
            let s = try await Tool.json(["local-sessions", "--json"], as: LocalSessionsSnapshot.self, timeout: 30, background: true)
            if s != snapshot { snapshot = s }
            let ids = s.sessions.map { (id: $0.sessionId, cwd: $0.cwd) }
            let m = await Task.detached(priority: .utility) { LocalSessionModels.counts(ids) }.value
            if m != models { models = m }
            failures = 0
        } catch {
            failures += 1
            if failures >= 3 {
                if snapshot != nil { snapshot = nil }
                if !models.isEmpty { models = [:] }
            }
        }
    }

    /// End one session: only from a click, after the person said yes. True when this call ended it.
    @discardableResult
    func close(_ c: LocalClaudeSession) async -> Bool {
        let a = NSAlert()
        a.messageText = L("End the session “\(LocalSessionsText.name(c))”?", "Sitzung „\(LocalSessionsText.name(c))“ beenden?")
        let why = LocalSessionsText.reason(c), cap = why.prefix(1).uppercased() + why.dropFirst()
        let working = LocalSessionsText.isWorking(c)
        if working { a.alertStyle = .critical }
        a.informativeText = (working ? LocalSessionsText.workingWarning(c) + "\n\n" : "") + L("\(cap). Its transcript file stays; the Claude app may show the session as stopped. Work it has not saved is lost.",
                              "\(cap). Die Transkript-Datei bleibt; die Claude-App zeigt die Sitzung evtl. als gestoppt. Nicht gesicherte Arbeit geht verloren.")
        // The safe answer is the default (Return); ending is the second button.
        a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
        a.addButton(withTitle: L("End session", "Sitzung beenden")).hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return false }
        var ok = false
        do {
            // The session id too: a pid that meanwhile belongs to another session is refused by the CLI.
            _ = try await Tool.run(["local-sessions", "stop", String(c.pid), "--session", c.sessionId, "--yes"], timeout: 30)
            outcome = .ended(c.title.isEmpty ? c.folder : c.title); ok = true
        } catch { outcome = .failed(LogTools.maskSecrets(error.localizedDescription)) }
        await refresh()
        return ok
    }
}

/// The lines in the menu: the count with its dot, and with a hint the "Bundle tasks" menu.
struct LocalSessionsMenuSection: View {
    @ObservedObject var mon = LocalSessionsMonitor.shared
    private func burstLine(_ b: LocalSessionsSnapshot.Burst) -> String { "   " + LocalSessionsText.burst(b) }

    var body: some View {
        if let s = mon.snapshot, let lvl = mon.level {
            Divider()
            Label { Text(LocalSessionsText.summary(s)) } icon: { Image(nsImage: PerfMonitor.dot(lvl)) }
            Text(LocalSessionsText.threshold(s)).font(.caption)
            if let m = LocalSessionModels.line(mon.models) { Text(m).font(.caption) }
            if !s.sessions.isEmpty {
                Menu(L("Memory per session", "Speicher je Sitzung")) {
                    ForEach(LocalSessionsText.byMemory(s.sessions)) { c in
                        Text(LocalSessionsText.name(c) + " – " + PerfText.gb(c.mb))
                    }
                }
            }
            let list = LocalSessionsText.candidates(s)
            if s.hint != nil || !list.isEmpty {
                let extra = s.bursts.reduce(0) { $0 + $1.extra.count }
                Menu(L("Bundle tasks (\(extra) started together, \(s.duplicates.count) twice)", "Aufgaben bündeln (\(extra) zusammen gestartet, \(s.duplicates.count) doppelt)")) {
                    Text(L("Tasks started together belong in one to \(s.bundleTo) sessions that work them one after another.",
                           "Zusammen gestartete Aufgaben gehören in eine bis \(s.bundleTo) Sitzungen, die sie nacheinander abarbeiten."))
                    ForEach(s.bursts, id: \.pids) { b in Text(burstLine(b)) }
                    if !list.isEmpty { Divider() }
                    ForEach(list) { c in
                        Button((LocalSessionsText.isWorking(c) ? "🔴 " : "") + L("End ", "Beenden: ") + LocalSessionsText.line(c) + " …") { Task { await mon.close(c) } }
                    }
                    Divider()
                    Button(L("Copy a bundling prompt for Claude", "Bündel-Prompt für Claude kopieren")) {
                        Pasteboard.copy(LocalSessionsText.bundlePrompt(s))
                    }
                    Text(L("Asks first. Nothing is ended without your click.", "Fragt vorher. Ohne deinen Klick wird nichts beendet."))
                }
            }
            if let m = mon.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
