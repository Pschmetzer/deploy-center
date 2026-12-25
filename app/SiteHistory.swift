// Deploy Center — what the site checks saw: a 24-hour bar per project, certificates that end soon,
// and the JSON rule of the text check ("status == ok").

import SwiftUI

enum SiteHistory {
    struct Hour: Equatable {
        let start: Date
        /// nil: not asked in that hour. false: at least one answer was broken.
        let up: Bool?
        let detail: String
    }

    /// The last 24 hours, oldest first.
    static func hours(_ checks: [SiteLog.Check], now: Date = Date()) -> [Hour] {
        (0..<24).map { n in
            let start = now.addingTimeInterval(Double(n - 24) * 3600), end = start.addingTimeInterval(3600)
            // A merged check covers every hour from its first answer to its last.
            let inside = checks.filter { $0.t > start.timeIntervalSince1970 && ($0.from ?? $0.t) <= end.timeIntervalSince1970 }
            let last = inside.last { !$0.ok } ?? inside.last
            let words = [last?.code.map { "HTTP \($0)" }, last?.ms.map { "\($0) ms" }].compactMap { $0 }.joined(separator: ", ")
            return Hour(start: start, up: inside.isEmpty ? nil : inside.allSatisfy(\.ok), detail: words)
        }
    }

    /// Certificates ending within 30 days, soonest first.
    static func endingSoon(_ ends: [String: Double], now: Date = Date()) -> [(key: String, end: Date)] {
        ends.map { (key: $0.key, end: Date(timeIntervalSince1970: $0.value)) }
            .filter { $0.end.timeIntervalSince(now) < 30 * 86_400 }
            .sorted { ($0.end, $0.key) < ($1.end, $1.key) }
    }

    static let certKey = "certEnds"
    static func noteCertificate(_ project: String, ends: Date, defaults: UserDefaults = .standard) {
        var all = (defaults.dictionary(forKey: certKey) as? [String: Double]) ?? [:]
        all[project] = ends.timeIntervalSince1970
        defaults.set(all, forKey: certKey)
    }

    /// "status == ok" (or "data.state == ready"): a field of the JSON the check path answers with.
    nonisolated static func jsonRule(_ text: String) -> (path: [String], want: String)? {
        let parts = text.components(separatedBy: "==")
        guard parts.count == 2 else { return nil }
        let path = parts[0].trimmingCharacters(in: .whitespaces), want = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
        guard !path.isEmpty, !want.isEmpty, path.unicodeScalars.allSatisfy(ok.contains) else { return nil }
        return (path.split(separator: ".").map(String.init), want)
    }

    nonisolated static func jsonHolds(_ body: String, path: [String], want: String) -> Bool {
        var v = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed])
        for p in path { v = (v as? [String: Any])?[p] }
        switch v {
        case let s as String: return s.caseInsensitiveCompare(want) == .orderedSame
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return want.lowercased() == (n.boolValue ? "true" : "false") }
            return Double(want) == n.doubleValue
        default: return false
        }
    }
}

struct SiteHourBar: View {
    let checks: [SiteLog.Check]

    var body: some View {
        let hours = SiteHistory.hours(checks)
        if hours.contains(where: { $0.up != nil }) {
            HStack(spacing: 1) {
                ForEach(Array(hours.enumerated()), id: \.offset) { _, h in
                    Rectangle().fill(h.up == nil ? Color.secondary.opacity(0.2) : h.up == true ? Color.good : Color.dangerText)
                        .frame(width: 6, height: 14)
                        .help(uiDate(h.start, date: .omitted, time: .shortened) + " – " + (h.up == nil
                              ? L("not checked", "nicht geprüft")
                              : (h.up == true ? L("answered", "geantwortet") : L("did not answer properly", "nicht richtig geantwortet")) + (h.detail.isEmpty ? "" : " (\(h.detail))")))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Site checks of the last 24 hours: \(hours.filter { $0.up == false }.count) hours with problems",
                                  "Seiten-Prüfungen der letzten 24 Stunden: \(hours.filter { $0.up == false }.count) Stunden mit Problemen"))
        }
    }
}

/// Settings → Platforms, under the health checks.
struct CertificateList: View {
    @ObservedObject var store: Store

    var body: some View {
        let soon = SiteHistory.endingSoon((UserDefaults.standard.dictionary(forKey: SiteHistory.certKey) as? [String: Double]) ?? [:])
            .compactMap { c in store.item(key: c.key).map { (item: $0, end: c.end) } }
        if !soon.isEmpty {
            Section(L("Certificates ending within 30 days", "Zertifikate, die in 30 Tagen ablaufen")) {
                ForEach(soon, id: \.item.id) { c in
                    LabeledContent(Demo.mask(c.item.name)) {
                        Text(uiDate(c.end)).foregroundStyle(c.end.timeIntervalSinceNow < 14 * 86_400 ? Color.dangerText : Color.warningText)
                    }
                }
            }
        }
    }
}
