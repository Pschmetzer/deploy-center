// Deploy Center — What the Mac knows and the iPhone cannot read itself (`deploys phone-feed --json`): deploys of today and
// the week, the freeze window, who is on call, Claude sessions, savings and certificates. The Mac app hands it over inside
// the autopilot item (PhoneLink.AutopilotState.feed). Foundation only: the Mac app, the widgets and the iPhone app compile it.
// Every field is optional and unknown is nil, never 0. docs/phone-feed.schema.json is the same format, and
// scripts/check-phone-feed.py checks that both name the same fields. Reads only; nothing here starts anything.

import Foundation

extension DeploySnapshot {
    struct PhoneFeed: Codable, Equatable {
        /// The format this reader knows. A feed whose `minReader` is higher says so instead of showing wrong numbers.
        static let readerVersion = 1

        struct Day: Codable, Equatable {
            let day: String            // "YYYY-MM-DD", the Mac's local day
            var live: Int? = nil
            var failed: Int? = nil
        }
        struct Deploys: Codable, Equatable {
            let day: String
            var live: Int? = nil
            var failed: Int? = nil
            /// The last seven days, oldest first, today last.
            var week: [Day]? = nil
        }
        struct Freeze: Codable, Equatable {
            var active: Bool? = nil
            var reason: String? = nil
            /// While active: when the window opens again (every rule that holds counted, the window's own time zone
            /// already applied). Nil while open, or when no end comes within 8 days.
            var until: Date? = nil
            var rules: Int? = nil
        }
        struct OnCall: Codable, Equatable {
            var now: String? = nil     // "someone" when the Mac masks names
            var next: String? = nil
            var nextFrom: String? = nil
        }
        struct Claude: Codable, Equatable {
            var live: Int? = nil
            var stuck: Int? = nil
            var asking: Int? = nil
            var waiting: Int? = nil
        }
        struct Cost: Codable, Equatable {
            var savedUsd: Double? = nil
            var skipped: Int? = nil
            var since: String? = nil
            var days: Double? = nil
            var complete: Bool? = nil
            var asOf: Date? = nil
        }
        struct Domain: Codable, Equatable {
            var host: String? = nil
            var project: String? = nil
            var daysLeft: Int? = nil
        }
        struct TLS: Codable, Equatable {
            var warnDays: Int? = nil
            var problems: Int? = nil
            /// Custom domains whose certificates end first, at most three.
            var soonest: [Domain]? = nil
            var asOf: Date? = nil
        }

        var version: Int? = nil
        var minReader: Int? = nil
        var at: Date? = nil
        var deploys: Deploys? = nil
        var freeze: Freeze? = nil
        var oncall: OnCall? = nil
        var claude: Claude? = nil
        var cost: Cost? = nil
        var tls: TLS? = nil
        /// The Mac only watches (observer mode): a deploy from the phone would go against its settings.
        var readonly: Bool? = nil

        /// False when the Mac wrote a format this reader would misread.
        var readable: Bool { (minReader ?? 1) <= Self.readerVersion }

        /// "YYYY-MM-DD" of a date, as the feed writes its days: Gregorian whatever calendar the phone uses (Buddhist,
        /// Japanese ...), in the given calendar's time zone.
        static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = calendar.timeZone
            let c = gregorian.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }

        /// Today's deploys, only when the feed is of the day `date` falls in (yesterday's numbers are not today's).
        func deploysToday(at date: Date, calendar: Calendar = .current) -> Deploys? {
            guard let d = deploys, d.day == Self.dayString(date, calendar: calendar) else { return nil }
            return d
        }

        /// Live plus failed of each day of the week, oldest first: the sparkline. Nil when a day is unknown.
        var weekTotals: [Int]? {
            guard let w = deploys?.week, !w.isEmpty else { return nil }
            var out: [Int] = []
            for d in w {
                guard let l = d.live, let f = d.failed else { return nil }
                out.append(l + f)
            }
            return out
        }

        /// The certificate that ends first, when one ends within `days`.
        func certificateEndingSoon(within days: Int) -> Domain? {
            guard let first = tls?.soonest?.first, let left = first.daysLeft, left < days else { return nil }
            return first
        }

        /// One line for the list header, in the Mac app's language or the phone's; nil when nothing is known.
        func summary(language: String?) -> String? {
            var parts: [String] = []
            if freeze?.active == true {
                let until = freeze?.until.map { $0.formatted(date: .omitted, time: .shortened) } ?? "?"
                parts.append(DeploySnapshot.localized(language, "Frozen until \(until)", "Freeze bis \(until)"))
            }
            if let on = oncall?.now {
                parts.append(DeploySnapshot.localized(language, "On call: \(on)", "Bereitschaft: \(on)"))
            }
            if let c = certificateEndingSoon(within: 14), let left = c.daysLeft {
                parts.append(DeploySnapshot.localized(language, "Certificate ends in \(left) d", "Zertifikat endet in \(left) T"))
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        static func decode(_ data: Data) -> PhoneFeed? { try? DeploySnapshot.decoder.decode(PhoneFeed.self, from: data) }
    }
}
