// Deploy Center — DORA metrics (`deploys dora`, lib/x-dora.sh): deployment frequency, lead time for changes, change
// failure rate and time to restore of the last 30 days. The command palette (⌘K) copies them; the lead time needs
// gh (merge times of the pull requests the journal names), so the CLI reads it. Reads only.

import Foundation

struct DoraReport: Decodable, Equatable {
    struct Bands: Decodable, Equatable { let frequency: String?; let leadTime: String?; let changeFailureRate: String?; let timeToRestore: String? }
    let days: Int
    let deploys: Int
    let perDay: Double
    let leadTime: Int?
    let changeFailureRate: Double?
    let timeToRestore: Int?
    let bands: Bands

    /// What `deploys dora --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> DoraReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(DoraReport.self, from: data)
    }

    /// "42 min", "12.5 h", "3.2 days" ("42 Min.", "12,5 Std.", "3,2 Tage"): the CLI's steps, written as the
    /// app's language writes them. Pure.
    static func duration(_ s: Int) -> String {
        if s < 3600 { return "\((s + 30) / 60) " + L("min", "Min.") }
        if s < 172_800 { return uiNumber(Double(s) / 3600, digits: 1...1) + L(" h", " Std.") }
        return uiNumber(Double(s) / 86400, digits: 1...1) + L(" days", " Tage")
    }

    /// One line for the toast after copying. Pure.
    var line: String {
        var parts = [L("\(deploys) live", "\(deploys) live")]
        if let l = leadTime { parts.append(L("lead time ", "Durchlaufzeit ") + Self.duration(l)) }
        if let c = changeFailureRate { parts.append(L("failure rate ", "Fehlerquote ") + "\(c.formatted(.number.precision(.fractionLength(0...1))))%") }
        if let r = timeToRestore { parts.append(L("restore ", "Wiederherstellung ") + Self.duration(r)) }
        return "DORA: " + parts.joined(separator: " · ")
    }

    /// Runs `deploys dora --markdown` and `--json`, copies the Markdown, says the figures. Off the main thread.
    @MainActor static func copy(_ store: Store) async {
        let a = await Tool.answer(["dora", "--markdown"], timeout: 120)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the DORA metrics. In the terminal: deploys dora", "Die DORA-Kennzahlen ließen sich nicht lesen. Im Terminal: deploys dora"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        let r = parse(try? await Tool.run(["dora", "--json"], timeout: 120))
        store.show(Store.Toast(text: (r?.line ?? "DORA") + L(" – copied", " – kopiert"), ok: true))
    }
}
