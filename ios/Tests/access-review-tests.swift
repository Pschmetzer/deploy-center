// Checks of ios/App/AccessReview.swift: due or not, old keys, the inventory text has no value. The same rule as
// `deploys keys review` (tests/x/keys.sh). Called from main.swift; ios/Tests/team-rules.sh runs them alone (also on Linux).

import Foundation

func runAccessReviewTests() {
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    let keys = [AccessReview.Key(host: "Vercel", ageDays: 120), AccessReview.Key(host: "Render", ageDays: 10, borrowed: true),
                AccessReview.Key(host: "GitHub", ageDays: nil)]
    let never = AccessReview.status(keys: keys, lastConfirmed: nil, now: now)
    check(never.due && never.daysSince == nil && never.dueIn == 0 && never.old == ["Vercel"], "access review: never confirmed is due; an old key named")
    let fresh = AccessReview.status(keys: keys, lastConfirmed: now.addingTimeInterval(-86400 * 10), now: now)
    check(!fresh.due && fresh.daysSince == 10 && fresh.dueIn == 80, "access review: confirmed ten days ago, next in 80")
    check(AccessReview.status(keys: [], lastConfirmed: now.addingTimeInterval(-86400 * 90), now: now).due, "access review: due on day 90")
    check(AccessReview.status(keys: [], lastConfirmed: now.addingTimeInterval(-86400 * 40), now: now, every: 30).due, "access review: --every 30")
    check(AccessReview.status(keys: [], lastConfirmed: now.addingTimeInterval(86400), now: now).due, "access review: a confirmation in the future does not count")
    let text = AccessReview.inventory(keys, device: "phone-a", at: now)
    check(text.contains("GitHub: age not known") && text.contains("Render: 10 days old, from the Mac link") && text.contains("Vercel: 120 days old"),
          "access review: the inventory names host, age and origin")
    check(text.split(separator: "\n").count == 4 && text.hasPrefix("Keys on phone-a"), "access review: one line per key under a heading")
    check(AccessReview.inventory([], device: "p", at: now).contains("none"), "access review: no key")
    check(AccessReview.summary(never).hasPrefix("Never") && AccessReview.summary(fresh).contains("80 days"), "access review: the summary")
}
