// "Since yesterday 18:04: …" (SinceDigest.swift): what ended during a long break, and when to say it.
import Foundation

func suite_since_digest() {
    let now = Date(timeIntervalSince1970: 1_800_000_000), since = now.addingTimeInterval(-12 * 3600)
    func e(_ name: String, _ result: String, ago: Double) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-ago), platform: "Vercel", name: name, result: result, seconds: 60, detail: nil)
    }
    let j = [e("old", "live", ago: 20 * 3600), e("web", "live", ago: 3600), e("shop", "live", ago: 7200), e("api", "failed", ago: 5000),
             e("api", "failed", ago: 4000), e("web", "rollback", ago: 3000), e("web", "note", ago: 100)]
    let c = SinceDigest.counts(j, since: since, now: now)
    expect("since: counts", [c.live, c.failed, c.rollbacks], [2, 2, 1])
    expect("since: a failed project once", c.failedNames, ["api"])
    let t = SinceDigest.text(c, since: since, now: now) ?? ""
    expect("since: the deploys", t.contains(L("2 deploys went live", "2 Deploys gingen live")), true)
    expect("since: the failure with its name", t.contains(L("2 failed (api)", "2 fehlgeschlagen (api)")), true)
    expect("since: the rollback", t.contains(L("1 rollback", "1 Rollback")), true)
    expect("since: nothing happened, nothing said", SinceDigest.text(SinceDigest.Counts(), since: since) == nil, true)
    expect("since: a short break says nothing", SinceDigest.due(last: now.addingTimeInterval(-3600), now: now), false)
    expect("since: a long one does", SinceDigest.due(last: now.addingTimeInterval(-9 * 3600), now: now), true)
    expect("since: never away, nothing", SinceDigest.due(last: nil, now: now), false)
    expect("since card: every group with something in it", SinceDigest.groups(c, waiting: 5), [.live(2), .failed(2), .waiting(5)] as [SinceDigest.Group])
    expect("since card: empty groups are left out", SinceDigest.groups(SinceDigest.Counts(), waiting: 1), [.waiting(1)] as [SinceDigest.Group])
    expect("since card: nothing at all, no card", SinceDigest.groups(SinceDigest.Counts(), waiting: 0).isEmpty, true)
}
