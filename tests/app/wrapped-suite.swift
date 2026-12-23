// The year in deploys (Wrapped.swift, `deploys wrapped`): the figures from journal entries, the Markdown.
import Foundation

func suite_wrapped() {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let iso = ISO8601DateFormatter()
    func e(_ at: String, _ name: String, _ result: String, _ s: Double? = nil) -> JournalEntry {
        JournalEntry(at: iso.date(from: at)!, platform: "Vercel", name: name, result: result, seconds: s, detail: nil)
    }
    let entries = [
        e("2025-12-31T10:00:00Z", "old", "live", 10),
        e("2026-01-05T09:00:00Z", "shop", "live", 95), e("2026-01-05T11:00:00Z", "shop", "live", 80),
        e("2026-01-05T12:00:00Z", "api", "failed", 30), e("2026-03-02T08:00:00Z", "api", "live", 300),
        e("2026-03-03T08:00:00Z", "blog", "forced", 42), e("2026-03-04T08:00:00Z", "shop", "live"),
        e("2026-03-05T08:00:00Z", "shop", "rollback"),
    ]
    let w = Wrapped.compute(entries, year: 2026, calendar: cal)
    expect("wrapped: counts", "\(w.live) \(w.failed) \(w.rollbacks) \(w.projects)", "5 1 1 3")
    expect("wrapped: shipped most", "\(w.topProject?.name ?? "") \(w.topProject?.n ?? 0)", "shop 3")
    expect("wrapped: busiest day", w.busiestDay?.day ?? "", "2026-01-05")
    expect("wrapped: busiest month", w.busiestMonth?.month ?? "", "2026-03")
    expect("wrapped: fastest and slowest", "\(w.fastest?.name ?? "") \(w.fastest?.seconds ?? 0) \(w.slowest?.name ?? "") \(w.slowest?.seconds ?? 0)", "blog 42 api 300")
    expect("wrapped: longest run", w.longestRun, 3)
    expect("wrapped: build hours", "\(w.buildHours)", "0.1")
    expect("wrapped: durations", Wrapped.duration(42) + " " + Wrapped.duration(300), "42s 5m 00s")
    let md = Wrapped.markdown(w, mask: { $0.uppercased() })
    expect("wrapped: markdown heading", md.hasPrefix("## " + L("2026 in deploys", "2026 in Deploys")), true)
    expect("wrapped: names through the mask", md.contains("SHOP (3)") && !md.contains("shop"), true)
    let term = [JournalEntry(at: iso.date(from: "2026-04-01T08:00:00Z")!, platform: "vercel", name: "shop", result: "other", seconds: nil, detail: "Started from the terminal"),
                JournalEntry(at: iso.date(from: "2026-04-01T09:00:00Z")!, platform: "cli", name: "disk", result: "live", seconds: nil, detail: "Freed 2 GB")]
    let t = Wrapped.compute(term, year: 2026, calendar: cal)
    expect("wrapped: a terminal start counts, upkeep does not", "\(t.live) \(t.started) \(t.projects)", "0 1 1")
    expect("wrapped: an empty year", Wrapped.markdown(Wrapped.compute(entries, year: 2024, calendar: cal)),
           L("No deploy went live in 2024.", "2024 ging kein Deploy live."))
}
