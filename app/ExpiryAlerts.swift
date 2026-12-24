// Deploy Center — warns before a domain registration runs out: once at 14, 7 and 1 day left (and once when it has
// run out). Pure decision plus a small memory of what was said, so a check never repeats a warning. It only notifies;
// it renews nothing and blocks nothing.

import Foundation

enum ExpiryAlerts {
    static let steps = [14, 7, 1]

    /// The step a domain is in: the smallest of 14, 7, 1 that its days left fall under; 0 when it ran out; nil when
    /// there is no reason yet or no date. Pure.
    static func step(daysLeft: Int?) -> Int? {
        guard let d = daysLeft else { return nil }
        if d < 0 { return 0 }
        return steps.filter { d <= $0 }.min()
    }

    /// The domains to speak about now: those whose step is lower than the last one said (or never said). Returns the
    /// domain, its step and the new memory. Pure.
    static func due(_ domains: [DomainExpiryReport.Domain], said: [String: Int]) -> (alerts: [(domain: DomainExpiryReport.Domain, step: Int)], said: [String: Int]) {
        var memory = said
        var out: [(DomainExpiryReport.Domain, Int)] = []
        for d in domains {
            // Date unknown (a failed lookup): keep what was said. Known and far off: renewed, the next run speaks again.
            guard d.daysLeft != nil else { continue }
            guard let s = step(daysLeft: d.daysLeft) else { memory[d.domain] = nil; continue }
            if let last = memory[d.domain], last <= s { continue }
            memory[d.domain] = s
            out.append((d, s))
        }
        return (out, memory)
    }

    static func text(_ d: DomainExpiryReport.Domain, step: Int, demo: Bool = Demo.on) -> (title: String, body: String) {
        let n = d.daysLeft ?? 0
        // Only the domain gets a stand-in, so the warning still says what it is about.
        let domain = demo ? Demo.standIn(d.domain) : d.domain
        let title = step == 0 ? L("\(domain): the registration has run out", "\(domain): die Registrierung ist abgelaufen")
            : L("\(domain): the registration ends in \(n) \(n == 1 ? "day" : "days")", "\(domain): die Registrierung endet in \(n) \(n == 1 ? "Tag" : "Tagen")")
        return (title, d.expires.map { String($0.prefix(10)) } ?? "")
    }

    private static let key = "domainExpirySaid"
    static func load(_ d: UserDefaults = .standard) -> [String: Int] { (d.dictionary(forKey: key) as? [String: Int]) ?? [:] }
    static func save(_ m: [String: Int], _ d: UserDefaults = .standard) { d.set(m, forKey: key) }

    /// After a check: tells what is new. Notifications only; the Mac keeps its own quiet hours.
    @MainActor static func announce(_ r: DomainExpiryReport) {
        let (alerts, memory) = due(r.domains, said: load())
        save(memory)
        for a in alerts {
            let t = text(a.domain, step: a.step)
            Notify.post(t.title, t.body, failed: true)
        }
    }
}
