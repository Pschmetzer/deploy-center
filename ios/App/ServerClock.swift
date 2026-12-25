// Deploy Center for iPhone — How far the hosts' clock is from this iPhone's, read from their answers.

import Foundation

/// "Did my deploy start after I asked?" compares a time the host wrote with a time this iPhone wrote. A device clock
/// that runs ahead would hide the deploy whose answer got lost, so the start is moved onto the host's clock first.
enum ServerClock {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var offset: TimeInterval = 0

    /// The `Date` header of an answer ("Fri, 25 Dec 2026 10:00:00 GMT"); anything else changes nothing.
    static func note(_ header: String?, now: Date = Date()) {
        guard let header else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let server = f.date(from: header) else { return }
        lock.lock(); defer { lock.unlock() }
        offset = server.timeIntervalSince(now)
    }

    /// A time of this device's clock as the host's clock would have written it.
    static func server(_ device: Date) -> Date {
        lock.lock(); defer { lock.unlock() }
        return device.addingTimeInterval(offset)
    }
}
