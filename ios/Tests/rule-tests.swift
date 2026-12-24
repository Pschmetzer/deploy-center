// The deploy rule (shared/DeployRule.swift) alone, so ios/Tests/mutate.sh can build a broken copy of it in seconds.
// Compiled as main.swift with the rule; exits 1 when a check fails.
import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL \(what)") } }

let t = Date(timeIntervalSince1970: 1_700_000_000), later = t.addingTimeInterval(60)

check(DeployRule.building(live: "READY", latest: "BUILDING"), "newest attempt builds")
check(DeployRule.building(live: "queued", latest: nil), "live attempt builds")
check(!DeployRule.building(live: "READY", latest: "ERROR"), "an error is not building")
check(DeployRule.failed(latest: "ERROR", building: false), "an error failed")
check(DeployRule.failed(latest: "BLOCKED", building: false), "a deploy Vercel blocked failed")
check(!DeployRule.failed(latest: "ERROR", building: true), "nothing failed while it builds")
check(!DeployRule.failed(latest: "canceled", building: false), "canceled is neutral")
check(!DeployRule.failed(latest: "READY", building: false), "ready is not failed")

func changed(deployable: Bool = true, paused: Bool = false, building: Bool = false, readError: Bool = false, compare: String? = nil,
             live: String? = "a", head: String? = "b", liveAt: Date? = t, headAt: Date? = later) -> Bool {
    DeployRule.changed(deployable: deployable, paused: paused, building: building, readError: readError,
                       compareStatus: compare, liveSha: live, headSha: head, liveAt: liveAt, headAt: headAt)
}
check(changed(), "another commit waits")
check(!changed(head: "a"), "the same commit does not wait, whatever the times")
check(!changed(deployable: false), "not deployable")
check(!changed(paused: true), "paused")
check(!changed(building: true), "building")
check(!changed(readError: true), "branch not read")
check(!changed(compare: "behind"), "branch behind")
check(changed(live: nil, head: nil), "by time: newer head")
check(!changed(live: nil, head: nil, liveAt: later, headAt: t), "by time: older head")
check(!changed(live: nil, head: nil, headAt: t), "by time: same moment")
check(changed(head: nil), "head known by time only")

func never(deployable: Bool = true, paused: Bool = false, building: Bool = false, readError: Bool = false,
           live: String? = nil, liveAt: Date? = nil, state: String? = nil, head: String? = "b", headAt: Date? = nil) -> Bool {
    DeployRule.neverDeployed(deployable: deployable, paused: paused, building: building, readError: readError,
                             liveSha: live, liveAt: liveAt, liveState: state, headSha: head, headAt: headAt)
}
check(never(), "commits, nothing live")
check(never(head: nil, headAt: t), "a head known by time only")
check(!never(head: nil), "no commits")
check(!never(live: "a"), "a live commit")
check(!never(liveAt: t), "a live time")
check(!never(state: "READY"), "a live state")
check(!never(paused: true) && !never(building: true) && !never(readError: true) && !never(deployable: false), "not while blocked")

exit(failed == 0 ? 0 : 1)
