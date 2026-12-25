// Deploy Center for iPhone — How old a list is when not every host was read at the same time.

import Foundation

enum ListAge {
    /// Its oldest host; the file's date for a list written before the hosts had their own time.
    static func of(_ projects: [PhoneProject], times: [String: Date], fileDate: Date) -> Date {
        let used = Set(projects.map { $0.provider.rawValue })
        let known = used.compactMap { times[$0] }
        return known.count == used.count ? (known.min() ?? fileDate) : min(fileDate, known.min() ?? fileDate)
    }
}
