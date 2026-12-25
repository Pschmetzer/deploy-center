// Deploy Center — the health card's points that `deploys doctor` does not answer: the Anthropic key,
// the routine token of a cloud autofix, the guard's schedule, the MCP entry in Claude's config and
// the disk space for the journal. Reads only; nothing is switched on or started.

import Foundation

/// What was found. Nil (or false) means "not asked" or "not used here": such a point has no line.
struct HealthFacts: Equatable {
    /// A key that is there, and what `deploys ai verify` said against it (nil: it works).
    var aiKey = false
    var aiKeyError: String? = nil
    /// Autofix runs through the cloud routine here, so it needs the routine token.
    var routineNeeded = false
    var routineToken = false
    var routineTokenDays: Int? = nil
    var guardEnabled: Bool? = nil
    var guardOverdueHours: Int? = nil
    /// "Claude Desktop", "Claude Code" with our MCP entry, and whether it points to a place that is gone.
    var mcp: [String: Bool] = [:]
    var freeBytes: Int64? = nil

    /// Below this the journal (and the app's other files) may not be written any more.
    static let lowDisk: Int64 = 500_000_000

    private struct Autofix: Decodable { let engine: String?; let routine: String?; let token: Bool?; let scheduled: Bool? }

    static func gather(now: Date = Date()) async -> HealthFacts {
        var f = HealthFacts()
        if let s = await ClaudeAI.status(), s.key {
            f.aiKey = true
            // Free: it looks up the chosen model with the key.
            do { _ = try await Tool.run(["ai", "verify"], timeout: 30, background: true) }
            catch { f.aiKeyError = LogTools.maskSecrets(error.localizedDescription) }
        }
        if let a = try? await Tool.json(["autofix", "status", "--json"], as: Autofix.self, timeout: 30, background: true),
           a.engine == "cloud", a.scheduled == true || a.routine != nil {
            f.routineNeeded = true
            f.routineToken = a.token ?? false
            f.routineTokenDays = KeychainAge.saved("deploy-center-routine").map { max(0, Int(now.timeIntervalSince($0)) / 86400) }
        }
        if let g = try? await Tool.json(["guard", "status", "--json"], as: GuardStatus.self, timeout: 20, background: true) {
            f.guardEnabled = g.enabled
            f.guardOverdueHours = g.overdue(now: now).map { Int($0 / 3600) }
        }
        for (name, path) in [("Claude Desktop", ClaudeEnv.desktopConfig), ("Claude Code", ClaudeEnv.codeConfig)] {
            if let e = ClaudeConfig.entry(FileManager.default.contents(atPath: path)) { f.mcp[name] = ClaudeConfig.stale(e) }
        }
        // The journal's folder may not exist yet: its nearest parent is on the same volume.
        var dir = Journal.dir
        while !FileManager.default.fileExists(atPath: dir.path), dir.path.count > 1 { dir.deleteLastPathComponent() }
        f.freeBytes = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        return f
    }
}

extension Health {
    nonisolated static func extraChecks(_ f: HealthFacts) -> [HealthCheck] {
        var out: [HealthCheck] = []
        func add(_ id: String, _ group: String, _ ok: Bool, _ text: String, _ fix: String) {
            out.append(HealthCheck(id: id, group: group, ok: ok, text: text, fix: ok ? nil : fix))
        }
        if f.aiKey {
            add("aikey", "Claude", f.aiKeyError == nil,
                f.aiKeyError.map { L("The Anthropic API key could not be confirmed: \($0)", "Der Anthropic-API-Schlüssel ließ sich nicht bestätigen: \($0)") }
                    ?? L("The Anthropic API key works.", "Der Anthropic-API-Schlüssel funktioniert."),
                L("Check or replace it in \(SettingsTab.claude.path).", "Unter \(SettingsTab.claude.path) prüfen oder ersetzen."))
        }
        if f.routineNeeded {
            if !f.routineToken {
                add("autofixtoken", "Autofix", false, L("Autofix has no routine token: nothing is handed over.", "Autofix hat kein Routine-Token: Nichts wird übergeben."),
                    "pbpaste | deploys autofix set-token")
            } else if let n = f.routineTokenDays, n >= TokenAge.limitDays {
                add("autofixtoken", "Autofix", false, L("The autofix routine token is \(n) days old.", "Das Autofix-Routine-Token ist \(n) Tage alt."),
                    L("Generate a new one and save it: pbpaste | deploys autofix set-token", "Ein neues erzeugen und speichern: pbpaste | deploys autofix set-token"))
            } else {
                add("autofixtoken", "Autofix", true, L("The autofix routine token is saved.", "Das Autofix-Routine-Token ist gespeichert."), "")
            }
        }
        if let on = f.guardEnabled {
            if let h = f.guardOverdueHours {
                add("guard", L("Scheduled jobs", "Geplante Aufgaben"), false,
                    L("The guard is scheduled but has not run for \(plural(h, "hour", "hours")).", "Der Wächter ist geplant, lief aber seit \(plural(h, "Stunde", "Stunden")) nicht."),
                    "deploys guard schedule on")
            } else {
                add("guard", L("Scheduled jobs", "Geplante Aufgaben"), true,
                    on ? L("The guard is scheduled.", "Der Wächter ist geplant.")
                       : L("The guard is not scheduled (optional).", "Der Wächter ist nicht geplant (optional)."), "")
            }
        }
        for (name, stale) in f.mcp.sorted(by: { $0.key < $1.key }) {
            add("mcp-" + name, "MCP", !stale,
                stale ? L("The MCP entry of \(name) points to a place that is gone.", "Der MCP-Eintrag von \(name) zeigt auf einen Ort, den es nicht mehr gibt.")
                      : L("The MCP entry of \(name) is current.", "Der MCP-Eintrag von \(name) ist aktuell."),
                L("Connect again in \(SettingsTab.claude.path).", "Unter \(SettingsTab.claude.path) neu verbinden."))
        }
        if let free = f.freeBytes {
            let mb = free / 1_000_000
            add("disk", "deploys", free >= HealthFacts.lowDisk,
                free >= HealthFacts.lowDisk ? L("Enough disk space for the journal.", "Genug Plattenplatz für das Journal.")
                    : L("Only \(mb) MB free: the journal may not be written.", "Nur \(mb) MB frei: Das Journal wird vielleicht nicht geschrieben."),
                L("Free some space on this disk.", "Auf dieser Platte Platz schaffen."))
        }
        return out
    }
}
