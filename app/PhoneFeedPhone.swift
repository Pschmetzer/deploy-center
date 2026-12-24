// Deploy Center — Hands the phone feed (`deploys phone-feed --json`) to the iPhone over iCloud Keychain, as its own item next to the
// keys and the autopilot state. Every ten minutes at most, only with the iPhone link on, and only when it changed or an hour passed.

import Foundation

enum PhoneFeedPhone {
    private static var sentAt = Date.distantPast
    private static var sent: PhoneFeed?
    private static var running = false

    @MainActor static func pushIfDue(now: Date = Date()) {
        guard UserDefaults.standard.bool(forKey: "phoneLink"), !UserDefaults.standard.bool(forKey: "demoMode"), PhoneLink.group != nil, !running, now.timeIntervalSince(sentAt) >= 600 else { return }
        running = true; sentAt = now
        Task {
            defer { running = false }
            guard let data = try? await Tool.run(["phone-feed", "--refresh", "--json"], timeout: 120), let feed = PhoneFeed.read(data) else { return }
            // Switched off while the feed was built: its item is removed, writing now would put it back.
            guard UserDefaults.standard.bool(forKey: "phoneLink") else { return }
            // The time of the feed moves on by itself: unchanged content is sent again only after an hour.
            var a = feed, b = sent; a.at = nil; b?.at = nil
            guard a != b || now.timeIntervalSince(sentSince) >= 3600 else { return }
            let s = PhoneLink.writeFeed(feed)
            if s == errSecSuccess { sent = feed; sentSince = now } else { Log.write("phone link: feed write \(s)") }
        }
    }
    private static var sentSince = Date.distantPast
    @MainActor static func forget() { sent = nil; sentAt = .distantPast }
}
