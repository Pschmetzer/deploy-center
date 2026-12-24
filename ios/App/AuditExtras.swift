// More of the audit log (ideas 74 items 306, 307, 310, 336): its events per month for Insights, a log of invented entries
// for the demo, the one line the start check shows under "Limits and keys", and an export of one project's lines. Pure
// logic (Foundation only, tested by ios/Tests/audit-tests.swift). It reads the log's text; AuditTrail keeps the file.

import Foundation

extension AuditLog {
    /// Item 306: the entries per month ("YYYY-MM", UTC) and event, oldest month first. A line without a readable time or
    /// event is left out.
    struct MonthCount: Equatable {
        var month: String
        var total: Int
        var byEvent: [String: Int]
    }

    static func perMonth(_ text: String) -> [MonthCount] {
        var by: [String: [String: Int]] = [:]
        for l in text.split(separator: "\n") {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any],
                  let at = o["at"] as? String, at.count >= 7, let ev = o["event"] as? String, !ev.isEmpty else { continue }
            let m = String(at.prefix(7))
            guard m.dropFirst(4).first == "-", Int(m.prefix(4)) != nil, Int(m.suffix(2)) != nil else { continue }
            by[m, default: [:]][ev, default: 0] += 1
        }
        return by.keys.sorted().map { MonthCount(month: $0, total: by[$0]!.values.reduce(0, +), byEvent: by[$0]!) }
    }

    /// Item 307: a short log of invented entries for the demo mode, with a chain that holds. Made-up projects and people.
    static func demo(now: Date) -> String {
        let h: TimeInterval = 3600
        let entries: [Entry] = [
            Entry(at: now - 30 * h, event: .teamLoaded, platform: "GitHub", name: "", detail: "deploy-center.json from acme/platform-config at 3f2a9c1d4e5b", teamFile: "3f2a9c1d4e5b"),
            Entry(at: now - 26 * h, event: .deployStarted, platform: "Vercel", name: "shop-web", detail: "Started from the iPhone", by: "dev-one", sha: "9b1d2e4"),
            Entry(at: now - 20 * h, event: .refused, platform: "Render", name: "shop-api", detail: "deploy refused: freeze.active, approval.missing; policy 3f2a9c1d4e5b", by: "dev-two"),
            Entry(at: now - 8 * h, event: .keyChecked, platform: "Vercel", name: "", detail: "Works, expires in 41 days"),
            Entry(at: now - 3 * h, event: .incidentStarted, platform: "Render", name: "shop-api", detail: "Checkout errors", by: "dev-one"),
            Entry(at: now - 2 * h, event: .rollbackStarted, platform: "Render", name: "shop-api", detail: "To 7c4e2a1", by: "dev-one", sha: "7c4e2a1"),
            Entry(at: now - 1 * h, event: .incidentEnded, platform: "Render", name: "shop-api", detail: "Live again", by: "dev-one"),
        ]
        var t = ""
        for e in entries { if let n = appending(e, to: t) { t = n } }
        return t
    }

    /// What a refusal's detail says, as Policy.auditEntry writes it ("deploy refused: a.b, c.d; policy <hash>"): the codes
    /// of its reasons and the policy version. nil for any other detail: it is then shown as written.
    static func refusal(_ detail: String) -> (codes: [String], version: String)? {
        guard let start = detail.range(of: " refused: "), !detail[..<start.lowerBound].contains(" "),
              let end = detail.range(of: "; policy ", range: start.upperBound..<detail.endIndex) else { return nil }
        let codes = detail[start.upperBound..<end.lowerBound].components(separatedBy: ", ").filter { !$0.isEmpty }
        return codes.isEmpty ? nil : (codes, String(detail[end.upperBound...]))
    }

    /// Item 310: the line the check at start shows under "Limits and keys"; ok is false while a link does not match.
    static func startCheck(_ text: String) -> (ok: Bool, text: String) {
        let c = verify(text)
        if c.lines == 0 { return (true, L("Audit log: no entries yet.", "Audit-Log: noch keine Einträge.")) }
        if c.ok {
            return (true, L("Audit log: \(c.lines) entries, the chain holds.", "Audit-Log: \(c.lines) Einträge, die Kette hält."))
        }
        let open = c.broken.filter { !c.noted.contains($0) }
        if open.isEmpty {
            return (false, L("Audit log: the chain broke before line \(c.broken.map(String.init).joined(separator: ", ")); noted, the log goes on.",
                             "Audit-Log: Die Kette brach vor Zeile \(c.broken.map(String.init).joined(separator: ", ")); vermerkt, das Log geht weiter."))
        }
        return (false, L("Audit log: the chain is broken before line \(open.map(String.init).joined(separator: ", ")). An entry was changed or removed.",
                         "Audit-Log: Die Kette ist vor Zeile \(open.map(String.init).joined(separator: ", ")) gebrochen. Ein Eintrag wurde geändert oder entfernt."))
    }

    /// Item 336: one project's lines, exactly as written (so each line's hash is the one in the full log), with their line
    /// numbers in the full log. Their chain does not hold on its own (the lines between are missing): an auditor checks the
    /// full log once and then finds each line of this export in it by its hash.
    struct ProjectExport: Equatable {
        var text: String
        var lineNumbers: [Int]
        var hashes: [String]
    }

    static func export(project: String, from text: String) -> ProjectExport {
        var out = ProjectExport(text: "", lineNumbers: [], hashes: [])
        for (i, l) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !l.isEmpty {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any], o["name"] as? String == project else { continue }
            out.text += l + "\n"
            out.lineNumbers.append(i + 1)
            out.hashes.append(hash(ofLine: String(l)))
        }
        return out
    }

    /// One block of the audit view: a calendar day of this phone, or (`day` nil, last) the lines without a readable time.
    struct DayRows: Equatable { var day: Date?; var rows: [Row] }

    /// The rows by day, newest day and newest entry first (the log is written in UTC; the day is the one of `calendar`).
    static func days(_ rows: [Row], calendar: Calendar) -> [DayRows] {
        let iso = ISO8601DateFormatter()
        // Later in the file is newer: that settles two entries of the same second.
        let timed = rows.enumerated().map { (i: $0.offset, at: iso.date(from: $0.element.at), row: $0.element) }
        let by = Dictionary(grouping: timed) { $0.at.map { calendar.startOfDay(for: $0) } }
        let order: [Date?] = by.keys.compactMap { $0 }.sorted(by: >).map { $0 } + (by[nil] == nil ? [] : [nil])
        return order.map { day in
            DayRows(day: day, rows: by[day]!.sorted { a, b in (a.at ?? .distantPast, a.i) > (b.at ?? .distantPast, b.i) }.map { $0.row })
        }
    }

    /// Only the rows of `now`'s day; a row without a readable time is not "today".
    static func today(_ rows: [Row], now: Date, calendar: Calendar) -> [Row] {
        let iso = ISO8601DateFormatter()
        return rows.filter { r in iso.date(from: r.at).map { calendar.isDate($0, inSameDayAs: now) } ?? false }
    }

    enum Period: Hashable { case today, week, all }

    /// What the log screen shows: a period, one kind of action, one project, and words of the search field.
    static func filtered(_ rows: [Row], period: Period, event: String = "", project: String = "", search: String = "",
                         now: Date, calendar: Calendar) -> [Row] {
        let iso = ISO8601DateFormatter()
        var out = rows
        switch period {
        case .today: out = today(out, now: now, calendar: calendar)
        case .week:
            let from = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
            out = out.filter { r in iso.date(from: r.at).map { $0 >= from } ?? false }
        case .all: break
        }
        if !event.isEmpty { out = out.filter { $0.event == event } }
        if !project.isEmpty { out = out.filter { $0.name == project } }
        let words = search.trimmingCharacters(in: .whitespaces)
        if words.isEmpty { return out }
        return out.filter { r in [r.name, r.platform, r.detail, r.by, r.sha, r.ticket].contains { $0.localizedCaseInsensitiveContains(words) } }
    }

    /// What happened, in words; an event this version does not know stays its code.
    static func title(_ code: String) -> String {
        guard let e = Event(rawValue: code) else { return code }
        switch e {
        case .deployStarted: return L("Deploy started", "Deploy gestartet")
        case .rollbackStarted: return L("Rollback started", "Zurückrollen gestartet")
        case .cancelled: return L("Deploy cancelled", "Deploy abgebrochen")
        case .verified: return L("Live state confirmed", "Live-Stand bestätigt")
        case .refused: return L("Refused by the policy", "Von den Regeln abgelehnt")
        case .keyAdded: return L("Key added", "Schlüssel hinzugefügt")
        case .keyRemoved: return L("Key removed", "Schlüssel entfernt")
        case .keyChecked: return L("Key checked", "Schlüssel geprüft")
        case .keyReplaced: return L("Key replaced", "Schlüssel ersetzt")
        case .keysRewritten: return L("Keys written again", "Schlüssel neu geschrieben")
        case .keySuspected: return L("Key reported as known", "Schlüssel als bekannt gemeldet")
        case .accessReviewed: return L("Access reviewed", "Zugriffe geprüft")
        case .identityChanged: return L("Login changed", "Anmeldung geändert")
        case .accessLost: return L("Access lost", "Zugriff verloren")
        case .settingsImported: return L("Settings imported", "Einstellungen importiert")
        case .settingsExported: return L("Settings exported", "Einstellungen exportiert")
        case .managedChanged: return L("Managed configuration changed", "Verwaltete Konfiguration geändert")
        case .lockChanged: return L("App lock changed", "App-Sperre geändert")
        case .unlockFailed: return L("Unlock failed", "Entsperren fehlgeschlagen")
        case .exported: return L("Audit log exported", "Audit-Log exportiert")
        case .incidentStarted: return L("Incident started", "Vorfall begonnen")
        case .incidentEnded: return L("Incident ended", "Vorfall beendet")
        case .roleChanged: return L("Role changed", "Rolle geändert")
        case .breakGlass: return L("Emergency deploy", "Notfall-Deploy")
        case .followup: return L("Note on an emergency deploy", "Notiz zum Notfall-Deploy")
        case .dataDeleted: return L("Data deleted", "Daten gelöscht")
        case .chainRestarted: return L("Broken chain noted", "Bruch der Kette vermerkt")
        case .appUpdated: return L("App updated", "App aktualisiert")
        case .teamLoaded: return L("Team rules read", "Teamregeln gelesen")
        case .observerChanged: return L("Observer mode changed", "Beobachter-Modus geändert")
        case .autoDeployOn: return L("Auto-deploy switched on", "Auto-Deploy eingeschaltet")
        case .note: return L("Note", "Notiz")
        case .unclear: return L("Start unclear", "Start unklar")
        case .clarified: return L("Start clarified", "Start geklärt")
        case .accountRelabeled: return L("Account label changed", "Konto umbenannt")
        case .approvalSeen: return L("Approvals checked", "Freigaben geprüft")
        case .macPaired: return L("Mac paired", "Mac gekoppelt")
        case .diagnosticsExported: return L("Diagnostics shared", "Diagnose geteilt")
        }
    }

    /// The manifest of a project export (kind `deploy-center-audit-export-project`), next to the full log's manifest.
    static func exportManifestJSON(_ x: ProjectExport, project: String, full: Manifest, exportedAt: Date) -> String {
        let o: [String: Any] = [
            "kind": "deploy-center-audit-export-project", "project": project, "exportedAt": stamp(exportedAt),
            "lines": x.lineNumbers.count, "lineNumbers": x.lineNumbers, "hashes": x.hashes,
            "fullLog": ["lines": full.lines, "lastHash": full.lastHash.map { $0 as Any } ?? NSNull(), "chainOK": full.chainOK] as [String: Any],
            "note": "These lines are a part of the full log: their chain does not hold on its own. Each hash is the SHA-256 of a line of the full log.",
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]) else { return "{}" }
        return String(data: d, encoding: .utf8) ?? "{}"
    }
}
