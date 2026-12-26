// Deploy Center for iPhone — Checks for the parts without UIKit: the "waiting" rule, PR numbers,
// rollback targets, ETags, error texts and dates. Answers come from made-up JSON, never a network.
// Run with ios/test.sh (compiled for macOS together with ios/App/Project.swift, Clients.swift and shared/).

import Foundation
import CryptoKit

// Never the user's Application Support: the history cache writes a file.
HistoryCache.url = FileManager.default.temporaryDirectory.appendingPathComponent("ios-tests-history-\(UUID().uuidString).json")
var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// MARK: Recorded answers

/// Answers by path (with query); every request is noted.
final class Stub: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (status: Int, headers: [String: String], body: String)] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []
    /// Called before the routes: lets a test answer by header (If-None-Match).
    nonisolated(unsafe) static var special: ((URLRequest) -> (Int, [String: String], String)?)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let url = request.url!
        let key = url.path + (url.query.map { "?" + $0 } ?? "")
        let r = Self.special?(request).map { (status: $0.0, headers: $0.1, body: $0.2) }
            ?? Self.routes[key] ?? (404, [:], #"{"message":"Not Found"}"#)
        let resp = HTTPURLResponse(url: url, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(r.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func reset() { routes = [:]; seen = []; special = nil; ETags.shared.removeAll() }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Stub.self]
        return URLSession(configuration: c)
    }()
}

// MARK: The rule

check(DeployRule.building(live: "READY", latest: "BUILDING"), "a building attempt counts as building")
check(!DeployRule.building(live: "READY", latest: "ERROR"), "an error is not building")
check(["READY", "ERROR", "CANCELED", "live", "deactivated", "build_failed"].allSatisfy(DeployRule.over), "rule: an ended deploy is over (following stops)")
check(!["BUILDING", "QUEUED", "created", "update_in_progress", "UNKNOWN"].contains(where: DeployRule.over), "rule: a running or unknown state is not over")

check(DeployRule.failed(latest: "ERROR", building: false), "an error is failed")
check(!DeployRule.failed(latest: "CANCELED", building: false), "a canceled attempt is not failed")
check(!DeployRule.failed(latest: "ERROR", building: true), "nothing is failed while it builds")
check(DeployRule.changed(deployable: true, paused: false, building: false, readError: false, compareStatus: "ahead",
                         liveSha: "a", headSha: "b", liveAt: nil, headAt: nil), "another head commit waits")
check(!DeployRule.changed(deployable: true, paused: false, building: false, readError: false, compareStatus: "behind",
                          liveSha: "a", headSha: "b", liveAt: nil, headAt: nil), "a branch behind the live commit does not wait")
check(!DeployRule.changed(deployable: true, paused: false, building: false, readError: true, compareStatus: nil,
                          liveSha: "a", headSha: "b", liveAt: nil, headAt: nil), "a read error does not count as waiting")
check(DeployRule.changed(deployable: true, paused: false, building: false, readError: false, compareStatus: nil,
                         liveSha: nil, headSha: "b", liveAt: Date(timeIntervalSince1970: 1), headAt: Date(timeIntervalSince1970: 2)),
      "without a live commit, a newer head time waits")
check(!DeployRule.changed(deployable: true, paused: true, building: false, readError: false, compareStatus: nil,
                          liveSha: "a", headSha: "b", liveAt: nil, headAt: nil), "a paused service does not wait")

var p = PhoneProject(provider: .vercel, id: "prj_1", name: "alpha")
p.deployable = true; p.liveSha = "a"; p.headSha = "a"; p.latestState = "READY"
check(p.upToDate && !p.changed, "same live and head commit is up to date")
p.headSha = "b"
check(p.changed && !p.upToDate && p.group == .waiting, "a new head commit waits")

// MARK: PR numbers and merging

check(GitHub.prNumber("Fix the header (#12)") == 12, "squash merge title gives the PR number")
check(GitHub.prNumber("Merge pull request #7 from someone/branch") == 7, "merge commit gives the PR number")
check(GitHub.prNumber("Plain commit") == nil, "a plain commit has no PR number")
check(GitHub.prNumber("Fix the header\n\nCloses the issue (#4)") == nil, "a number in the body is not the PR number")

var filled = PhoneProject(provider: .vercel, id: "other", name: "other")
filled.headSha = "h"; filled.pendingCommits = 3; filled.pendingPRs = 2; filled.fetchError = nil
var own = PhoneProject(provider: .render, id: "srv-1", name: "beta"); own.liveSha = "l"
let merged = PhoneProject.merging(own, filled)
check(merged.id == "srv-1" && merged.liveSha == "l" && merged.headSha == "h" && merged.pendingPRs == 2,
      "merging keeps deploy facts and takes repo facts")

// MARK: Dates and errors

check(isoDate("2026-01-02T03:04:05Z") != nil, "plain ISO date")
check(isoDate("2026-01-02T03:04:05.123Z") != nil, "ISO date with milliseconds")
check(isoDate("nonsense") == nil, "no date from nonsense")

let t0 = Date(timeIntervalSince1970: 1000)
func rec(_ sec: Double, _ st: String = "READY") -> DeployRecord { DeployRecord(id: "x", state: st, at: t0, finishedAt: t0.addingTimeInterval(sec)) }
check(BuildTime.typical([rec(30), rec(40), rec(50), rec(900, "ERROR")]) == 40, "median of finished builds, failed ones left out")
check(BuildTime.typical([rec(30), rec(40)]) == nil, "fewer than three builds: no typical time")
check(BuildTime.typical([rec(30), rec(40), rec(50), rec(6, "canceled"), rec(7, "canceled")]) == 40, "canceled builds do not shorten the usual time")
check(BuildTime.fraction(elapsed: 15, typical: 30) == 0.5, "progress follows the usual time")
check(BuildTime.fraction(elapsed: 900, typical: 30) == 0.95, "progress stops below full")
check(TokenShape.problem("rnd_abc\ndef", kind: .render) != nil, "a key with a line break inside is refused")
check(TokenShape.problem("  rnd_abcdef\n", kind: .render) == nil, "spaces around a key are fine")
check(TokenShape.problem("abcdef", kind: .render) != nil, "a Render key needs rnd_")
check(TokenShape.problem("abcdef", kind: .vercel) == nil, "another key has no fixed prefix")
check(HTTP.plainBody(Data("<html><body>Bad gateway</body></html>".utf8)) == "", "an HTML error page says nothing")
check(HTTP.plainBody(Data("  slow down ".utf8)) == "slow down", "a plain error body is kept")
check(APIError(status: 401, message: "x").isAuth, "401 is a key problem")
check(!APIError(status: 403, message: "x", rateLimited: true).isAuth, "a rate limit is no key problem")
check(APIError(status: 401, message: "x").errorDescription?.contains("401") == true, "the 401 text keeps the status")

// MARK: Rollback targets (made-up answers)

Stub.reset()
Stub.routes["/v9/projects/prj_1"] = (200, [:], #"{"targets":{"production":{"id":"dpl_live"}}}"#)
Stub.routes["/v6/deployments?projectId=prj_1&target=production&state=READY&limit=100"] = (200, [:], #"""
{"deployments":[
 {"uid":"dpl_new","created":4000,"meta":{"githubCommitSha":"ccc","githubCommitMessage":"Newer"}},
 {"uid":"dpl_live","created":3000,"meta":{"githubCommitSha":"bbb","githubCommitMessage":"Live"}},
 {"uid":"dpl_again","created":2000,"meta":{"githubCommitSha":"bbb","githubCommitMessage":"Live, again"}},
 {"uid":"dpl_staged","created":1500,"isRollbackCandidate":false,"meta":{"githubCommitSha":"staged"}},
 {"uid":"dpl_old","created":1000,"meta":{"githubCommitSha":"aaa","githubCommitMessage":"Older\nbody"}}]}
"""#)
let vercel = Vercel(token: "t", team: nil, session: Stub.session)
let vp = PhoneProject(provider: .vercel, id: "prj_1", name: "alpha")
do {
    let t = try await vercel.rollbackTarget(vp)
    check(t?.id == "dpl_old" && t?.sha == "aaa" && t?.title == "Older" && t?.at == Date(timeIntervalSince1970: 1),
          "Vercel: the deploy before the live one, of another commit, with its first line and time")
} catch { check(false, "Vercel rollback target: \(error)") }

Stub.routes["/v9/projects/prj_1"] = (200, [:], #"{"targets":{"production":{"id":"dpl_gone"}}}"#)
do { _ = try await vercel.rollbackTarget(vp); check(false, "Vercel: an unknown live deploy must not guess") }
catch { check(true, "Vercel: an unknown live deploy is an error, not a guess") }

Stub.reset()
Stub.routes["/v1/services/srv-1/deploys?limit=100"] = (200, [:], #"""
[{"deploy":{"id":"dep-4","status":"build_failed","commit":{"id":"ddd"}}},
 {"deploy":{"id":"dep-3","status":"live","commit":{"id":"ccc"}}},
 {"deploy":{"id":"dep-2","status":"deactivated","commit":{"id":"ccc"}}},
 {"deploy":{"id":"dep-1","status":"deactivated","commit":{"id":"bbb","message":"Before"},"finishedAt":"2026-01-02T03:04:05.123456Z"}}]
"""#)
let render = Render(key: "k", session: Stub.session)
do {
    let t = try await render.rollbackTarget(PhoneProject(provider: .render, id: "srv-1", name: "beta"))
    check(t?.id == "dep-1" && t?.sha == "bbb" && t?.title == "Before" && t?.at != nil,
          "Render: the deactivated deploy of another commit before the live one")
} catch { check(false, "Render rollback target: \(error)") }

// After a rollback the live commit is an old one again, and the broken newer one sits right under it.
Stub.routes["/v1/services/srv-1/deploys?limit=100"] = (200, [:], #"""
[{"deploy":{"id":"dep-9","status":"live","commit":{"id":"aaa"}}},
 {"deploy":{"id":"dep-8","status":"deactivated","commit":{"id":"bad"}}},
 {"deploy":{"id":"dep-7","status":"deactivated","commit":{"id":"aaa"}}},
 {"deploy":{"id":"dep-6","status":"deactivated","commit":{"id":"older"}}}]
"""#)
do {
    let t = try await render.rollbackTarget(PhoneProject(provider: .render, id: "srv-1", name: "beta"))
    check(t?.id == "dep-6", "Render: after a rollback the broken deploy is not offered again")
} catch { check(false, "Render rollback target after a rollback: \(error)") }

// A failure after the build is in the app log: without the running instance's lines; else the build log.
Stub.reset()
Stub.special = { r in
    let q = r.url?.query ?? ""
    guard r.url?.path == "/v1/logs" else { return nil }
    if q.contains("type=build") { return (200, [:], #"{"logs":[{"message":"==> Build successful"}],"hasMore":false}"#) }
    if q.contains("startTime=2025") { return (200, [:], #"{"logs":[],"hasMore":false}"#) }
    return (200, [:], #"{"logs":[{"message":"GET /users/7","labels":[{"name":"instance","value":"i"}]},{"message":"Error: relation missing"}],"hasMore":false}"#)
}
do {
    var svc = PhoneProject(provider: .render, id: "srv-1", name: "beta")
    svc.owner = "tea-1"
    let at = ISO8601DateFormatter().date(from: "2026-01-02T03:04:05Z")
    let failed = try await render.buildLog(svc, DeployRecord(id: "dep-1", state: "pre_deploy_failed", at: at))
    check(failed == ["Error: relation missing"], "Render log: a failed pre-deploy reads the app log without instance lines")
    let update = try await render.buildLog(svc, DeployRecord(id: "dep-1", state: "update_failed", at: at))
    check(update == ["Error: relation missing", "GET /users/7"], "Render log: a failed update keeps the new instance's output")
    let empty = try await render.buildLog(svc, DeployRecord(id: "dep-1", state: "update_failed", at: ISO8601DateFormatter().date(from: "2025-01-02T03:04:05Z")))
    check(empty == ["==> Build successful"], "Render log: an empty app log falls back to the build log")
} catch { check(false, "Render app log: \(error)") }

// A 403 of GitHub names the right the call needs.
check(NeededRights.text(fineGrained: "pull_requests=write,contents=read; issues=read", classic: nil)
      == L("The token needs the permission pull_requests=write + contents=read or issues=read.", "Das Token braucht das Recht pull_requests=write + contents=read oder issues=read."),
      "rights: all of one set, or another set")
check(NeededRights.text(fineGrained: nil, classic: "repo, read:org") == L("The token needs the scope repo or read:org.", "Das Token braucht den Scope repo oder read:org."),
      "rights: a classic token's scopes")
check(NeededRights.text(fineGrained: nil, classic: "") == nil && NeededRights.text(fineGrained: "<b>x</b>", classic: nil) == nil,
      "rights: nothing named or a strange header: no sentence")
Stub.reset()
Stub.routes["/repos/o/r"] = (403, ["X-Accepted-GitHub-Permissions": "metadata=read"], #"{"message":"Resource not accessible"}"#)
do {
    _ = try await HTTP(base: "https://api.github.com", token: "made-up", session: Stub.session).get("/repos/o/r")
    check(false, "rights: a 403 throws")
} catch { check((error as? APIError)?.message.contains("metadata=read") == true, "rights: the error names the permission") }

// MARK: GitHub: ETags, private repos, rewritten history

Stub.reset()
Stub.special = { r in
    guard r.url?.path == "/repos/o/r/commits/main" else { return nil }
    if r.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" { return (304, ["ETag": "\"v1\""], "") }
    return (200, ["ETag": "\"v1\""], #"{"sha":"head1","commit":{"message":"Head","committer":{"date":"2026-01-02T03:04:05Z"}}}"#)
}
let gh = GitHub(token: "g", session: Stub.session)
var gp = PhoneProject(provider: .vercel, id: "prj_2", name: "gamma"); gp.repo = "o/r"; gp.branch = "main"
await gh.fill(&gp)
check(gp.headSha == "head1", "GitHub: the head is read")
var gp2 = PhoneProject(provider: .vercel, id: "prj_2", name: "gamma"); gp2.repo = "o/r"; gp2.branch = "main"
await gh.fill(&gp2)
let conditional = Stub.seen.filter { $0.url?.path == "/repos/o/r/commits/main" }.last?.value(forHTTPHeaderField: "If-None-Match")
check(conditional == "\"v1\"" && gp2.headSha == "head1", "GitHub: the second read asks with the ETag and reuses the answer on 304")

Stub.reset()
var priv = PhoneProject(provider: .vercel, id: "prj_3", name: "delta"); priv.repo = "o/private"; priv.branch = "main"
await GitHub(token: nil, session: Stub.session).fill(&priv)
check(priv.fetchError?.contains("GitHub") == true, "GitHub: 404 without a token asks for a token")

Stub.reset()
var hidden = PhoneProject(provider: .vercel, id: "prj_4", name: "epsilon"); hidden.repo = "o/private"; hidden.branch = "main"
await GitHub(token: "made-up", session: Stub.session).fill(&hidden)
check(hidden.fetchError?.contains("o/private") == true, "GitHub: 404 with a token says the token has no access to the repository")

Stub.reset()
Stub.routes["/repos/o/r/commits/main"] = (200, [:], #"{"sha":"new","commit":{"message":"x","committer":{"date":"2026-01-02T03:04:05Z"}}}"#)
Stub.routes["/repos/o/r/compare/old...main"] = (404, [:], #"{"message":"No common ancestor"}"#)
var rw = PhoneProject(provider: .vercel, id: "prj_4", name: "epsilon"); rw.repo = "o/r"; rw.branch = "main"; rw.liveSha = "old"
await GitHub(token: "g", session: Stub.session).fill(&rw)
check(rw.rewritten && rw.fetchError == nil && rw.pendingCommits == nil, "GitHub: a failed compare after a force push is rewritten history")

// MARK: Round 10: the confirmed commit is pinned, PR counts that are minimums, one waiting rule

var dp = PhoneProject(provider: .vercel, id: "prj_9", name: "zeta"); dp.repo = "o/r"; dp.repoId = 77; dp.branch = "main"; dp.headSha = "abc123"
let vbody = (try? Vercel.deployBody(dp)) ?? [:]
let vgit = vbody["gitSource"] as? JSON
check(vgit?["sha"] as? String == "abc123" && vgit?["ref"] as? String == "main" && vgit?["repoId"] as? Int == 77,
      "Vercel deploy: the commit the person saw is pinned by sha")
dp.headSha = nil
check((try? Vercel.deployBody(dp))?["gitSource"].flatMap { $0 as? JSON }?["sha"] == nil, "Vercel deploy: no known head, no sha")
var rp = PhoneProject(provider: .render, id: "srv-9", name: "eta"); rp.headSha = "def456"
check(Render.deployBody(rp)["commitId"] as? String == "def456", "Render deploy: the seen commit is pinned by commitId")
check(Render.deployBody(rp, clearCache: true)["clearCache"] as? String == "clear" && Render.deployBody(rp)["clearCache"] == nil, "Render deploy: without the build cache only when asked (IDEEN-74 ui 1693)")
rp.otherHost = "GitLab"
check(Render.deployBody(rp).isEmpty, "Render deploy: a repo outside GitHub has no pinned commit")

Stub.reset()
let manyCommits = (1...12).map { #"{"sha":"s\#($0)","commit":{"message":"plain \#($0)","committer":{"date":"2026-01-02T03:04:05Z"}}}"# }.joined(separator: ",")
Stub.routes["/repos/o/r/commits/main"] = (200, [:], #"{"sha":"new","commit":{"message":"x","committer":{"date":"2026-01-02T03:04:05Z"}}}"#)
Stub.routes["/repos/o/r/compare/old...main"] = (200, [:], #"{"ahead_by":12,"status":"ahead","commits":["# + manyCommits + "]}")
Stub.routes["/repos/o/r/pulls?state=open&per_page=100&base=main"] = (200, [:], "[]")
var many = PhoneProject(provider: .vercel, id: "prj_5", name: "theta"); many.repo = "o/r"; many.branch = "main"; many.liveSha = "old"
await GitHub(token: "g", session: Stub.session).fill(&many)
check(many.pendingPRs == 0 && many.pendingPRsAtLeast && many.prsAtLeast, "GitHub: commits whose PRs are not looked up make the PR count a minimum")

Stub.reset()
let merged12 = [("b1", "add the button"), ("m1", "Merge pull request #12 from acme/button")].map { #"{"sha":"\#($0.0)","commit":{"message":"\#($0.1)","committer":{"date":"2026-01-02T03:04:05Z"}}}"# }.joined(separator: ",")
Stub.routes["/repos/o/r/commits/main"] = (200, [:], #"{"sha":"new","commit":{"message":"x","committer":{"date":"2026-01-02T03:04:05Z"}}}"#)
Stub.routes["/repos/o/r/compare/old...main"] = (200, [:], #"{"ahead_by":2,"status":"ahead","commits":["# + merged12 + "]}")
Stub.routes["/repos/o/r/pulls?state=open&per_page=100&base=main"] = (200, [:], "[]")
Stub.routes["/repos/o/r/commits/b1/pulls"] = (200, [:], #"[{"number":12}]"#)
var once = PhoneProject(provider: .vercel, id: "prj_6", name: "iota"); once.repo = "o/r"; once.branch = "main"; once.liveSha = "old"
await GitHub(token: "g", session: Stub.session).fill(&once)
check(once.pendingPRs == 1 && !once.pendingPRsAtLeast, "GitHub: a merge commit and its branch commits count their PR once")

var w1 = PhoneProject(provider: .vercel, id: "a", name: "a"); w1.deployable = true; w1.repo = "o/r"; w1.liveSha = "1"; w1.headSha = "2"; w1.pendingPRs = 3
var w2 = w1; w2.latestState = "ERROR"      // a failed attempt with newer commits still waits, as on the Mac
var w3 = PhoneProject(provider: .render, id: "b", name: "b"); w3.deployable = true; w3.repo = "o/r"; w3.liveSha = "1"; w3.headSha = "2"; w3.pendingPRs = 2
check([w1, w2, w3].waitingOnly.count == 3 && [w1, w2, w3].waitingPRCount == 3 && w2.group == .attention,
      "Siri and the app count the same: a failed one with newer commits waits too, projects of one repo count their PRs once")
var c1 = w1; c1.pendingCommits = 4
var c3 = w3; c3.pendingCommits = 2
check([c1, c3].waitingCommitCount == 4 && Spoken.cardRows([w2]).count == 1,
      "one repo counts its commits once; a broken project with changes is listed once on the card")
check(ListHeadline.line([w2]) == L("1 failed · 1 waiting", "1 Fehler · 1 warten") && SidebarGroup.waiting.contains(w2, pinned: false, running: false),
      "headline and sidebar count a broken project with newer commits as waiting too")

// MARK: Snapshot compatibility and the schedule
do {
    let old = Data(#"{"version":1,"at":"2026-01-01T00:00:00Z","demo":false,"waitingProjects":1,"waitingCommits":2,"waitingPRs":3,"building":0,"failed":0,"saving":null,"projects":[]}"#.utf8)
    let snap = try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: old)
    check(snap != nil && snap?.nextScheduled == nil && snap?.language == nil && snap?.connected == nil,
          "a snapshot from an older app (no language, connected or nextScheduled) still reads")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let sat = ISO8601DateFormatter().date(from: "2026-11-21T10:00:00Z")!
    let mon = ISO8601DateFormatter().date(from: "2026-11-23T08:00:00Z")!
    check(DeploySnapshot.nextDaily(at: "08:00", weekdaysOnly: true, after: sat, calendar: cal) == mon, "weekday schedule: Saturday waits for Monday")
    check(DeploySnapshot.nextDaily(at: "8", weekdaysOnly: false, after: sat, calendar: cal) == nil && DeploySnapshot.nextDaily(at: "", weekdaysOnly: false, after: sat, calendar: cal) == nil,
          "a schedule time that is not HH:MM is none")
}

// MARK: Snapshot texts

check(DeploySnapshot.localized("de-DE", "en", "de") == "de" && DeploySnapshot.localized("en", "en", "de") == "en", "language pick")
check(DeploySnapshot.systemLanguage(["fr-FR", "de-DE", "en"]) == "de-DE", "language list: the first one the apps speak, not the first one")
check(DeploySnapshot.systemLanguage(["fr", "es"]) == "en" && DeploySnapshot.systemLanguage([]) == "en", "language list: none known gives English")
check(DeploySnapshot.systemLanguage(["en-GB", "de"]) == "en-GB", "language list: English first stays English")
// An older writer: only the fields it knew. A newer reader still decodes it, and says so by `nil`s.
let oldJSON = #"{"version":1,"at":"2026-01-01T00:00:00Z","demo":false,"waitingProjects":2,"waitingCommits":4,"waitingPRs":1,"building":0,"failed":0,"projects":[]}"#
let oldSnap = try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: Data(oldJSON.utf8))
check(oldSnap?.waitingProjects == 2 && oldSnap?.language == nil && oldSnap?.connected == nil && oldSnap?.saving == nil, "an old snapshot without the newer fields still decodes")
var later = DeploySnapshot.sample
later.at = DeploySnapshot.sample.at.addingTimeInterval(60)
check(later.sameShown(as: DeploySnapshot.sample), "a snapshot that differs only in time shows the same")
later.week = [1]
check(!later.sameShown(as: DeploySnapshot.sample), "a snapshot with another week shows something else")

// The QR code: the Mac shows it for 60 s; a photo of it is good for 90 s, a code from the future for 30 s of clock difference.
func qrAt(_ updated: Date) -> String { var k = LinkedKeys(); k.vercel = "tok"; k.updated = updated; return PhoneLink.qrText(k) ?? "" }
let qrNow = Date()
func qrIs(_ t: TimeInterval, _ want: PhoneLink.QRResult) -> Bool { PhoneLink.read(qr: qrAt(qrNow.addingTimeInterval(-t)), now: qrNow) == want }
check(qrIs(30, .keys({ var k = LinkedKeys(); k.vercel = "tok"; k.updated = qrNow.addingTimeInterval(-30); return k }())), "qr: 30 s old is taken")
check(qrIs(200, .expired), "qr: 200 s old is too old (was 5 minutes)")
check(qrIs(-10, .keys({ var k = LinkedKeys(); k.vercel = "tok"; k.updated = qrNow.addingTimeInterval(10); return k }())), "qr: a few seconds ahead (clock) is taken")
check(qrIs(-120, .expired), "qr: two minutes in the future is refused")
var kL = LinkedKeys(); kL.vercel = "tok"; kL.updated = qrNow
let lockedQR = PhoneLink.qrText(kL, password: "correct horse") ?? ""
check(PhoneLink.qrText(kL, password: "short") == nil, "qr: a short password is refused")
check(PhoneLink.read(qr: lockedQR, now: qrNow) == .locked, "qr: a locked code asks for the password")
check(!lockedQR.contains(Data("tok".utf8).base64EncodedString()), "qr: a locked code does not hold the key readably")
check(PhoneLink.unlock(qr: lockedQR, password: "correct horse", now: qrNow) == .keys(kL), "qr: the password opens it")
check(PhoneLink.unlock(qr: lockedQR, password: "wrong horse!", now: qrNow) == .wrongPassword, "qr: another password does not")
check(PhoneLink.unlock(qr: lockedQR, password: "correct horse", now: qrNow.addingTimeInterval(200)) == .expired, "qr: an old locked code expired too")
var kA = LinkedKeys(); kA.vercel = "t"; kA.savingPerMonth = 12.341
var kB = kA; kB.savingPerMonth = 12.3449
check(kA.sameContent(as: kB), "same content: a saving that differs below the cent is the same")
kB.savingPerMonth = 12.36
check(!kA.sameContent(as: kB), "same content: a different cent is not")

// MARK: Repo addresses, deep links, polling, the snapshot file (IDEEN-12)

func gh(_ s: String) -> String? { RepoRef.parse(s).github }
check(gh("https://github.com/o/n.git") == "o/n" && gh("git@github.com:o/n.git") == "o/n" && gh("o/n") == "o/n", "repo: the usual forms")
check(gh("ssh://git@github.com/o/n") == "o/n", "repo: ssh:// with a user is GitHub")
check(gh("https://user@github.com/o/n") == "o/n" && gh("https://user:tok@github.com/o/n.git") == "o/n", "repo: a user (and password) in front of the host is dropped")
check(gh("https://github.com:443/o/n") == "o/n" && gh("ssh://git@github.com:22/o/n") == "o/n", "repo: a port is not part of the path")
check(RepoRef.parse("git@gitlab.com:g/n.git").otherHost == "GitLab" && RepoRef.parse("ssh://git@git.example.test:2222/g/n").otherHost == "git.example.test",
      "repo: another host is named without user and port")
let pl = DeepLink.target(project: "vercel:web", platform: nil)
check(pl.name == "web" && pl.platform == "vercel", "deep link: platform:name is split")
check(DeepLink.target(project: "Render:api", platform: nil).name == "api", "deep link: the platform may be any case")
check(DeepLink.target(project: "team:web", platform: nil).name == "team:web", "deep link: a colon that is no platform stays in the name")
check(DeepLink.sameName("Shop-Web", "shop-web") && !DeepLink.sameName("shop-web", "shop-api"), "deep link: names in any case")
check(DeepLink.target(project: "web", platform: "Vercel").platform == "Vercel", "deep link: a platform parameter is kept")
check(DeepLink.samePlatform("Vercel", "vercel") && DeepLink.samePlatform("Render", nil) && !DeepLink.samePlatform("Render", "vercel"), "deep link: platforms compare without case")
check(PollEvery.seconds(elapsed: 10) == 6 && PollEvery.seconds(elapsed: 300) == 15 && PollEvery.seconds(elapsed: 900) == 30, "polling slows down for long builds")
var pollAsks = 0.0, pollT = 0.0
while pollT < 20 * 60 { pollT += PollEvery.seconds(elapsed: pollT); pollAsks += 1 }
check(pollAsks < 100, "polling: fewer than 100 asks in 20 minutes")

// stateWord
check(PhoneProject.stateWord("BUILD_FAILED") == L("build failed", "Build fehlgeschlagen") && PhoneProject.stateWord("canceled") == L("canceled", "abgebrochen"), "stateWord: known states")
check(PhoneProject.stateWord("some_new_state") == "some new state", "stateWord: an unknown state reads as words")

// The snapshot file: missing, unreadable, from a newer app, fine
let tdir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-snap-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: tdir, withIntermediateDirectories: true)
let tfile = tdir.appendingPathComponent("snap.json")
check(DeploySnapshot.readOutcome(tfile).problem == .missing, "snapshot file: none yet is 'missing'")
check(DeploySnapshot.readOutcome(nil).problem == .noContainer, "snapshot file: no App Group is not 'no file yet'")
try? Data("not json".utf8).write(to: tfile)
check(DeploySnapshot.readOutcome(tfile).problem == .unreadable, "snapshot file: garbage is 'unreadable'")
try? Data(#"{"version":99,"at":"2026-01-01T00:00:00Z","somethingNew":{"x":1}}"#.utf8).write(to: tfile)
check(DeploySnapshot.readOutcome(tfile).problem == .appNewer, "snapshot file: a newer app's file says the widget is old")
try? DeploySnapshot.encoder.encode(DeploySnapshot.sample).write(to: tfile)
check(DeploySnapshot.readOutcome(tfile).snapshot != nil && DeploySnapshot.readOutcome(tfile).problem == nil && DeploySnapshot.read(tfile) != nil, "snapshot file: a good file reads")
try? FileManager.default.removeItem(at: tdir)

// The Smart Stack: failures first, then a long build, then an old wait
let rnow = Date()
func mkProj(_ s: DeploySnapshot.Project.Status, _ ago: TimeInterval) -> DeploySnapshot.Project {
    .init(name: "x", platform: "Vercel", status: s, commits: 1, prs: 0, since: rnow.addingTimeInterval(-ago), message: nil)
}
func mkSnap(_ ps: [DeploySnapshot.Project]) -> DeploySnapshot {
    DeploySnapshot(at: rnow, demo: false, waitingProjects: 0, waitingCommits: 0, waitingPRs: 0,
                   building: ps.filter { $0.status == .building }.count, failed: ps.filter { $0.status == .failed }.count,
                   saving: nil, projects: ps)
}
check(mkSnap([mkProj(.failed, 60)]).relevanceScore(at: rnow) == 10, "relevance: a failure is 10")
check(mkSnap([mkProj(.building, 60)]).relevanceScore(at: rnow) == nil, "relevance: a fresh build is not raised")
check(mkSnap([mkProj(.building, 20 * 60)]).relevanceScore(at: rnow) == 6, "relevance: a build over 15 minutes is 6")
check(mkSnap([mkProj(.waiting, 30 * 3600)]).relevanceScore(at: rnow) == 3, "relevance: a project waiting over a day is 3")
check(mkSnap([mkProj(.waiting, 3600)]).relevanceScore(at: rnow) == nil, "relevance: a short wait is not raised")

// MARK: Round 12 (iOS)

// Spoken: the age is said only for a state older than 15 minutes
let sNow = Date()
check(Spoken.freeze(nil).hasPrefix(L("Not known", "Nicht bekannt")), "spoken freeze: no feed is not known")
let askAt = ISO8601DateFormatter().date(from: "2026-01-02T12:00:00Z")!
let askFeed = PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","at":"2026-01-02T11:00:00Z","freeze":{"closedNow":true,"reason":"Holidays"},"oncall":{"name":"Sam"},"deploys":{"day":"2026-01-02","total":3,"failed":1},"budget":{"spentUsd":12.5}}"#.utf8))
check(Spoken.freeze(askFeed, now: askAt) == L("Yes, deploys are closed: Holidays.", "Ja, Deploys sind gesperrt: Holidays."), "spoken freeze: closed with its reason")
check(Spoken.onCall(askFeed, now: askAt) == L("On call: Sam.", "Bereitschaft: Sam."), "spoken on call: the name")
check(!Spoken.onCall(askFeed, now: askAt, hideNames: true).contains("Sam"), "spoken on call: hidden names stay unsaid")
check(Spoken.deploysToday(askFeed, now: askAt, timeZone: TimeZone(identifier: "UTC")!).total == 3, "spoken today: the Mac's count")
check(Spoken.deploysToday(askFeed, now: askAt.addingTimeInterval(86400), timeZone: TimeZone(identifier: "UTC")!).total == nil, "spoken today: yesterday's count is not today's")
check(Spoken.monthCost(askFeed, now: askAt).usd == 12.5 && Spoken.monthCost(nil, now: askAt).usd == nil, "spoken cost: the budget's month, else not known")
check(Spoken.accounts(refused: [], silent: []) == L("Every key answers.", "Alle Schlüssel antworten."), "spoken accounts: all fine")
check(Spoken.accounts(refused: ["Vercel"], silent: ["Render"]) == L("Key refused: Vercel. No answer: Render.", "Schlüssel abgelehnt: Vercel. Keine Antwort: Render."), "spoken accounts: refused and silent")
check(Spoken.age(sNow.addingTimeInterval(-60), now: sNow) == "", "spoken: a fresh state says no age")
check(Spoken.age(sNow.addingTimeInterval(-20 * 60), now: sNow) != "", "spoken: an old state says its age")
check(Spoken.age(nil, now: sNow) == "", "spoken: no time, no age")
check(Spoken.failures([], hideNames: true) == L("Nothing failed.", "Nichts ist fehlgeschlagen."), "spoken: nothing failed")
let sFailed: PhoneProject = { var p = PhoneProject(provider: .vercel, id: "p1", name: "alpha"); p.latestState = "ERROR"; p.liveState = "READY"; return p }()
check(Spoken.failures([sFailed]).contains("alpha"), "spoken: failures name the project")
check(!Spoken.failures([sFailed], hideNames: true).contains("alpha"), "spoken: with the lock on no name is said")

// The remembered GitHub limit
RateGate.clear()
check(RateGate.until == nil, "rate gate: none at first")
RateGate.note(APIError(status: 403, message: "x", rateLimited: true, retryAt: sNow.addingTimeInterval(600)), now: sNow)
check(RateGate.until != nil, "rate gate: a spent limit is remembered")
RateGate.clear()
RateGate.note(APIError(status: 403, message: "x", rateLimited: true, retryAt: sNow.addingTimeInterval(86400)), now: sNow)
check((RateGate.until?.timeIntervalSince(sNow) ?? 9e9) <= 3601, "rate gate: at most an hour ahead")
RateGate.clear()
RateGate.note(APIError(status: 500, message: "x"), now: sNow)
check(RateGate.until == nil, "rate gate: another error sets nothing")
RateGate.note(APIError(status: 403, message: "x", rateLimited: true, retryAt: sNow.addingTimeInterval(-5)), now: sNow)
check(RateGate.until == nil, "rate gate: a limit that has passed is no limit")

// Render: the last good deploys stand in for a failed read, for ten minutes
RenderDeps.shared.removeAll()
RenderDeps.shared.set("srv-1", [["status": "live"]])
check(RenderDeps.shared.recent("srv-1") != nil, "render deps: kept")
check(RenderDeps.shared.recent("srv-1", now: Date().addingTimeInterval(700)) == nil, "render deps: not after ten minutes")
check(RenderDeps.shared.recent("srv-2") == nil, "render deps: unknown service")

// History cache
HistoryCache.clear()
check(HistoryCache.load("Vercel/a") == nil, "history cache: empty at first")
HistoryCache.save([DeployRecord(id: "d1", state: "READY", at: sNow, sha: "abc1234", title: "Fix")], for: "Vercel/a")
check(HistoryCache.load("Vercel/a")?.first?.id == "d1" && HistoryCache.load("Vercel/a")?.first?.title == "Fix", "history cache: round trip")
UserDefaults.standard.set(true, forKey: HistoryCache.noTitlesKey)
HistoryCache.save([DeployRecord(id: "d2", state: "READY", at: sNow, title: "Fix for customer")], for: "Vercel/b")
UserDefaults.standard.removeObject(forKey: HistoryCache.noTitlesKey)
check(HistoryCache.load("Vercel/b")?.first?.id == "d2" && HistoryCache.load("Vercel/b")?.first?.title == nil, "history cache: without commit texts when they are not to be stored")
for i in 0..<(HistoryCache.limit + 5) { HistoryCache.save([], for: "k\(i)") }
check(HistoryCache.load("Vercel/a") == nil, "history cache: the oldest are dropped past the limit")
HistoryCache.clear()
check(HistoryCache.load("k44") == nil, "history cache: clear")

// Followed runs
UserDefaults.standard.removeObject(forKey: FollowedRuns.defaultsKey)
FollowedRuns.add(key: "Vercel/a", id: "d1", now: sNow)
FollowedRuns.add(key: "Vercel/a", id: "d2", now: sNow)
check(FollowedRuns.fresh(now: sNow).count == 1 && FollowedRuns.fresh(now: sNow).first?.id == "d2", "followed runs: one per project, the newest id")
check(FollowedRuns.fresh(now: sNow.addingTimeInterval(59 * 60)).count == 1 && FollowedRuns.fresh(now: sNow.addingTimeInterval(61 * 60)).isEmpty,
      "followed runs: a slow build for an hour, then none")
FollowedRuns.remove("Vercel/a")
check(FollowedRuns.fresh(now: sNow).isEmpty, "followed runs: removed at the end")
// Notification choice and "hide until tomorrow".
check(NoteChoice.wanted(id: "failed:p", key: "p", failuresOnly: true, muted: []) && !NoteChoice.wanted(id: "waiting:p", key: "p", failuresOnly: true, muted: []), "notes: failures only")
check(!NoteChoice.wanted(id: "failed:p", key: "p", failuresOnly: false, muted: ["p"]) && !NoteChoice.wanted(id: "waiting:p", key: "p", failuresOnly: false, muted: [], hidden: true), "notes: muted project, hidden waiting")
let snoozeStore = UserDefaults(suiteName: "snooze-test")!
Snooze.clear(snoozeStore)
Snooze.hide("Vercel/a", now: sNow, snoozeStore)
// It ends at 7:00 the next day: up to 31 hours away just after midnight, 32 when the clocks change.
check(Snooze.active(now: sNow, snoozeStore)["Vercel/a"] != nil && Snooze.active(now: sNow.addingTimeInterval(33 * 3600), snoozeStore).isEmpty, "hide until tomorrow ends with the day")
Snooze.clear(snoozeStore)
check(PhoneProject.vercelProjectPage(inspector: "https://vercel.com/team/web/abc") == "https://vercel.com/team/web" && PhoneProject.vercelProjectPage(inspector: "http://evil.example/a/b/c") == nil, "Vercel project page from the inspector address")
var costTeam = PhoneProject(provider: .vercel, id: "c1", name: "web"); costTeam.vercelDashboard = "https://vercel.com/acme/web"
var costOther = costTeam; costOther.vercelDashboard = "https://vercel.com/other/web"
check(PhoneProject.vercelCosts([costTeam])?.absoluteString == "https://vercel.com/acme/~/usage"
      && PhoneProject.vercelCosts([costTeam, costOther])?.absoluteString == "https://vercel.com/dashboard", "Vercel costs: the one team's usage page")
// Widgets: what a failure widget may say, and which run is "next".
var ws = DeploySnapshot.sample
ws.failed = 2
check(ws.failures(stale: true) == .failed(2), "widgets: a failure stays a failure when old")
ws.failed = 0
check(ws.failures(stale: true) == .unknown && ws.failures(stale: false) == .none, "widgets: an old snapshot cannot say nothing failed")
ws.nextScheduled = .init(name: "web", platform: "Vercel", at: sNow)
check(ws.upcomingRun(at: sNow.addingTimeInterval(-1))?.name == "web" && ws.upcomingRun(at: sNow) == nil, "widgets: a past run is not the next one")
check(ws.upcomingRuns(at: sNow.addingTimeInterval(-1)).map(\.name) == ["web"], "change calendar: an older snapshot gives its one next run")
ws.scheduled = [.init(name: "b", platform: "", at: sNow.addingTimeInterval(7200)), .init(name: "a", platform: "Vercel", at: sNow.addingTimeInterval(3600)),
                .init(name: "a", platform: "Vercel", at: sNow.addingTimeInterval(3600)), .init(name: "old", platform: "", at: sNow.addingTimeInterval(-60))]
check(ws.upcomingRuns(at: sNow).map(\.name) == ["a", "b"] && ws.upcomingRuns(at: sNow, limit: 1).count == 1, "change calendar: planned runs ahead, soonest first, once")
check((try? JSONDecoder().decode(DeploySnapshot.self, from: JSONEncoder().encode(ws)))?.scheduled?.count == 4, "change calendar: the list survives the snapshot file")
// Runs saved before rollbacks were kept still read.
UserDefaults.standard.set(Data(#"[{"key":"Vercel/a","id":"d1","started":\#(sNow.timeIntervalSinceReferenceDate)}]"#.utf8), forKey: FollowedRuns.defaultsKey)
check(FollowedRuns.fresh(now: sNow).first?.rollback == nil && FollowedRuns.fresh(now: sNow).first?.id == "d1", "followed runs: an older record still reads")
FollowedRuns.add(key: "Vercel/a", id: "d3", rollback: true, byTarget: true, sha: "abc", now: sNow)
check(FollowedRuns.fresh(now: sNow).first?.rollback == true && FollowedRuns.fresh(now: sNow).first?.byTarget == true, "followed runs: a rollback is kept")
FollowedRuns.remove("Vercel/a")

// The filtered widget picture
let fSnap = DeploySnapshot(at: sNow, demo: false, waitingProjects: 2, waitingCommits: 3, waitingPRs: 2, building: 1, failed: 1,
                           byPlatform: nil, saving: nil, projects: [
    .init(name: "a", platform: "Vercel", status: .failed, commits: 1, prs: 0, since: sNow, message: nil),
    .init(name: "b", platform: "Render", status: .waiting, commits: 2, prs: 2, since: sNow, message: nil),
    .init(name: "c", platform: "Vercel", status: .building, commits: 0, prs: 0, since: sNow, message: nil),
    .init(name: "d", platform: "Vercel", status: .waiting, commits: 1, prs: 0, since: sNow, message: nil)])
var fWithSplit = fSnap
fWithSplit.byPlatform = DeploySnapshot.platformCounts(fSnap.projects)
check(fWithSplit.byPlatform?.first { $0.platform == "Render" }?.prs == 2, "platform counts: PRs of Render")
// A broken project with new commits is one row, counted as waiting and as failed: "+N more" goes by the rows.
var fBoth = fSnap; fBoth.waitingProjects = 3; fBoth.total = fSnap.projects.count
fBoth.byPlatform = DeploySnapshot.platformCounts(fSnap.projects) { _ in (projects: 2, commits: 5, prs: 1) }
check(fBoth.rowTotal == 4 && fBoth.listsAll && fBoth.filtered(platform: "Vercel", onlyFailed: false).rowTotal == 3
      && fBoth.filtered(platform: "Vercel", onlyFailed: false).waitingPRs == 1 && fBoth.filtered(platform: nil, onlyFailed: true).rowTotal == 1,
      "row total: not the sum of the counts, per platform too")
check(fWithSplit.filtered(platform: "Vercel", onlyFailed: false).projects.map(\.name) == ["a", "c", "d"], "filtered: one platform's rows")
check(fWithSplit.filtered(platform: "Vercel", onlyFailed: false).failed == 1 && fWithSplit.filtered(platform: "Vercel", onlyFailed: false).waitingPRs == 0, "filtered: one platform's numbers")
check(fWithSplit.filtered(platform: nil, onlyFailed: true).projects.map(\.name) == ["a"], "filtered: only failed rows")
check(fWithSplit.filtered(platform: nil, onlyFailed: true).waitingProjects == 0 && fWithSplit.filtered(platform: nil, onlyFailed: true).failed == 1, "filtered: only failed numbers")
check(fSnap.filtered(platform: nil, onlyFailed: false) == fSnap, "filtered: nothing asked, nothing changed")
var fCut = fWithSplit; fCut.projects.removeLast()   // "d" waits but is not listed
check(fCut.filtered(platform: nil, onlyFailed: false).matching("d").notListed
      && !fWithSplit.filtered(platform: nil, onlyFailed: false).matching("zzz").notListed, "filtered: a cut list does not claim a project is not there")
check(!fCut.filtered(platform: "Render", onlyFailed: false).matching("zzz").notListed, "filtered: a platform listed in full can say a name is not there")
// The "only failed" widget counts failures; it never says "0 PRs waiting" or "Nothing waits".
let fFailed = fWithSplit.filtered(platform: nil, onlyFailed: true)
check(fFailed.onlyFailed == true && fSnap.filtered(platform: nil, onlyFailed: false).onlyFailed == nil, "filtered: only failed is marked for its own view")
var fNone = fFailed; fNone.failed = 0; fNone.language = "de"
check(fNone.failureLine(stale: false) == "Nichts fehlgeschlagen" && fNone.failureLine(stale: true) == "Veraltet: App öffnen", "filtered: only failed without a failure, fresh and old")
fNone.failed = 2
check(fNone.failureLine(stale: true) == "fehlgeschlagen", "filtered: an old failure is still a failure")
fNone.failed = 0; fNone.projects = []; fNone.cutShort = true
check(fNone.failureLine(stale: false) == "Nicht in der Kurzliste: App öffnen", "filtered: only failed in a cut list does not claim nothing failed")
do {
    var s = DeploySnapshot.sample
    check(s.spokenAge(stale: false) == "" && !s.spokenAge(stale: true).isEmpty, "widgets: VoiceOver hears that the data is old, and only then")
    s.onlyFailed = true; s.failed = 0
    check(s.spokenAge(stale: true) == "", "widgets: not said twice when the failure line says out of date")
    s.failed = 1
    check(!s.spokenAge(stale: true).isEmpty, "widgets: an old failure count is said to be old")
}
check(cancelLostText(URLError(.timedOut), "shop-web")?.contains("shop-web") == true && cancelLostText(APIError(status: 502, message: ""), "shop-web") != nil,
      "cancel: a lost answer is not said as a failed cancel")
check(cancelLostText(APIError(status: 409, message: "finished"), "shop-web") == nil && cancelLostText(APIError(status: 401, message: ""), "shop-web") == nil,
      "cancel: a host's answer stays its own error")
check(cancelLostText(URLError(.cannotConnectToHost), "shop-web") == nil && cancelLostText(URLError(.notConnectedToInternet), "shop-web") == nil,
      "cancel: a request that never left keeps its plain reason")
check(AppLink.parse(URL(string: "deploycenter://info")!) == .home, "links: the Codex widget's link opens the app")
check(AppLink.parse(URL(string: "deploycenter://private")!) == .hideNames, "links: the private mode control hides the names")

// An error body is masked before it reaches a toast
check(!(LogMask.mask("vercel deploy --token abcdefSECRET123456 --prod") ?? "").contains("abcdefSECRET123456"), "error body: a token is masked")

// A saved Mac figure: the snapshot's saving is the monthly figure
check(DeploySnapshot.Saving(before: 120.0 / 30, after: 0).month == 120, "saving: a month's figure round-trips")

// MARK: Keychain logic against a fake (IDEEN-12 C58)

final class FakeKeychain: KeychainBackend {
    var items: [String: Data] = [:]            // "group|key"
    var missingEntitlement: Set<String> = []   // groups that are "not in the signature"
    var lockedDevice = false
    private func id(_ k: String, _ g: String?) -> String { (g ?? "-") + "|" + k }
    func copy(_ key: String, group: String?) -> (status: OSStatus, data: Data?) {
        if lockedDevice { return (errSecInteractionNotAllowed, nil) }
        if let g = group, missingEntitlement.contains(g) { return (errSecMissingEntitlement, nil) }
        guard let d = items[id(key, group)] else { return (errSecItemNotFound, nil) }
        return (errSecSuccess, d)
    }
    func write(_ key: String, _ value: Data, group: String?) -> OSStatus {
        if let g = group, missingEntitlement.contains(g) { return errSecMissingEntitlement }
        items[id(key, group)] = value; return errSecSuccess
    }
    func delete(_ key: String, group: String?) -> OSStatus {
        if let g = group, missingEntitlement.contains(g) { return errSecMissingEntitlement }
        return items.removeValue(forKey: id(key, group)) == nil ? errSecItemNotFound : errSecSuccess
    }
}
let fk = FakeKeychain()
Keychain.backend = fk; Keychain.ownGroup = "TEAM.app.test"; Keychain.sharedGroup = "TEAM.app.deploycenter.shared"
check(Keychain.lookup("vercel") == .missing, "keychain: nothing at first")
check(Keychain.set("vercel", "  tok123  ") && Keychain.get("vercel") == "tok123", "keychain: set trims and reads back")
check(fk.items["TEAM.app.test|vercel"] != nil, "keychain: written into the app's own group")
check(Keychain.set("render", "rnd_made-up") && Keychain.set("github", "ghp_made-up")
      && !fk.items.keys.contains { $0.hasPrefix("TEAM.app.deploycenter.shared|") }, "keychain: a new key never goes into the team group")
fk.items = [:]
fk.items["-|render"] = Data("old-key".utf8)
check(Keychain.lookup("render") == .found("old-key"), "keychain: an old item outside the own group is found")
check(fk.items["TEAM.app.test|render"] != nil, "keychain: ... and moved into the own group")
fk.items = ["TEAM.app.deploycenter.shared|render": Data("team-key".utf8)]
// the migration reads with no group: the fake keeps the team item apart, so it stays missing; a delete of both places works
check(Keychain.set("render", ""), "keychain: an empty value deletes (own and team group)")
check(fk.items.isEmpty, "keychain: nothing is left after the delete")
fk.missingEntitlement = ["TEAM.app.test"]
check(Keychain.set("github", "ghp-abc") && fk.items["-|github"] != nil, "keychain: own group not in the signature: writes without a group")
check(Keychain.get("github") == "ghp-abc", "keychain: ... and reads it back the same way")
fk.missingEntitlement = []
fk.lockedDevice = true
check(Keychain.lookup("github") == .failed, "keychain: a locked device is 'failed', not 'missing'")
fk.lockedDevice = false
Keychain.backend = SystemKeychain()
let strictBefore = UserDefaults.standard.object(forKey: Keychain.strictKey)
UserDefaults.standard.set(false, forKey: Keychain.strictKey)
check(Keychain.mayRead(inBackground: true) && Keychain.mayRead(inBackground: false), "keychain: without strict protection keys are read in the background")
UserDefaults.standard.set(true, forKey: Keychain.strictKey)
check(!Keychain.mayRead(inBackground: true) && Keychain.mayRead(inBackground: false), "keychain: strict protection reads no key in the background")
UserDefaults.standard.set(false, forKey: Keychain.strictKey)
UserDefaults.standard.set(["strictKeyProtection": true], forKey: ManagedConfig.defaultsKey)
check(Keychain.strict && !Keychain.mayRead(inBackground: true), "keychain: the MDM's strictKeyProtection counts like the switch")
UserDefaults.standard.removeObject(forKey: ManagedConfig.defaultsKey)
UserDefaults.standard.set(["undoWindowMinSeconds": 20], forKey: ManagedConfig.defaultsKey)
check(UndoWindow.seconds == 20, "undo window: the MDM's shortest wait applies (\(UndoWindow.seconds))")
UserDefaults.standard.removeObject(forKey: ManagedConfig.defaultsKey)
UserDefaults.standard.set(strictBefore, forKey: Keychain.strictKey)

// MARK: Widget words (IDEEN-12 C59)
check(Words(german: false)("Live", "Live!") == "Live" && Words(german: true)("Live", "Live!") == "Live!", "words: picks the language")
check(Words(german: false).n(1, ("PR waiting", "PR wartet"), ("PRs waiting", "PRs warten")) == "1 PR waiting", "words: one")
check(Words(german: true).n(3, ("PR waiting", "PR wartet"), ("PRs waiting", "PRs warten")) == "3 PRs warten", "words: many")
check(Words(german: false).n(0, ("project", "Projekt"), ("projects", "Projekte")) == "0 projects", "words: zero is plural")
check(Words(DeploySnapshot.sample).german == (DeploySnapshot.localized(DeploySnapshot.sample.language, "en", "de") == "de"), "words: follows the snapshot's language")
check(Words.staleAfter == 3 * 3600, "words: a snapshot is old after three hours")

// MARK: Failure hint

check(FailureHint.hint(for: "") == nil && FailureHint.hint(for: "   ") == nil, "hint: an empty text has none")
check(FailureHint.hint(for: "Deploy window closed until 09:00")?.anchor == "deploy-window-closed", "hint: a documented topic links its section")
check(FailureHint.hint(for: "FATAL ERROR: Reached heap limit - JavaScript heap out of memory")?.anchor == "out-of-memory"
      && FailureHint.hint(for: "FATAL ERROR: JavaScript heap out of memory")?.en.contains("memory") == true, "hint: out of memory")
check(FailureHint.hint(for: "Error: Cannot find module 'left-pad'")?.en.contains("missing") == true, "hint: a missing module")
check(FailureHint.hint(for: "npm ERR! code ERESOLVE")?.en.contains("versions") == true, "hint: a dependency conflict")
check(FailureHint.hint(for: "sh: 1: next: command not found")?.de.contains("Befehl") == true, "hint: a missing command, in German")
check(FailureHint.hint(for: "Compiled successfully") == nil, "hint: a good line has none")
// Error messages of the app: the same guide sections, never a build cause.
check(FailureHint.forMessage(APIError(status: 401, message: "bad credentials").localizedDescription)?.anchor == "http-401--403"
      && FailureHint.forMessage("GitHub: HTTP 403: rate limit exceeded")?.anchor == "rate-limit-exceeded", "message help: a documented status")
check(FailureHint.forMessage("Permission denied") == nil && FailureHint.forMessage("The request timed out.") == nil
      && FailureHint.forMessage("") == nil, "message help: a build cause is no help for an app error")
check(FailureHint.hint(for: "ERROR: ignored build step")?.anchor == "skipped-or-canceled-by-vercel-ignored-build-step", "hint: ErrorHelp's phrase")
let hintLog = ["npm warn deprecated x", "Error: ENOSPC: no space left on device", "Error: Cannot find module 'a'"]
check(FailureHint.hint(lines: hintLog, errorAt: 2)?.en.contains("missing") == true, "hint: the error line decides")
check(FailureHint.hint(lines: hintLog, errorAt: nil)?.en.contains("disk") == true, "hint: no error line, the first match in order")
check(FailureHint.hint(lines: hintLog, errorAt: 9)?.en.contains("disk") == true, "hint: an error index out of range falls back")
check(FailureHint.hint(lines: [], errorAt: 0) == nil, "hint: an empty log has none")
let anchored = FailureHint.hint(for: "deploy window closed")!
check(FailureHint.url(for: anchored, german: true)?.absoluteString == "https://deploycenter.app/de/docs/troubleshooting/#deploy-window-closed"
      && FailureHint.url(for: anchored, german: false)?.absoluteString == "https://deploycenter.app/docs/troubleshooting/#deploy-window-closed",
      "hint: the link follows the language")
check(FailureHint.url(for: FailureHint.hint(for: "command not found")!, german: false) == nil, "hint: a cause without a topic has no link")
check(FailureHint.causes.allSatisfy { !$0.needles.isEmpty && $0.needles.allSatisfy { $0 == $0.lowercased() } && !$0.en.isEmpty && !$0.de.isEmpty },
      "hint: every cause has lowercase phrases and both texts")

// MARK: Note plan

do {
    let f = NotePlan.make(id: "failed:site", project: "site", projectName: "Site", hideNames: false)
    check(f.thread == "deploy-center-site" && f.relevance == 1.0 && f.level == .active && !f.waiting && f.summaryArgument == "Site", "note plan: a failure is one thread per project, urgent, named")
    let w = NotePlan.make(id: "waiting:site", project: "site", projectName: "Site", hideNames: false)
    check(w.waiting && w.relevance == 0.3 && w.level == .passive, "note plan: waiting is quiet and offers the deploy action")
    check(NotePlan.make(id: "recovered:a", project: "a", hideNames: false).relevance == 0.5
          && NotePlan.make(id: "live:a", project: "a", hideNames: false).relevance == 0.5, "note plan: good news ranks in the middle")
    check(NotePlan.make(id: "deploy-a-123", project: "a", hideNames: false).relevance == 0.7, "note plan: a deploy's end ranks above news")
    check(f.redeploy && !NotePlan.make(id: "failed:site", project: "site", hideNames: false, refused: true).redeploy,
          "note plan: a failure a rule would refuse offers no deploy again")
    let s = NotePlan.make(id: "summary", project: nil, hideNames: false)
    check(s.thread == "deploy-center" && s.summaryArgument == nil && s.level == .passive, "note plan: the summary has its own thread and no name")
    check(NotePlan.make(id: "failed:site", project: "site", projectName: "Site", hideNames: true).summaryArgument == nil, "note plan: no project name with Lock the app")
    check(NotePlan.make(id: nil, project: "a", projectName: "", hideNames: false).summaryArgument == nil, "note plan: an empty name is none")
    check(NotePlan.identifier(id: "failed:a", project: "a") == "failed:a" && NotePlan.identifier(id: nil, project: "a") == "deploy-a"
          && NotePlan.identifier(id: nil, project: nil) == "deploy-", "note plan: the same news has the same identifier")
}

// MARK: Timeline

do {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)             // a fixed moment
    let day: TimeInterval = 86400
    let startToday = cal.startOfDay(for: now)
    func rec(_ id: String, _ state: String, _ at: Date?) -> DeployRecord { DeployRecord(id: id, state: state, at: at) }
    let a = DeployTimeline.Source(key: "vercel/a", name: "Alpha", records: [
        rec("1", "READY", now.addingTimeInterval(-3600)), rec("2", "ERROR", startToday.addingTimeInterval(-3600)),
        rec("3", "READY", startToday.addingTimeInterval(-day * 3)), rec("old", "READY", startToday.addingTimeInterval(-day * 9)),
        rec("none", "READY", nil)])
    let b = DeployTimeline.Source(key: "render/b", name: "Beta", records: [
        rec("1", "live", now.addingTimeInterval(-60)), rec("fut", "live", now.addingTimeInterval(7200))])
    let days = DeployTimeline.build([a, b], now: now, calendar: cal)
    check(days.count == 3, "timeline: three days with deploys")
    check(days.first?.label == .today && days.first?.items.count == 3, "timeline: today first, a future time counts as today")
    check(days.first?.items.map(\.id).first == "render/b/fut" || days.first?.items.first?.projectName == "Beta", "timeline: newest first")
    check(days.dropFirst().first?.label == .yesterday && days.dropFirst().first?.failures == 1, "timeline: yesterday, with its failure counted")
    if case .date(let d)? = days.last?.label { check(d == startToday.addingTimeInterval(-day * 3), "timeline: an older day carries its date") }
    else { check(false, "timeline: an older day carries its date") }
    let ids = days.flatMap(\.items).map(\.id)
    check(!ids.contains("vercel/a/old") && !ids.contains("vercel/a/none"), "timeline: older than the window and undated are left out")
    check(Set(ids).count == ids.count && ids.contains("vercel/a/1") && ids.contains("render/b/1"), "timeline: the same deploy id in two projects stays two items")
    check(DeployTimeline.build([a, b], now: now, calendar: cal, days: 7, limit: 2).flatMap(\.items).count == 2, "timeline: the limit keeps the newest")
    check(DeployTimeline.build([a, b], now: now, calendar: cal, days: 1).count == 1, "timeline: one day is today only")
    check(DeployTimeline.build([], now: now, calendar: cal).isEmpty && DeployTimeline.build([a], now: now, calendar: cal, days: 0).isEmpty, "timeline: nothing in, nothing out")
    let tie = DeployTimeline.build([DeployTimeline.Source(key: "x", name: "X", records: [rec("b", "READY", now), rec("a", "READY", now)])], now: now, calendar: cal)
    check(tie.first?.items.map(\.id) == ["x/a", "x/b"], "timeline: the same time sorts by id, so the order is stable")
}

// MARK: Adaptive layout

do {
    typealias S = AdaptiveLayout.TextScale
    check(AdaptiveLayout.summary(.large) == .row && AdaptiveLayout.summary(.xxLarge) == .row, "layout: the standard sizes show four in a row")
    check(AdaptiveLayout.summary(.xxxLarge) == .grid, "layout: the largest standard size shows two by two")
    check(S.allCases.filter { $0.isAccessibility }.allSatisfy { AdaptiveLayout.summary($0) == .column }, "layout: every accessibility size shows one column")
    check(zip(S.allCases, S.allCases.dropFirst()).allSatisfy { AdaptiveLayout.summary($0) <= AdaptiveLayout.summary($1) },
          "layout: a larger text never gets the tighter summary")
    check(S.allCases.count == 12 && S.allCases.first == .xSmall && S.allCases.last == .accessibility5, "layout: twelve sizes, in order")
    check(AdaptiveLayout.allColumns(width: 1194, scale: .large) && !AdaptiveLayout.allColumns(width: 834, scale: .large)
          && !AdaptiveLayout.allColumns(width: 0, scale: .large), "layout: all three columns from 1100 pt, two below and before the width is known")
    check(!AdaptiveLayout.allColumns(width: 1366, scale: .accessibility1), "layout: an accessibility size never starts with three columns")
    check(AdaptiveLayout.timeBesideName(.xxxLarge) && !AdaptiveLayout.timeBesideName(.accessibility1), "layout: the time goes under the name from the first accessibility size")
    check(AdaptiveLayout.titleLines(.large) == 1 && AdaptiveLayout.titleLines(.xxxLarge) == 2 && AdaptiveLayout.titleLines(.accessibility3) == nil,
          "layout: titles get more lines as the text grows, none cut at accessibility sizes")
}

// Health score and open outages.
do {
    let now = Date()
    func rec(_ id: String, _ state: String, _ daysAgo: Double) -> DeployRecord { DeployRecord(id: id, state: state, at: now.addingTimeInterval(-daysAgo * 86400)) }
    let clean = PhoneHealth.score([rec("1", "READY", 1), rec("2", "READY", 2)], now: now)
    check(clean.score == 100, "health: a clean project scores 100")
    let open = PhoneHealth.score([rec("1", "READY", 5), rec("2", "ERROR", 2)], now: now)
    check(open.openOutage && open.openSince != nil, "health: a failure with no good deploy after it is open")
    check(PhoneHealth.score([rec("1", "CANCELED", 1)], now: now).score == nil, "health: canceled counts for nothing")
    let healed = PhoneHealth.score([rec("1", "ERROR", 3), rec("2", "READY", 2.99)], now: now)
    check(!healed.openOutage, "health: a good deploy after a failure ends the outage")
    check(HealthFormula.lerp(0.25, best: 0, worst: 0.5, max: 40) == 20, "formula: linear between best and worst")
    var broken = PhoneProject(provider: .vercel, id: "p1", name: "shop")
    broken.latestState = "ERROR"
    var fine = PhoneProject(provider: .vercel, id: "p2", name: "blog")
    fine.latestState = "READY"
    let out = PhoneHealth.outages([broken, fine], history: { _ in [rec("1", "READY", 4), rec("2", "ERROR", 1)] }, now: now)
    check(out.map(\.name) == ["shop"], "outages: only the project whose newest deploy failed")
    var down = PhoneProject(provider: .render, id: "s1", name: "api"); down.latestState = "build_failed"
    let pages = PhoneHealth.statusPages(PhoneHealth.outages([broken, down, broken], history: { _ in nil }, now: now))
    check(pages.map(\.0) == [.vercel, .render] && pages[1].1.host == "status.render.com", "outages: one status page per host")
    check(PhoneHealth.average([fine], history: { _ in nil }, now: now) == nil, "average: nothing cached, nothing said")
    check(PhoneHealth.average([fine], history: { _ in [rec("1", "READY", 1)] }, now: now)?.score == 100, "average: one clean project")
}

// MARK: Widget refresh

do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ s: TimeInterval) -> Date { now.addingTimeInterval(-s) }
    check(WidgetRefresh.interval(snapshotAt: ago(60), building: 0, now: now) == 30 * 60, "refresh: nothing moves, every 30 minutes")
    check(WidgetRefresh.interval(snapshotAt: ago(60), building: 2, now: now) == 5 * 60, "refresh: a build runs, every 5 minutes")
    check(WidgetRefresh.interval(snapshotAt: ago(Words.staleAfter + 1), building: 2, now: now) == 60 * 60, "refresh: an out-of-date snapshot waits longer, even with a build in it")
    check(WidgetRefresh.interval(snapshotAt: ago(Words.staleAfter), building: 1, now: now) == 5 * 60, "refresh: exactly three hours old is not yet out of date")
    check(WidgetRefresh.interval(snapshotAt: nil, building: 0, now: now) == 30 * 60, "refresh: no snapshot, every 30 minutes")
    check(WidgetRefresh.nextReload(snapshotAt: ago(60), building: 1, now: now) == now.addingTimeInterval(300), "refresh: the next reload is now plus the interval")
    check(WidgetRefresh.staleEntryDate(snapshotAt: ago(60), building: 1, now: now) == ago(60).addingTimeInterval(Words.staleAfterBuilding), "refresh: with a build running the out-of-date entry sits ten minutes after the snapshot")
    check(WidgetRefresh.staleEntryDate(snapshotAt: ago(3600), now: now) == ago(3600).addingTimeInterval(Words.staleAfter), "refresh: the out-of-date entry sits three hours after the snapshot")
    check(WidgetRefresh.staleEntryDate(snapshotAt: ago(Words.staleAfter), now: now) == nil && WidgetRefresh.staleEntryDate(snapshotAt: nil, now: now) == nil,
          "refresh: no out-of-date entry when it is already past or there is no snapshot")
}

// Followed runs keep their start across a restart (ideas E1)
UserDefaults.standard.removeObject(forKey: FollowedRuns.defaultsKey)
FollowedRuns.add(key: "Vercel/r", id: "d1", now: sNow)
FollowedRuns.add(key: "Vercel/r", id: "d1", now: sNow.addingTimeInterval(600))
check(FollowedRuns.fresh(now: sNow.addingTimeInterval(601)).first?.started == sNow, "followed runs: the same deploy keeps its first start")
FollowedRuns.add(key: "Vercel/r", id: "d2", now: sNow.addingTimeInterval(700))
check(FollowedRuns.fresh(now: sNow.addingTimeInterval(701)).first?.started == sNow.addingTimeInterval(700), "followed runs: a new deploy of the project starts afresh")
FollowedRuns.remove("Vercel/r")

// A deploy that may have started (ideas E2)
check(deployMayHaveStarted(APIError(status: 502, message: "")), "deploy: a 502 may have started the build")
check(deployMayHaveStarted(APIError(status: 504, message: "")), "deploy: a 504 may have started the build")
check(deployMayHaveStarted(URLError(.timedOut)), "deploy: a timeout may have started the build")
check(!deployMayHaveStarted(URLError(.cancelled)), "deploy: a cancel did not start one")
check(!deployMayHaveStarted(APIError(status: 403, message: "")), "deploy: a 403 started nothing")
check(!deployMayHaveStarted(APIError(status: 429, message: "", rateLimited: true)), "deploy: a rate limit started nothing")

// What follow does with a failed poll (ideas E3)
let pNow = Date(timeIntervalSince1970: 1_800_000_000)
check(PollFailure.decide(APIError(status: 401, message: ""), elapsed: 60, now: pNow) == .stop, "poll: 401 stops")
check(PollFailure.decide(APIError(status: 403, message: "no"), elapsed: 60, now: pNow) == .stop, "poll: 403 without a limit stops")
check(PollFailure.decide(APIError(status: 404, message: ""), elapsed: 5, now: pNow) == .retry, "poll: an early 404 is retried")
check(PollFailure.decide(APIError(status: 404, message: ""), elapsed: 60, now: pNow) == .stop, "poll: a later 404 stops")
check(PollFailure.decide(APIError(status: 403, message: "", rateLimited: true, retryAt: pNow.addingTimeInterval(90)), elapsed: 60, now: pNow) == .wait(90),
      "poll: a GitHub 403 limit waits until it is free")
check(PollFailure.decide(APIError(status: 429, message: "", rateLimited: true), elapsed: 60, now: pNow) == .wait(1), "poll: a 429 without a time waits a moment")
check(PollFailure.decide(APIError(status: 503, message: ""), elapsed: 60, now: pNow) == .retry, "poll: a 503 is retried")
check(PollFailure.decide(URLError(.notConnectedToInternet), elapsed: 60, now: pNow) == .retry, "poll: offline is retried")

// A project that was never deployed (ideas E6)
func neverCase(_ f: (inout PhoneProject) -> Void) -> PhoneProject {
    var p = PhoneProject(provider: .vercel, id: "p1", name: "atlas"); p.deployable = true; p.headSha = "abc1234"; p.headAt = sNow; f(&p); return p
}
check(neverCase { _ in }.neverDeployed && neverCase { _ in }.group == .waiting && !neverCase { _ in }.upToDate, "never deployed: commits but no production deploy is waiting")
check(!neverCase { $0.liveSha = "abc1234"; $0.liveAt = sNow; $0.liveState = "READY" }.neverDeployed, "never deployed: not once something is live")
check(!neverCase { $0.paused = true }.neverDeployed, "never deployed: not a paused project")
check(!neverCase { $0.headSha = nil; $0.headAt = nil }.neverDeployed, "never deployed: nothing to deploy without a commit")
check(!neverCase { $0.fetchError = "x" }.neverDeployed, "never deployed: not when the read failed")
check(!neverCase { $0.liveState = "BUILDING" }.neverDeployed, "never deployed: not while it builds")
// Background timeouts are short, foreground ones are not (ideas E17)
check(HTTP.timeout == 30 && HTTP.longestWait == 8, "timeouts: the foreground waits longer")
check(HTTP.$inBackground.withValue(true) { (HTTP.timeout, HTTP.longestWait) } == (10, 2), "timeouts: the background run waits less")
// Text colors keep 4.5:1 on white (ideas E45, E94)
for (name, c) in [("warning", Contrast.warning), ("error", Contrast.error), ("success", Contrast.success), ("active", Contrast.active)] {
    check(Contrast.ratio(c, Contrast.white) >= 4.5, "contrast: \(name) text reaches 4.5:1 on white")
}
check(abs(Contrast.ratio(Contrast.RGB(r: 0, g: 0, b: 0), Contrast.white) - 21) < 0.01, "contrast: black on white is 21:1")
check(Contrast.ratio(Contrast.RGB(r: 0.204, g: 0.78, b: 0.349), Contrast.white) < 4.5, "contrast: the system green is not enough (why the colors exist)")
// The health card reads every project at every redraw: the cache decodes UserDefaults once (ideas E19, E88)
HistoryCache.clear()
for i in 0..<40 { HistoryCache.save([DeployRecord(id: "d\(i)", state: "READY", at: sNow, finishedAt: sNow.addingTimeInterval(60))], for: "H/\(i)") }
let hcBefore = HistoryCache.decodeCount
let hcProjects = (0..<40).map { PhoneProject(provider: .vercel, id: "\($0)", name: "n\($0)") }
var hcAverage: (score: Int, projects: Int)?
for _ in 0..<5 { hcAverage = PhoneHealth.average(hcProjects, history: { HistoryCache.load("H/" + String($0.dropFirst("Vercel/".count))) }, now: sNow) }
check(HistoryCache.decodeCount == hcBefore, "history cache: no decode while the cache is warm")
check(HistoryCache.load("H/39") != nil && HistoryCache.load("H/0") != nil, "history cache: the 40 projects are all there")
_ = hcAverage
HistoryCache.clear()
// Auto-deploy off on Render: the same two values as `deploys render off|on` (ideas E69)
check(Render.autoDeployBody(on: false) as NSDictionary == ["autoDeployTrigger": "off"] as NSDictionary, "render: auto-deploy off sends autoDeployTrigger off")
check(Render.autoDeployBody(on: true) as NSDictionary == ["autoDeployTrigger": "commit"] as NSDictionary, "render: auto-deploy on sends autoDeployTrigger commit")
Stub.reset()
Stub.routes["/v1/services/srv-1"] = (200, [:], #"{"id":"srv-1","autoDeployTrigger":"off"}"#)
do {
    let r = Render(key: "k", session: Stub.session)
    try await r.setAutoDeploy(PhoneProject(provider: .render, id: "srv-1", name: "atlas"), on: false)
    let req = Stub.seen.last
    check(req?.httpMethod == "PATCH" && req?.url?.path == "/v1/services/srv-1", "render: setAutoDeploy PATCHes the service")
} catch { check(false, "render: setAutoDeploy failed: \(error)") }
// Error texts (ideas E81)
check(APIError(status: 403, message: "no scope").errorDescription?.contains("403") == true && APIError(status: 403, message: "no scope").errorDescription?.contains("no scope") == true, "error text: 403 names the status and the message")
check(APIError(status: 404, message: "gone").errorDescription?.contains("404") == true, "error text: 404")
check(APIError(status: 500, message: "").errorDescription?.contains("500") == true, "error text: 5xx")
check(APIError(status: 429, message: "").errorDescription?.isEmpty == false, "error text: 429 without a message still says something")
check(APIError(status: 403, message: "Try again after 14:05", rateLimited: true).errorDescription == "Try again after 14:05", "error text: a rate limit with its time shows the time")
check(!APIError(status: 403, message: "", rateLimited: true).isAuth && APIError(status: 403, message: "").isAuth && APIError(status: 401, message: "").isAuth, "error text: only a 403 without a limit is a key problem")
check(explain(URLError(.notConnectedToInternet)).contains("internet"), "explain: offline")
check(explain(URLError(.timedOut)).contains("No answer"), "explain: timeout")
check(explain(URLError(.cannotFindHost)).contains("cannot be reached"), "explain: host not found")
check(explain(URLError(.secureConnectionFailed)).contains("secure connection"), "explain: TLS")
check(explain(URLError(.cancelled)) == "Canceled.", "explain: canceled")
check(explain(NSError(domain: NSCocoaErrorDomain, code: 3840)).contains("not JSON"), "explain: an HTML answer instead of JSON")

// The rule for states (ideas E84)
check(!DeployRule.failed(latest: "canceled", building: false), "rule: canceled is neutral")
check(DeployRule.failed(latest: "build_failed", building: false) && DeployRule.failed(latest: "update_failed", building: false), "rule: Render failures count")
check(!DeployRule.building(live: "deactivated", latest: "deactivated"), "rule: a replaced Render deploy is not building")
check(DeployRule.building(live: nil, latest: "build_in_progress"), "rule: Render build_in_progress is building")

// The snapshot file is read across versions (ideas E86)
func fixture(_ name: String) -> URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures/" + name) }
let v1Snap = DeploySnapshot.read(fixture("snapshot-v1.json"))
check(v1Snap?.waitingPRs == 2 && v1Snap?.projects.count == 2 && v1Snap?.projects.first?.id == "Vercel/atlas" && v1Snap?.saving?.month == 60, "snapshot: a file of the first app still decodes")
check(v1Snap?.byPlatform == nil && v1Snap?.language == nil && v1Snap?.connected == nil, "snapshot: fields that came later are nil")
let futureSnap = DeploySnapshot.read(fixture("snapshot-future.json"))
check(futureSnap?.demo == true && futureSnap?.failed == 1 && futureSnap?.projects.first?.key == "Vercel/prj_1" && futureSnap?.language == "de", "snapshot: unknown fields are ignored, known ones kept")

// The demo data stands on its own (ideas E87)
let demoProjects = DemoData.projects()
check(!demoProjects.isEmpty && Set(demoProjects.map(\.key)).count == demoProjects.count, "demo: projects exist and their keys are unique")
check(demoProjects.contains { $0.group == .waiting } && demoProjects.contains { $0.group == .attention }, "demo: waiting and failing projects are shown")
// Sorting, the name list and the team id (ideas E7, E13, E60)
func named(_ n: String, _ id: String = "1") -> PhoneProject { PhoneProject(provider: .vercel, id: id, name: n) }
check(PhoneProject.nameOrder(named("app2"), named("app10")), "sort: app2 comes before app10")
check(PhoneProject.nameOrder(named("Ärger"), named("Zebra")) && PhoneProject.nameOrder(named("alpha"), named("Beta")), "sort: umlauts and case sort as a person expects")
check(PhoneProject.nameOrder(named("web", "a"), named("web", "b")) && !PhoneProject.nameOrder(named("web", "b"), named("web", "a")), "sort: the same name is ordered by key")
check(PhoneProject.nameList(["a", "b"]) == "a, b", "name list: a short list is shown whole")
check(PhoneProject.nameList((1...40).map { "p\($0)" }) == "p1, p2, p3, p4, p5 and 35 more", "name list: 40 projects become five and a count")
check(TokenShape.teamProblem("team_abc123") == nil && TokenShape.teamProblem("") == nil && TokenShape.teamProblem("my-team") != nil, "team id: a slug is refused, an id and nothing are fine")

// IDEEN-33 welle2: share the failure, lock grace, live today
let shared33 = FailureHint.shareText(project: "shop", platform: "Vercel", lines: (1...40).map { $0 == 20 ? "Error: heap out of memory" : "line \($0)" }, errorAt: 19, german: false)
check(shared33.hasPrefix("shop (Vercel)\nLikely cause: ") && shared33.contains("line 17") && !shared33.contains("line 16\n") && !shared33.contains("line 32"), "share: cause and the lines around the error")
let since33 = Date(timeIntervalSince1970: 1_700_000_000)
check(LockGrace.expired(since: since33, now: since33, minutes: 0) && !LockGrace.expired(since: since33, now: since33.addingTimeInterval(59), minutes: 1)
      && LockGrace.expired(since: since33, now: since33.addingTimeInterval(60), minutes: 1) && LockGrace.expired(since: since33, now: since33.addingTimeInterval(-5), minutes: 5), "lock grace: after the period, and when the clock went back")
var live33 = named("shop"); live33.liveAt = since33
check(Spoken.liveToday([live33], now: since33).contains("shop") && !Spoken.liveToday([live33], now: since33, hideNames: true).contains("shop")
      && !Spoken.liveToday([live33], now: since33.addingTimeInterval(3 * 86400)).contains("shop"), "live today: today only, names hidden behind the lock")

// Hide names: a stable stand-in per project, apart for different projects, never the real name.
let maskA = NameMask.alias("vercel/prj_1"), maskB = NameMask.alias("render/srv-2")
check(maskA == NameMask.alias("vercel/prj_1") && maskA != maskB && maskA.count == maskB.count, "hide names: one stand-in per key, the same every time")
UserDefaults.standard.set(true, forKey: "maskNames")
var masked = PhoneProject(provider: .vercel, id: "prj_1", name: "shop"); masked.domain = "shop.example.com"
check(masked.shownName != "shop" && !masked.shownName.contains("shop") && masked.shownDomain == nil, "hide names: name and domain are hidden")
UserDefaults.standard.removeObject(forKey: "maskNames")
check(masked.shownName == "shop" && masked.shownDomain == "shop.example.com", "hide names: off shows the real name")

// Why "Deploy" is off.
var off = PhoneProject(provider: .render, id: "srv-9", name: "shop"); off.deployable = true
check(off.deployBlocked(running: false, offline: false) == nil, "deploy: nothing in the way")
check(OfflineMissed.note([]) == nil && OfflineMissed.add(["a"], ["a", "b"]) == ["a", "b"], "offline missed: nothing is no hint, names once")
check(OfflineMissed.note(["a", "b", "c", "d", "e"])?.contains("a, b, c") == true && OfflineMissed.note(["a", "b", "c", "d", "e"])?.contains("2 more") == true, "offline missed: three names, then the rest counted")
check(off.deployBlocked(running: false, offline: true) != nil && off.deployBlocked(running: true, offline: false) != nil, "deploy: offline or already running is said")
off.deployable = false; off.paused = true
let pausedWhy = off.deployBlocked(running: false, offline: false)
off.paused = false; off.kind = "cron_job"
check(pausedWhy != nil && off.deployBlocked(running: false, offline: false) != pausedWhy, "deploy: paused and cron job have their own reason")

// Pinned projects: on and off again, kept as keys.
let pinStore = UserDefaults(suiteName: "deploycenter-tests-pins")!
pinStore.removePersistentDomain(forName: "deploycenter-tests-pins")
Pins.toggle("render/srv-9", pinStore); Pins.toggle("vercel/prj_1", pinStore)
check(Pins.all(pinStore) == ["render/srv-9", "vercel/prj_1"], "pins: kept")
Pins.toggle("render/srv-9", pinStore)
check(Pins.all(pinStore) == ["vercel/prj_1"], "pins: a second toggle unpins")
pinStore.removePersistentDomain(forName: "deploycenter-tests-pins")

// Search finds what is on screen; a service action does not read as a deploy.
var found = PhoneProject(provider: .vercel, id: "prj_9", name: "shop"); found.repo = "acme/shop"
check(found.matches(" SHOP ", masked: false) && found.matches("acme", masked: false) && !found.matches("zebra", masked: false), "search: name and repository")
check(found.matches(NameMask.alias(found.key), masked: true) && !found.matches("shop", masked: true) && !found.matches("acme", masked: true), "search with hidden names: the stand-in, not the hidden texts")
check(PhoneProject.runningText("service") == PhoneProject.stateWord("service") && PhoneProject.runningText("building").hasSuffix(PhoneProject.stateWord("building"))
      && PhoneProject.runningText("building") != PhoneProject.stateWord("building"), "running: a service action is no deploy")

// Quiet hours, queue alarm, summary, refresh plan, failure note and activity words (NoteRules.swift).
check(QuietHours.contains(23 * 60, from: 22 * 60, to: 7 * 60) && QuietHours.contains(60, from: 22 * 60, to: 7 * 60)
      && !QuietHours.contains(12 * 60, from: 22 * 60, to: 7 * 60) && !QuietHours.contains(60, from: 60, to: 60), "quiet hours: across midnight, empty window")
check(NoteChoice.wanted(id: "failed:a", key: "a", failuresOnly: false, muted: [], quiet: true)
      && !NoteChoice.wanted(id: "recovered:a", key: "a", failuresOnly: false, muted: [], quiet: true)
      && !NoteChoice.wanted(id: "queued:a", key: "a", failuresOnly: true, muted: []), "quiet hours let only red builds through")
let rules = UserDefaults(suiteName: "deploycenter-tests-rules")!
rules.removePersistentDomain(forName: "deploycenter-tests-rules")
let rulesT0 = Date(timeIntervalSince1970: 1_800_000_000)
FocusNotes.store(failuresOnly: true, now: rulesT0, rules)
check(FocusNotes.failuresOnly(now: rulesT0.addingTimeInterval(60), rules) && !FocusNotes.failuresOnly(now: rulesT0.addingTimeInterval(25 * 3600), rules), "focus: runs out after a day")
FocusNotes.store(failuresOnly: false, now: rulesT0, rules)
check(!FocusNotes.failuresOnly(now: rulesT0, rules), "focus: off again")
FocusNotes.store(failuresOnly: false, muteAll: true, now: rulesT0, rules)
check(FocusNotes.muteAll(now: rulesT0, rules) && !FocusNotes.muteAll(now: rulesT0.addingTimeInterval(25 * 3600), rules), "focus: mute all runs out after a day")
FocusNotes.store(failuresOnly: false, now: rulesT0, rules)
check(!FocusNotes.muteAll(now: rulesT0, rules), "focus: mute all off again")
FocusNotes.store(failuresOnly: false, pinnedOnly: true, now: rulesT0, rules)
check(FocusNotes.pinnedOnly(now: rulesT0, rules) && !FocusNotes.pinnedOnly(now: rulesT0.addingTimeInterval(25 * 3600), rules), "focus: pinned only runs out after a day")
FocusNotes.store(failuresOnly: false, now: rulesT0, rules)
check(!FocusNotes.pinnedOnly(now: rulesT0, rules), "focus: pinned only off again")
let held: (String, Bool) -> Bool = { FocusNotes.holds(key: $0, projects: ["a", "b"], pins: ["a"], pinnedOnly: $1) }
check(held("b", true) && !held("a", true) && !held("feed", true) && !held("b", false), "focus: pinned only holds the other projects, not the feed")

let cmp = [DeployRecord(id: "3", state: "ready", at: nil, sha: "ccc"), DeployRecord(id: "2", state: "ready", at: nil, sha: "bbb", current: true),
           DeployRecord(id: "1", state: "ready", at: nil, sha: "aaa")]
check(DeployCompare.withLive(cmp[2], in: cmp).map { $0.base + $0.head } == "aaabbb" && DeployCompare.withLive(cmp[0], in: cmp).map { $0.base + $0.head } == "bbbccc",
      "compare with live: the older commit is the base")
check(DeployCompare.withLive(cmp[1], in: cmp) == nil && DeployCompare.withLive(cmp[0], in: [cmp[0]]) == nil, "compare with live: nothing for the live one or without one")

let costFeed = PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","at":"2026-01-10T00:00:00Z","costs":{"currency":"USD","projects30":[{"name":"web","platform":"vercel","builds":3,"usd":1.2},{"name":"api","platform":"render","builds":1,"usd":null}]}}"#.utf8))!
let costNow = ISO8601DateFormatter().date(from: "2026-01-10T01:00:00Z")!
check(CostLogic.projectMonth(costFeed, platform: "vercel", name: "web", now: costNow)?.contains("3") == true, "project month cost: known project")
check(CostLogic.projectMonth(costFeed, platform: "render", name: "api", now: costNow) == nil && CostLogic.projectMonth(costFeed, platform: "render", name: "web", now: costNow) == nil
      && CostLogic.projectMonth(costFeed, platform: "vercel", name: "web", now: costNow.addingTimeInterval(48 * 3600)) == nil, "project month cost: no price, other host or old feed is unknown")

IncidentStore.noteRollback(project: "p", text: "To abc1234", at: rulesT0, rules)
check(IncidentStore.recentRollback(project: "p", now: rulesT0.addingTimeInterval(60), rules)?.text == "To abc1234"
      && IncidentStore.recentRollback(project: "p", now: rulesT0.addingTimeInterval(8 * 24 * 3600), rules) == nil
      && IncidentStore.recentRollback(project: "q", now: rulesT0, rules) == nil, "rollback: offered for a week, per project")
let pm = Incident.postmortemAfterRollback(name: "web", platform: "vercel", at: rulesT0, noted: "To abc1234")
check(pm.contains("To abc1234") && pm.contains("web") && !pm.contains("Duration") && !pm.contains("Dauer"), "rollback: the template, without a duration")
check(FailureBurst.record(1, now: rulesT0, rules) == 1 && FailureBurst.record(2, now: rulesT0.addingTimeInterval(200), rules) == 3
      && FailureBurst.record(1, now: rulesT0.addingTimeInterval(400), rules) == 3, "burst: failures of the last five minutes")
check(NoteDiagnosis.lines(allowed: false, banners: true, sound: true, lockScreen: true, summarized: false, timeSensitive: true).count == 1
      && NoteDiagnosis.lines(allowed: true, banners: true, sound: false, lockScreen: true, summarized: true, timeSensitive: true).count == 2, "note diagnosis")
check(QueueAlarm.stuck(state: "QUEUED", since: rulesT0, now: rulesT0.addingTimeInterval(1800)) && !QueueAlarm.stuck(state: "QUEUED", since: rulesT0, now: rulesT0.addingTimeInterval(1799))
      && !QueueAlarm.stuck(state: "BUILDING", since: rulesT0, now: rulesT0.addingTimeInterval(9000)), "queue alarm after 30 minutes")
check(QueueAlarm.take("dpl_1", rules) && !QueueAlarm.take("dpl_1", rules), "queue alarm once per deploy")
rules.removePersistentDomain(forName: "deploycenter-tests-rules")
check(MorningSummary.text(waiting: 0, failed: 0, asOf: "7:00") == nil && MorningSummary.text(waiting: 3, failed: 1, asOf: "7:00")?.contains("3") == true, "summary: nothing to tell, counts")
check(MorningSummary.text(waiting: 2, failed: 0, asOf: "7:00", closed: true).map { $0.components(separatedBy: ", ").count == 2 } == true
      && MorningSummary.text(waiting: 0, failed: 1, asOf: "7:00", closed: true).map { !$0.contains(",") } == true
      && MorningSummary.text(waiting: 0, failed: 0, asOf: "7:00", closed: true) == nil
      && MorningSummary.text(waiting: 2, failed: 0, asOf: "7:00", closed: nil) == MorningSummary.text(waiting: 2, failed: 0, asOf: "7:00"), "summary: deploys closed only when something waits")
check(NoteUrgency.timeSensitive(id: "failed:p", hasDomain: true, onCall: false, allowed: true)
      && NoteUrgency.timeSensitive(id: "failed:p", hasDomain: false, onCall: true, allowed: true)
      && !NoteUrgency.timeSensitive(id: "failed:p", hasDomain: false, onCall: false, allowed: true)
      && !NoteUrgency.timeSensitive(id: "failed:p", hasDomain: true, onCall: true, allowed: false)
      && !NoteUrgency.timeSensitive(id: "waiting:p", hasDomain: true, onCall: true, allowed: true)
      && !NoteUrgency.timeSensitive(id: nil, hasDomain: true, onCall: true, allowed: true), "time-sensitive: failed with a domain or on call, only where allowed")
check(["QUEUED", "created", "INITIALIZING"].allSatisfy { DeployStep.of($0) == 1 } && DeployStep.of("BUILDING") == 2 && DeployStep.of("build_in_progress") == 2
      && DeployStep.of("update_in_progress") == 3 && DeployStep.of("READY") == nil && DeployStep.of("ERROR") == nil && DeployStep.of("service") == nil, "deploy stage: queue, build, going live")
check(MorningSummary.next(after: rulesT0, minute: 8 * 60).map { $0 > rulesT0 && $0.timeIntervalSince(rulesT0) <= 25 * 3600 } == true, "summary: next 8 o'clock")
check(RefreshPlan.delay(hour: 12, building: true, sinceChange: nil) == nil && RefreshPlan.delay(hour: 12, building: false, sinceChange: 60) == 900
      && RefreshPlan.delay(hour: 12, building: false, sinceChange: 5 * 3600) == 1800 && RefreshPlan.delay(hour: 2, building: false, sinceChange: 0) == 3600, "refresh plan")
let causeLine = NoteCause.line(lines: ["a", "Error: Cannot find module x " + String(repeating: "y", count: 300)], errorAt: 1, german: false)
check(causeLine?.hasPrefix("Error: Cannot find module x") == true && causeLine?.contains("…\n") == true, "failure note: error line cut, then the cause")
check(NoteCause.line(lines: ["all fine"], errorAt: nil, german: false) == nil, "failure note: nothing to say")
check(ActivityWords.usual(nil) == "" && ActivityWords.usual(41).hasSuffix("40 s") && ActivityWords.usual(200).hasSuffix("3 min"), "usual build time")
do {
    let now = Date(), fresh = now.addingTimeInterval(-30), old = now.addingTimeInterval(-3600)
    check(!ActivitySweep.shouldEnd(key: "a", updated: old, following: ["a"], building: [], now: now), "sweep: a followed build stays")
    check(ActivitySweep.shouldEnd(key: "a", updated: fresh, following: [], building: [], now: now), "sweep: the host knows no build any more: ended")
    check(!ActivitySweep.shouldEnd(key: "a", updated: fresh, following: [], building: ["a"], now: now), "sweep: a build the host still reports and a fresh update stays")
    check(ActivitySweep.shouldEnd(key: "a", updated: old, following: [], building: ["a"], now: now), "sweep: nothing for an hour and nobody follows: ended")
    check(ActivitySweep.shouldEnd(key: nil, updated: old, following: [], building: [], now: now) && !ActivitySweep.shouldEnd(key: nil, updated: fresh, following: [], building: [], now: now), "sweep: Deploy all ends only when quiet")
}
check(ActivityWords.rolledBack(to: "abcdef1234").hasSuffix("abcdef1") && !ActivityWords.rolledBack(to: nil).hasSuffix(" "), "rolled back to the commit")
// Build log parts (IDEEN-73 49): Vercel and Render lines, each part once, up to the next one.
let vLog = ["Cloning github.com/example/app (branch main)", "Cloning completed: 412ms", "Running \"install\" command: `npm install`...",
            "added 812 packages", "Running \"npm run build\"", "> next build", "Deploying outputs...", "Done"]
check(LogSections.sections(vLog) == [.init(kind: .clone, start: 0, end: 2), .init(kind: .install, start: 2, end: 4),
                                      .init(kind: .build, start: 4, end: 6), .init(kind: .deploy, start: 6, end: 8)], "log parts: Vercel")
let rLog = ["==> Cloning from https://github.com/example/app", "==> Running build command 'npm ci; npm run build'...", "npm ERR! missing script: build",
            "==> Running build command 'npm run build'..."]
check(LogSections.sections(rLog) == [.init(kind: .clone, start: 0, end: 1), .init(kind: .build, start: 1, end: 4)], "log parts: Render, a part named once")
check(LogSections.sections(["npm ERR! missing script: build", "  error: cloning failed"]).isEmpty && LogSections.sections([]).isEmpty, "log parts: none without their lines")
check(LogSections.sections(DemoData.log(DemoData.projects()[0])).map(\.kind) == [.clone, .install, .build], "log parts: the demo log")
check(LogSections.folded(Array(0..<vLog.count), vLog, keep: nil) == [0, 1, 2, 4, 5, 6, 7] && LogSections.folded(Array(0..<vLog.count), vLog, keep: 3).count == vLog.count,
      "log parts: the install folds to its first line, the error line stays")
let slowCalls = [NetCall(at: t0, method: "GET", host: "api.render.com", path: "/", status: 200, ms: 7200, bytes: 0),
                 NetCall(at: t0, method: "GET", host: "api.vercel.com", path: "/", status: 200, ms: 900, bytes: 0)]
check(NetLog.slowest(slowCalls, since: t0)?.name == "Render" && NetLog.slowest(slowCalls, since: t0)?.seconds == 7
      && NetLog.slowest(slowCalls, since: t0.addingTimeInterval(1)) == nil, "slow host: the longest call of this pull, from five seconds on")
// The last outage of a history: failed, rolled back, green again.
func oRec(_ state: String, _ sec: Double) -> DeployRecord { DeployRecord(id: "o\(Int(sec))", state: state, at: t0.addingTimeInterval(sec)) }
let oRecs = [oRec("READY", 300), oRec("ERROR", 200), oRec("ERROR", 100), oRec("READY", 0)]
let oBack = [t0.addingTimeInterval(250)]
check(HistoryOutage.steps(oRecs, rollbacks: oBack)?.map(\.kind) == [.failed, .rollback, .green] && HistoryOutage.steps(oRecs, rollbacks: [])?.first?.at == t0.addingTimeInterval(100), "outage: a run of failures, the rollback and the green")
check(HistoryOutage.rolledBack(oRecs[2], in: oRecs, rollbacks: oBack) && !HistoryOutage.rolledBack(oRecs[2], in: oRecs, rollbacks: [t0.addingTimeInterval(400)]), "outage: rolled back only before the next good deploy")
check(HistoryOutage.steps([oRec("READY", 0)], rollbacks: oBack) == nil, "outage: none without a failure")
check(ActivityWords.batch(live: 3, failed: 0, total: 5).hasPrefix("3 ") && ActivityWords.batch(live: 3, failed: 0, total: 5).hasSuffix("5 live")
      && !ActivityWords.batch(live: 3, failed: 0, total: 5).contains(","), "deploy all: 3 of 5 live, no failures named")
check(ActivityWords.batch(live: 3, failed: 2, total: 5).contains("5 live, 2 "), "deploy all: the failures follow the count")
check(ActivityWords.startedWords(3, of: 5).hasPrefix("3 ") && ActivityWords.startedWords(3, of: 5).contains(" 5 "), "deploy all: 3 of 5 started")
// Siri: the freeze and who is on call, from the Mac's feed (IDEEN-73 146).
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var f = PhoneFeed(format: PhoneFeed.format, version: 1, at: ISO8601DateFormatter().string(from: now.addingTimeInterval(-600)))
    check(Spoken.feedNotes(f, now: now).isEmpty && Spoken.feedNotes(nil, now: now).isEmpty, "spoken feed: nothing to say")
    f.freeze = PhoneFeed.Freeze(closedNow: true, reason: "Release week"); f.oncall = PhoneFeed.OnCall(name: "Ada")
    let said = Spoken.feedNotes(f, now: now)
    check(said.hasPrefix(" ") && said.contains("Release week") && said.hasSuffix("Ada."), "spoken feed: the freeze with its reason, then who is on call")
    check(!Spoken.feedNotes(f, now: now, hideNames: true).contains("Ada") && Spoken.feedNotes(f, now: now, hideNames: true).contains("Release week"), "spoken feed: no name when names are hidden")
    f.freeze = PhoneFeed.Freeze(closedNow: true, reason: ""); f.oncall = nil
    check(!Spoken.feedNotes(f, now: now).contains(":"), "spoken feed: an empty reason is left out")
    f.freeze = PhoneFeed.Freeze(closedNow: false, reason: "Release week")
    check(Spoken.feedNotes(f, now: now).isEmpty, "spoken feed: an open window says nothing")
    f.freeze = PhoneFeed.Freeze(closedNow: true); f.at = ISO8601DateFormatter().string(from: now.addingTimeInterval(-2 * 86_400))
    check(Spoken.feedNotes(f, now: now).isEmpty, "spoken feed: a feed two days old says nothing")
    var o = PhoneFeed(format: PhoneFeed.format, version: 1, at: ISO8601DateFormatter().string(from: now.addingTimeInterval(-600)))
    o.readonly = PhoneFeed.ReadOnly(on: true, by: "file")
    check(Spoken.feedNotes(o, now: now) == " " + L("The Mac is in observer mode.", "Der Mac ist im Beobachter-Modus.")
          && FeedWords.lines(o, hideNames: false, now: now).contains { $0.symbol == "eye" && $0.tone == .warning }, "feed: observer mode on the Mac is said")
    o.readonly?.on = false
    check(Spoken.feedNotes(o, now: now).isEmpty && FeedWords.lines(o, hideNames: false, now: now).isEmpty, "feed: observer mode off says nothing")
    var g = PhoneFeed(format: PhoneFeed.format, version: 1, at: ISO8601DateFormatter().string(from: now.addingTimeInterval(-600)))
    g.oncall = PhoneFeed.OnCall(name: "team-web", until: "2027-01-18")
    check(FeedWords.lines(g, hideNames: false, now: now, locale: Locale(identifier: "en_US")).first?.text.hasPrefix("On call: team-web until ") == true,
          "feed words: who is on call and until when (IDEEN-74 1052)")
    check(FeedWords.onCallUntil("2027-02-30x", locale: Locale(identifier: "en_US")) == nil, "feed words: a bad day says no 'until'")
}
// Siri: "is it live?" and the rows of the card under an answer.
var up = PhoneProject(provider: .vercel, id: "prj_live", name: "harbor")
up.deployable = true; up.liveState = "READY"; up.latestState = "READY"; up.liveSha = "a"; up.headSha = "a"; up.liveAt = Date(timeIntervalSince1970: 1)
check(Spoken.isLive(up).live == true && Spoken.isLive(up).text.contains("harbor"), "is live: nothing newer waits")
check(!Spoken.isLive(up, hideNames: true).text.contains("harbor"), "is live: no name with hidden names")
var behind = up; behind.headSha = "b"; behind.compareStatus = "ahead"
check(Spoken.isLive(behind).live == false, "is live: newer changes wait")
var broken = up; broken.latestState = "ERROR"
check(Spoken.isLive(broken).live == false, "is live: a failed deploy")
var unread = up; unread.fetchError = "x"
check(Spoken.isLive(unread).live == nil, "is live: a read error is not a yes")
// A state that could not be read is never "everything is up to date" (a refused GitHub token, a rate limit, a host down).
check(SummaryCounts([up]).allGood != nil && SummaryCounts([unread]).allGood == nil && SummaryCounts([up], stale: [.render]).allGood == nil, "unread: no all-good line")
check(ListHeadline.line([unread]) == [unread].unreadNote() && ListHeadline.line([up], stale: [.render]) == [up].unreadNote([.render])
      && ListHeadline.line([up]) == L("Your project is up to date.", "Dein Projekt ist aktuell."), "unread: the headline says what is unknown")
check(Spoken.waiting([unread], at: nil) == [unread].unreadNote() && Spoken.waiting([behind, unread], at: nil).contains([unread].unreadNote()!), "unread: Siri does not say nothing waits")
var domains = DeploySnapshot.sample
domains.projects[1].hasDomain = true
check(domains.onlyWithDomain().projects.count == 1 && domains.onlyWithDomain().failed == 1 && domains.onlyWithDomain().waitingProjects == 0, "widgets: only projects with a domain, counted from those rows")
let cert = DeploySnapshot.TLSNote(days: 6, host: nil, at: t0)
check(cert.left(at: t0.addingTimeInterval(3600)) == 6 && cert.left(at: t0.addingTimeInterval(2 * 86400)) == 4, "widgets: days left count on")
check(!WidgetRefresh.isOld(.list, readAt: t0, now: t0.addingTimeInterval(29 * 60)) && WidgetRefresh.isOld(.list, readAt: t0, now: t0.addingTimeInterval(30 * 60))
      && !WidgetRefresh.isOld(.feed, readAt: t0, now: t0.addingTimeInterval(23 * 3600)), "widgets: when a number is old, by its source")
var lost = DeploySnapshot.sample
lost.failed = 0; lost.unread = ["Render"]; lost.projects.removeAll { $0.platform == "Render" }   // an unread host has no rows
check(lost.failures(stale: false) == .unknown && lost.filtered(platform: "Vercel", onlyFailed: true).failures(stale: false) == .none
      && lost.filtered(platform: "Render", onlyFailed: true).failures(stale: false) == .unknown, "widgets: an unread host is not \"nothing failed\"")
check(Spoken.cardRows([up, behind, broken]).map(\.group) == [.attention, .waiting], "card: failed first, live left out")
check(Spoken.cardRows([broken], hideNames: true).isEmpty, "card: no rows with hidden names")

// MARK: Sorting, last visit, notes, warnings, saved logs, pull requests, previews, build time

let listT = Date(timeIntervalSince1970: 1_800_000_000)
func row(_ name: String, live: Double, commits: Int) -> PhoneProject {
    var x = PhoneProject(provider: .vercel, id: name, name: name)
    x.liveAt = listT.addingTimeInterval(live); x.pendingCommits = commits
    return x
}
let three = [row("b", live: 10, commits: 1), row("a", live: -10, commits: 5), row("c", live: 20, commits: 0)]
check(ListSort.standard.sorted(three).map(\.name) == ["b", "a", "c"], "sort: default keeps the order")
check(ListSort.name.sorted(three).map(\.name) == ["a", "b", "c"] && ListSort.recent.sorted(three).map(\.name) == ["c", "b", "a"]
      && ListSort.waiting.sorted(three).map(\.name) == ["a", "b", "c"], "sort: name, last active, most waiting")
var redOne = row("d", live: 30, commits: 0); redOne.latestState = "ERROR"; redOne.latestAt = listT.addingTimeInterval(5)
let visit = SinceVisit.count(three + [redOne], since: listT)
check(visit.live == 2 && visit.failed == 1, "since last visit: new live and failed, a failed one is not live news")
check(SinceVisit.line(three, since: listT.addingTimeInterval(100)) == nil, "since last visit: nothing new, no line")
let noteStore = UserDefaults(suiteName: "deploycenter-tests-notes")!
ProjectNotes.set("not on Fridays", for: "k", noteStore)
check(ProjectNotes.get("k", noteStore) == "not on Fridays", "note saved")
ProjectNotes.set("  ", for: "k", noteStore)
check(ProjectNotes.get("k", noteStore) == "", "an empty note is removed")
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
func at(_ day: Int, _ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
check(DeployWarnings.window(now: at(18, 16), calendar: cal) != nil && DeployWarnings.window(now: at(18, 15), calendar: cal) == nil
      && DeployWarnings.window(now: at(19, 9), calendar: cal) != nil && DeployWarnings.window(now: at(16, 23), calendar: cal) == nil, "warning: Friday from 4 pm and the weekend")
check(DeployWarnings.risks(["Add migration for orders", "Update dependencies", "Read a new env var"]).count == 3, "risk hints from commit titles")
check(DeployWarnings.risks(["Fix a typo", "New header", "Tidy the environment page"]).isEmpty, "no risk hint for harmless titles")
do {
    var q = row("q", live: 0, commits: 24); q.pendingCommits = 24; q.pendingTitles = ["Add migration for orders"]
    check(DeployWarnings.migrationInBigQueue(q), "big queue: a migration among 24 commits is flagged")
    q.pendingCommits = 3; q.pendingPRs = 3
    check(!DeployWarnings.migrationInBigQueue(q), "big queue: a small queue is not")
    q.pendingPRs = 10
    check(DeployWarnings.migrationInBigQueue(q), "big queue: ten PRs count")
    q.pendingTitles = ["Fix a typo"]
    check(!DeployWarnings.migrationInBigQueue(q), "big queue: no migration, no flag")
}
var risky = row("m", live: 0, commits: 1); risky.pendingTitles = ["Run the migration"]
check(DeployWarnings.many([risky, three[0]], noteStore)?.hasSuffix(": m") == true && DeployWarnings.many([three[0]], noteStore) == nil, "deploy all: names the projects to look at")
LogCache.url = FileManager.default.temporaryDirectory.appendingPathComponent("dc-tests-\(UUID().uuidString).json")
LogCache.save(BuildLog(lines: ["Error: x"], errorAt: 0, full: String(repeating: "y", count: 30_000)), project: "k", deploy: "d1", now: listT)
check(LogCache.load("k", deploy: "d1")?.full.count == LogCache.longest && LogCache.load("k", deploy: nil)?.savedAt == listT, "saved log: shortened, with its time")
check(LogCache.load("k", deploy: "d2") == nil, "saved log: not for another deploy")
for i in 0..<12 { LogCache.save(BuildLog(lines: ["e"], errorAt: 0), project: "p\(i)", deploy: "d", now: listT.addingTimeInterval(Double(i + 1))) }
check(LogCache.load("k", deploy: nil) == nil && LogCache.load("p11", deploy: nil) != nil, "saved logs: only the newest few")
LogCache.clear()
check(LogCache.load("p11", deploy: nil) == nil, "saved logs: cleared")
var day = row("t", live: 0, commits: 0); day.liveAt = at(16, 9)
check(TodaySummary([day], now: at(16, 12), calendar: cal).liveToday == 1 && TodaySummary([day], now: at(17, 12), calendar: cal).liveToday == 0, "today card counts today only")

Stub.reset()
Stub.routes["/repos/o/r/pulls?state=open&per_page=50&base=main"] = (200, [:], #"[{"number":7,"title":"Header","user":{"login":"sam"},"html_url":"https://github.com/o/r/pull/7","head":{"sha":"abc"}},{"number":8,"title":"Odd link","html_url":"https://evil.example.com/x"}]"#)
Stub.routes["/repos/o/r/commits/abc/check-runs?per_page=100"] = (200, [:], #"{"check_runs":[{"status":"completed","conclusion":"success"},{"status":"completed","conclusion":"failure"}]}"#)
Stub.routes["/v6/deployments?projectId=prj_1&limit=60"] = (200, [:], #"{"deployments":[{"uid":"a","url":"x-1.example.app","state":"ERROR","meta":{"githubCommitRef":"feat","githubCommitSha":"0123456789abcdef"}},{"uid":"b","url":"x-2.example.app","meta":{"githubCommitRef":"feat"}},{"uid":"c","url":"x-3.example.app","target":"production"}]}"#)
Stub.routes["/v6/deployments?limit=100&since=0"] = (200, [:], #"{"deployments":[{"name":"harbor","buildingAt":1000,"ready":61000},{"name":"harbor","buildingAt":1000,"ready":61000,"state":"ERROR"},{"name":"atlas"}]}"#)
Stub.routes["/v6/deployments?limit=100&since=0&until=5000"] = (200, [:], #"{"deployments":[{"name":"harbor","buildingAt":1000,"ready":121000}]}"#)
do {
let pulls = (try? await GitHub(token: "t", session: Stub.session).openPulls(repo: "o/r", branch: "main")) ?? []
check(pulls.map(\.number) == [7, 8] && pulls.first?.checks == .failed && pulls.first?.url != nil && pulls.last?.url == nil, "pull requests: checks, only GitHub links")
// is:vulnerable: the open alerts are only counted; no right to read them is "not known", never "none".
Stub.routes["/repos/o/r/dependabot/alerts?state=open&severity=critical,high&per_page=100"] = (200, [:], #"[{"state":"open","security_vulnerability":{"severity":"high"}}]"#)
Stub.routes["/repos/o/locked/dependabot/alerts?state=open&severity=critical,high&per_page=100"] = (403, [:], #"{"message":"Resource not accessible"}"#)
let alertsRead = await GitHub(token: "t", session: Stub.session).alerts(repo: "o/r")
let alertsLocked = await GitHub(token: "t", session: Stub.session).alerts(repo: "o/locked")
let alertsNoToken = await GitHub(token: nil, session: Stub.session).alerts(repo: "o/r")
check(alertsRead?.high == 1 && alertsRead?.vulnerable == true, "alerts: counted")
check(alertsLocked == nil && alertsNoToken == nil, "alerts: not known without the right or a token")
runHeadlineAndAlertTests()
// Tags on the newest commit: annotated and verified, lightweight, none; without a token not known.
Stub.routes["/repos/o/r/tags?per_page=100"] = (200, [:], #"[{"name":"v2","commit":{"sha":"head"}},{"name":"v2-light","commit":{"sha":"head"}},{"name":"v1","commit":{"sha":"old"}}]"#)
Stub.routes["/repos/o/r/git/ref/tags/v2"] = (200, [:], #"{"object":{"type":"tag","sha":"t2"}}"#)
Stub.routes["/repos/o/r/git/ref/tags/v2-light"] = (200, [:], #"{"object":{"type":"commit","sha":"head"}}"#)
Stub.routes["/repos/o/r/git/tags/t2"] = (200, [:], #"{"verification":{"verified":true,"reason":"valid"}}"#)
let tagged = await GitHub(token: "t", session: Stub.session).tags(repo: "o/r", sha: "head")
check(tagged == .tags([.init(name: "v2", signature: .signed), .init(name: "v2-light", signature: .lightweight)]), "tags: signed and lightweight")
let untagged = await GitHub(token: "t", session: Stub.session).tags(repo: "o/r", sha: "other")
let tagsNoToken = await GitHub(token: nil, session: Stub.session).tags(repo: "o/r", sha: "head")
check(untagged == .noneOnCommit(partial: false) && tagsNoToken == nil, "tags: none on the commit; not known without a token")
check(SupplyChain.tagSignature(["verification": ["verified": false, "reason": "unsigned"]]) == .unsigned
      && SupplyChain.tagSignature(["verification": ["verified": false, "reason": "unknown_key"]]) == .unverified
      && SupplyChain.tagSignature(nil) == .unknown, "tags: what GitHub's verification means")
// Secret scanning: only a number, and it counts even where Dependabot cannot be read.
Stub.routes["/repos/o/locked/secret-scanning/alerts?state=open&hide_secret=true&per_page=100&page=1"] = (200, [:], #"[{"number":1}]"#)
let secretOnly = await GitHub(token: "t", session: Stub.session).alerts(repo: "o/locked")
check(secretOnly?.secrets == 1 && secretOnly?.vulnerable == true && secretOnly?.code == nil && alertsRead?.secrets == nil, "secret scanning: counted, else not known")
// Code scanning: every page counted; scanning not set up is "not known", never zero.
let codePage = "[" + Array(repeating: "{}", count: 100).joined(separator: ",") + "]"
Stub.routes["/repos/o/r/code-scanning/alerts?state=open&per_page=100&page=1"] = (200, [:], codePage)
Stub.routes["/repos/o/r/code-scanning/alerts?state=open&per_page=100&page=2"] = (200, [:], #"[{},{}]"#)
let codeRead = await GitHub(token: "t", session: Stub.session).alerts(repo: "o/r")
Stub.routes["/repos/o/r/code-scanning/alerts?state=open&per_page=100&page=2"] = (500, [:], "")
let codeHalf = await GitHub(token: "t", session: Stub.session).alerts(repo: "o/r")
check(codeRead?.code == 102 && codeHalf != nil && codeHalf?.code == nil && alertsRead?.code == nil, "code scanning: counted over the pages, else not known")
// Attestations: asked for the digests of the release files tagged at the live commit, checksum lists left out.
let digest = "sha256:" + String(repeating: "a", count: 64)
Stub.routes["/repos/o/r/tags?per_page=100"] = (200, [:], #"[{"name":"v1","commit":{"sha":"live"}},{"name":"v0","commit":{"sha":"old"}}]"#)
Stub.routes["/repos/o/r/releases/tags/v1"] = (200, [:], #"{"assets":[{"name":"app.zip","digest":"\#(digest)"},{"name":"checksums.txt","digest":"sha256:\#(String(repeating: "b", count: 64))"},{"name":"odd.zip","digest":"sha256:../x"}]}"#)
Stub.routes["/repos/o/r/attestations/\(digest)"] = (200, [:], #"{"attestations":[{"bundle":{}}]}"#)
let attestedYes = await GitHub(token: "t", session: Stub.session).attested(repo: "o/r", sha: "live")
Stub.routes["/repos/o/r/attestations/\(digest)"] = (404, [:], #"{"message":"Not Found"}"#)
let attestedNo = await GitHub(token: "t", session: Stub.session).attested(repo: "o/r", sha: "live")
Stub.routes["/repos/o/r/attestations/\(digest)"] = (403, [:], #"{"message":"Resource not accessible"}"#)
let attestedUnknown = await GitHub(token: "t", session: Stub.session).attested(repo: "o/r", sha: "live")
let attestedNoBuild = await GitHub(token: "t", session: Stub.session).attested(repo: "o/r", sha: "untagged")
let attestedNoToken = await GitHub(token: nil, session: Stub.session).attested(repo: "o/r", sha: "live")
check(attestedYes == .yes && attestedNo == .no && attestedUnknown == .unknown, "attestations: yes, no, not known")
check(attestedNoBuild == nil && attestedNoToken == nil, "attestations: nothing said without a release file or a token")
check(SupplyChain.combined([.yes, .unknown]) == .unknown && SupplyChain.combined([.yes, .no]) == .no, "attestations: yes only when every file is")
let pv = Vercel(token: "t", team: nil, session: Stub.session)
var px = PhoneProject(provider: .vercel, id: "prj_1", name: "alpha"); px.branch = "main"
let pre = try? await pv.previews(px)
check(pre?.map(\.id) == ["a"], "previews: newest per branch, never production")
check(pre?.first?.broken == true && pre?.first?.ready == false && pre?.first?.sha == "0123456", "previews: state and short commit")
// A custom environment keeps its own entry beside the branch's ordinary preview.
Stub.routes["/v6/deployments?projectId=prj_env&limit=60"] = (200, [:], #"{"deployments":[{"uid":"n","url":"y-1.example.app","meta":{"githubCommitRef":"feat"}},{"uid":"s","url":"y-2.example.app","customEnvironment":{"id":"env_1","slug":"staging"},"meta":{"githubCommitRef":"feat"}},{"uid":"o","url":"y-3.example.app","customEnvironment":{"id":"env_1","slug":"staging"},"meta":{"githubCommitRef":"feat"}}]}"#)
let preEnv = try? await pv.previews(PhoneProject(provider: .vercel, id: "prj_env", name: "beta"))
check(preEnv?.map(\.id) == ["n", "s"] && preEnv?.map(\.environment) == [nil, "staging"], "previews: custom environments told apart")
check(TeamDaily.environmentLine("staging", shown: "staging") == L("Environment staging (counts as staging)", "Umgebung staging (zählt als Staging)")
      && TeamDaily.environmentLine("demo", shown: "demo") == L("Environment demo", "Umgebung demo"), "previews: staging rules named")
let used = try? await pv.buildTime(since: Date(timeIntervalSince1970: 0))
check(used?.totalMinutes == 2 && used?.builds == 2 && used?.partial == false && used?.failed == 1, "build time from the deploys, failed ones counted apart")
let before = try? await pv.buildTime(since: Date(timeIntervalSince1970: 0), before: Date(timeIntervalSince1970: 5))
check(before?.totalMinutes == 2 && before?.builds == 1 && before?.failed == 0, "build time of last month ends before this one")
check(isCancellation(CancellationError()) && isCancellation(URLError(.cancelled)) && !isCancellation(URLError(.timedOut)), "a cancelled read is no error")
}


// Healthy projects in the snapshot: the count and the newest go-live round-trip, and an old snapshot has neither.
var healthy = DeploySnapshot.sample
healthy.upToDate = 12; healthy.liveAt = Date(timeIntervalSince1970: 1_800_000_000)
let healthyBack = try? DeploySnapshot.decoder.decode(DeploySnapshot.self, from: DeploySnapshot.encoder.encode(healthy))
check(healthyBack?.upToDate == 12 && healthyBack?.liveAt == healthy.liveAt, "upToDate and liveAt survive the snapshot file")
check(oldSnap?.upToDate == nil && oldSnap?.liveAt == nil, "an old snapshot has no healthy count")

// LogMask, randomly: made-up keys of every shape in random text; none may survive. Seeded, so a failure repeats.
// The keys are put together here, so no literal that looks like a real one stands in the repository.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
var dice = SplitMix64(state: 0xDEC0DE)
let alnum = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
func randomBody(_ n: Int) -> String { String((0..<n).map { _ in alnum.randomElement(using: &dice)! }) }
/// (prefix, length of the random part)
let keyShapes: [(String, Int)] = [("vcp_", 24), ("vci_", 24), ("vca_", 24), ("vcr_", 24), ("vck_", 24), ("rnd_", 28), ("github" + "_pat_", 40),
                                  ("gh" + "p_", 36), ("rk" + "_live_", 24), ("rk" + "_test_", 24), ("sk" + "_live_", 24), ("sk" + "-", 32), ("glpat" + "-", 20), ("npm" + "_", 36)]
let words = ["Deploying", "npm run build", "exit 1", "Cloning", "in 4s", "Umlaut ärger", "->", "{}", "200 OK", ""]
/// Ways a key sits in a line; each has a separator before it.
let frames: [(String, String)] = [("", ""), (" ", " "), ("key is ", "."), ("\"", "\""), ("'", "'"), ("=", ""), ("(", ")"), ("\t", ", next"), ("VALUE: ", ";"), ("https://example.com/?k=", "&x=1")]
var survivors: [String] = []
for _ in 0..<3000 {
    let (prefix, length) = keyShapes.randomElement(using: &dice)!
    let body = randomBody(length)
    let (open, close) = frames.randomElement(using: &dice)!
    let line = words.randomElement(using: &dice)! + " " + open + prefix + body + close + " " + words.randomElement(using: &dice)!
    let out = LogMask.mask([line])?.joined() ?? line
    if out.contains(body) { survivors.append(prefix) }
}
check(survivors.isEmpty, "log mask, random: no key survives (\(Set(survivors).sorted().joined(separator: ", ")))")

// Policy reasons as Siri says them (Spoken.locked).
do {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    // 2026-12-24 is a Thursday.
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "Z")! }
    let now = at("2026-12-24T10:00:00")
    func until(_ s: String) -> String { Spoken.until(at(s), now: now, calendar: cal) }
    check(until("2026-12-28T00:00:00") == L("until Monday", "bis Montag"), "spoken until: a weekday, no time at midnight")
    check(until("2026-12-25T08:00:00") == L("until tomorrow, 08:00", "bis morgen, 08:00 Uhr"), "spoken until: tomorrow with the time")
    check(until("2026-12-24T18:30:00") == L("until today, 18:30", "bis heute, 18:30 Uhr"), "spoken until: today")
    check(until("2027-01-12T00:00:00") == L("until January 12", "bis 12. Januar"), "spoken until: a date a week or more away")
    check(until("2030-01-01T00:00:00") == L("until further notice", "bis auf Weiteres"), "spoken until: years away")
    let frozen = Policy.Reason(code: "freeze.active", stage: "freeze", source: "team")
    let window = Policy.Reason(code: "window.closed", stage: "window", source: "team")
    let span = Freeze.Span(start: now, end: at("2026-12-28T00:00:00"), sources: [.team], reason: "Year end")
    func said(_ r: [Policy.Reason], _ f: Freeze.Span?, hide: Bool = false) -> String { Spoken.locked(r, freeze: f, now: now, calendar: cal, hideNames: hide) }
    check(said([frozen], span) == L(" Deploys are locked: Freeze until Monday (Year end).", " Deploys sind gesperrt: Freeze bis Montag (Year end)."), "spoken lock: freeze with its end")
    check(!said([frozen], span, hide: true).contains("Year end"), "spoken lock: no free text with hidden names")
    check(said([frozen], nil) == " " + L("Deploys are locked: \(frozen.text)", "Deploys sind gesperrt: \(frozen.text)"), "spoken lock: a freeze with no known end")
    check(said([window], span).contains(window.text) && !said([window], span).contains("Freeze"), "spoken lock: a freeze is named only when it refuses")
    let both = said([window, frozen], span)
    check(both.contains("Freeze") && !both.contains(window.text) && both.contains(L("1 more reason", "1 weiteren Grund")), "spoken lock: the freeze first, others counted")
    check(said([], span).isEmpty, "spoken lock: nothing refuses, nothing said")
}

// Guided start, keyboard filters, strict keys (SetupPlan.swift, Keychain.swift).
check(SetupStep.count == 4 && SetupStep.connect.next == .test && SetupStep.notifications.next == nil, "setup: four steps in order")
check(SetupStep.isDue(pending: true, hasAccount: true, demo: false, sheetOpen: false), "setup: due after the first connection")
check(!SetupStep.isDue(pending: false, hasAccount: true, demo: false, sheetOpen: false) && !SetupStep.isDue(pending: true, hasAccount: false, demo: false, sheetOpen: false)
      && !SetupStep.isDue(pending: true, hasAccount: true, demo: true, sheetOpen: false) && !SetupStep.isDue(pending: true, hasAccount: true, demo: false, sheetOpen: true),
      "setup: not for existing users, without account, in the demo or over a sheet")

// The MDM's hosts and teams before a key is saved.
do {
    var m = ManagedConfig()
    m.allowedProviders = ["vercel", "render"]; m.vercelTeamIds = ["team_a"]; m.renderOwnerIds = ["tea-a"]
    func saving(_ p: String, _ v: String, team: String = "") -> Int { SetupPolicy.refusals(saving: [(p, v)], vercelTeam: team, managed: m).count }
    check(saving("vercel", "made-up", team: "team_a") == 0 && saving("vercel", "made-up") == 0, "setup policy: a listed or no Vercel team is saved")
    check(saving("vercel", "made-up", team: "team_b") == 1, "setup policy: a Vercel team outside vercelTeamIds is refused")
    check(saving("github", "made-up") == 1 && saving("github", "  ") == 0, "setup policy: a host outside allowedProviders is refused, removing its key is not")
    check(SetupPolicy.refusals(provider: "render", team: "tea-b", managed: m).count == 1, "setup policy: a Render workspace outside renderOwnerIds is refused")
    check(SetupPolicy.refusals(saving: [("vercel", "x"), ("vercel", "team_b")], vercelTeam: "team_b", managed: m).count == 1, "setup policy: token and team give one reason")
    check(SetupPolicy.refusals(saving: [("github", "x")], vercelTeam: "", managed: ManagedConfig()).isEmpty, "setup policy: an unmanaged phone saves all")
    var web = PhoneProject(provider: .vercel, id: "prj_1", name: "web")
    web.owner = "team_a"
    var personal = web
    personal.owner = nil
    var api = PhoneProject(provider: .render, id: "srv_1", name: "api")
    api.owner = "tea-a"
    check(m.lists(web) && m.lists(api) && !m.lists(personal) && ManagedConfig().lists(personal), "policy rows: listed teams only")
    m.allowedProviders = ["vercel"]
    check(m.lists(web) && !m.lists(api), "policy rows: a host outside allowedProviders is not listed")
    check(!m.vercelTeamReadable("team_b") && !m.vercelTeamReadable(nil) && ManagedConfig().vercelTeamReadable(nil), "policy rows: no other team is read")
    check(!ManagedConfig.read(["renderOwnerIds": ["tea-b"]]).lists(api) && ManagedConfig.read(["renderOwnerIds": ""]).lists(api),
          "policy rows: Render workspaces; an empty list means all")
}

// Adding a further account.
do {
    let unmanaged = ManagedConfig(), at = Date(timeIntervalSince1970: 1_800_000_000)
    let have = [Account(provider: "vercel", id: "a1", label: "Client North")]
    var s = AccountSetup()
    let first = s.advance(existing: have, managed: unmanaged)
    check(!first && s.step == .provider, "account setup: no provider, no next step")
    s.choose("vercel")
    let toKey = s.advance(existing: have, managed: unmanaged), noKey = s.advance(existing: have, managed: unmanaged)
    check(toKey && !noKey && s.step == .key, "account setup: the key is asked for")
    s.keyChanged(given: true); s.setTeam(" team_a ")
    s.tested(projects: 3)
    let toRole = s.advance(existing: have, managed: unmanaged), noRole = s.advance(existing: have, managed: unmanaged)
    check(toRole && !noRole && s.projects == nil, "account setup: an early result is dropped, the role is checked first")
    s.checked(role: "MEMBER")
    let toTest = s.advance(existing: have, managed: unmanaged), noTest = s.advance(existing: have, managed: unmanaged)
    check(toTest && !noTest && s.step == .test, "account setup: a test fetch is needed")
    s.tested(projects: 3)
    let toLabel = s.advance(existing: have, managed: unmanaged), noLabel = s.advance(existing: have, managed: unmanaged)
    check(toLabel && !noLabel, "account setup: a label is needed")
    s.label = "client north"
    let twice = s.advance(existing: have, managed: unmanaged)
    check(!twice, "account setup: the label of another account is refused")
    s.label = " Client South "
    check(s.account(id: "b2", managed: unmanaged, now: at) == nil, "account setup: no account before the end")
    let done = s.advance(existing: have, managed: unmanaged)
    check(done && s.step == .done, "account setup: done")
    let a = s.account(id: "b2", managed: unmanaged, now: at)
    check(a?.label == "Client South" && a?.team == "team_a" && a?.role == "MEMBER" && a?.keySavedAt == at, "account setup: the account to save")
    var m = ManagedConfig(); m.vercelTeamIds = ["team_b"]
    check(s.account(id: "b2", managed: m, now: at) == nil, "account setup: the MDM is asked again before saving")
    s.keyChanged(given: true)
    check(s.step == .key && !s.roleChecked && s.projects == nil, "account setup: a new key forgets role and test")
    let refusedTeam = s.advance(existing: have, managed: m)
    check(!refusedTeam, "account setup: a team the MDM does not list stops the step")
    s.choose("github")
    check(!s.hasKey && s.team.isEmpty, "account setup: another provider starts the key anew")
    s.back()
    check(s.step == .provider, "account setup: back")
    let full = (0..<Accounts.maxCount).map { Account(provider: "vercel", id: "\($0)", label: "a\($0)") }
    let over = s.advance(existing: full, managed: unmanaged)
    check(!over, "account setup: the limit of accounts")
}

// The security self-test once after each app update.
do {
    func item(_ id: String, _ l: SecurityCheck.Light) -> SecurityCheck.Item { .init(id: id, light: l, title: id, detail: "") }
    let first = SecurityCheck.selfTest([item("lock", .green), item("os", .yellow)], version: "1 (1)", last: nil)
    check(first?.worse.isEmpty == true && first?.keep.lights == ["lock": 0, "os": 1], "self-test: the first look only keeps the lights")
    check(SecurityCheck.selfTest([item("lock", .red)], version: "1 (1)", last: first?.keep) == nil, "self-test: once per version")
    let next = SecurityCheck.selfTest([item("lock", .yellow), item("os", .green), item("new", .red)], version: "1 (2)", last: first?.keep)
    check(next?.worse.map(\.id) == ["lock"] && next?.keep.version == "1 (2)", "self-test: only what got worse; better and new checks are no note")
    check(SecurityCheck.worseText(next?.worse ?? []).contains("lock"), "self-test: the note names it")
}
check(ListShortcut.allCases.map(\.rawValue) == [1, 2, 3, 4, 5, 6] && ListShortcut(rawValue: 4) == .failed && ListShortcut(rawValue: 6) == .render, "keyboard: ⌘1 to ⌘6")
check(Screenshots.running(["app", "-settings"]) && !Screenshots.running(["app"]), "demo tour: not in screenshot runs")
check(Keychain.protection(strict: false) == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      && Keychain.protection(strict: true) == kSecAttrAccessibleWhenUnlockedThisDeviceOnly, "keychain: strict is for the unlocked device only")

// Settings file (SettingsFile.swift).
do {
    let suite = "ios-tests-settings-\(UUID().uuidString)", other = suite + "-b"
    let a = UserDefaults(suiteName: suite)!, b = UserDefaults(suiteName: other)!
    defer { a.removePersistentDomain(forName: suite); b.removePersistentDomain(forName: other) }
    Pins.toggle("vercel:demo-site", a); ProjectNotes.set("not on Fridays", for: "vercel:demo-site", a)
    a.set(true, forKey: QuietHours.onKey); a.set(60, forKey: QuietHours.fromKey); a.set("name", forKey: ListSort.defaultsKey)
    a.set("made-up-token", forKey: "githubToken"); a.set(false, forKey: "lockOnOpen"); a.set(false, forKey: "noSpotlight")
    a.set(true, forKey: AuditLog.titlesKey); a.set(90, forKey: AuditRotation.daysKey)
    let data = try! SettingsFile.current(a).data()
    let text = String(decoding: data, as: UTF8.self)
    check(!text.lowercased().contains("audit"), "settings file: never the audit log or its settings (IDEEN-74 268)")
    check(!text.contains("made-up-token") && !text.contains("lockOnOpen"), "settings file: only the listed fields")
    b.set(true, forKey: "lockOnOpen"); b.set(true, forKey: "noSpotlight")
    try! SettingsFile.read(data).apply(b)
    check(Pins.all(b) == ["vercel:demo-site"] && ProjectNotes.get("vercel:demo-site", b) == "not on Fridays"
          && b.bool(forKey: QuietHours.onKey) && b.integer(forKey: QuietHours.fromKey) == 60 && b.string(forKey: ListSort.defaultsKey) == "name",
          "settings file: round trip")
    check(b.bool(forKey: "lockOnOpen") && b.bool(forKey: "noSpotlight"), "settings file: no protection is switched off")
    // Notes keep their formatting through export and import (J774): line breaks, lists, emphasis, umlauts.
    let rich = "**Freitag:** nie\n- Schritt 1\n\t- Unterpunkt äöü"
    ProjectNotes.set(rich, for: "render:demo-api", a)
    try! SettingsFile.read(SettingsFile.current(a).data()).apply(b)
    check(ProjectNotes.get("render:demo-api", b) == rich, "settings file: notes keep their formatting")
    func problem(_ json: String) -> SettingsFile.Problem? {
        do { _ = try SettingsFile.read(Data(json.utf8)); return nil } catch { return error as? SettingsFile.Problem }
    }
    let head = #"{"format":"deploy-center-ios-settings","version":1"#
    check(problem(head + "}") == nil && problem(head + #","githubToken":"x","lockOnOpen":false}"#) == nil, "settings file: unknown fields are ignored")
    check(problem("[1]") == .notOurs && problem(#"{"format":"else","version":1}"#) == .notOurs, "settings file: a foreign file")
    check(problem(#"{"format":"deploy-center-ios-settings","version":2}"#) == .newer, "settings file: a newer version")
    check([#","quietOn":1}"#, #","quietFrom":1440}"#, #","listSort":"size"}"#, #","pins":[""]}"#, #","pins":[2]}"#,
           #","projectNotes":{"a":""# + String(repeating: "x", count: 301) + #""}}"#].allSatisfy { problem(head + $0) == .invalid },
          "settings file: wrong types and values are refused")
    check(problem(String(repeating: " ", count: SettingsFile.maxBytes + 1)) == .tooBig, "settings file: too big")
}

check(UndoWindow.steps(5) == 20 && UndoWindow.steps(0) == 0 && UndoWindow.steps(-3) == 0 && UndoWindow.choices.contains(0), "undo window: steps and off by default")
do {
    func proj(_ id: String, _ prov: ProviderKind = .vercel, repo: String? = nil, state: String? = nil, pending: Int? = nil, oldest: Date? = nil, live: Date? = nil) -> PhoneProject {
        var p = PhoneProject(provider: prov, id: id, name: id)
        p.repo = repo; p.latestState = state; p.pendingCommits = pending; p.oldestPendingAt = oldest; p.liveAt = live
        return p
    }
    let q = ListSearch("is:failed platform:render repo:Acme/web shop http:")
    check(q.states == ["failed"] && q.platforms == ["render"] && q.repos == ["Acme/web"] && q.words == ["shop", "http:"], "query: terms and words")
    check(ListSearch("is:bogus platform:x").words == ["is:bogus", "platform:x"], "query: unknown values stay words")
    check(ListSearch("  ").isEmpty, "query: blank is empty")
    let a = proj("alpha", .render, repo: "acme/web")
    check(ListSearch("platform:render repo:web alp").matches(a, pinned: false, masked: false), "query: matches")
    check(!ListSearch("platform:vercel").matches(a, pinned: false, masked: false), "query: platform differs")
    check(!ListSearch("repo:web").matches(a, pinned: false, masked: true), "query: repo hidden when names are hidden")
    check(ListSearch("is:pinned").matches(a, pinned: true, masked: false) && !ListSearch("is:pinned").matches(a, pinned: false, masked: false), "query: pinned")
    check(ListSearch.suggestions(for: "foo is:fa") == ["is:failed"] && ListSearch.suggestions(for: "").isEmpty, "query: suggestions")
    let after = ListSearch.suggestions(for: "is:failed ")
    check(after.contains("repo:") && after.contains("is:waiting") && !after.contains("is:failed"), "query: after a space every unused term")
    check(ListSearch.completing("foo is:fa", with: "is:failed") == "foo is:failed " && ListSearch.completing("re", with: "repo:") == "repo:", "query: completing")
    let now = Date()
    let old = proj("old", oldest: now.addingTimeInterval(-9000)), new = proj("new", oldest: now.addingTimeInterval(-60)), none = proj("calm", live: now)
    check(ListSort.oldest.sorted([none, new, old]).map(\.id) == ["old", "new", "calm"], "sort: oldest change first")
    let d1 = proj("d1", live: now.addingTimeInterval(-500)), d2 = proj("d2", live: now)
    check(ListSort.deployed.sorted([d1, d2, proj("never")]).map(\.id) == ["d2", "d1", "never"], "sort: last deployed")
    check(ListHeadline.line([]) == L("No projects yet.", "Noch keine Projekte."), "headline: no false all-clear without projects")
    check(ListSort.allCases.count == 7, "sort: seven orders")
    let d0 = Date(timeIntervalSince1970: 1_000_000)
    func r(_ id: String, _ st: String, _ at: Double, _ dur: Double, title: String? = nil) -> DeployRecord {
        DeployRecord(id: id, state: st, at: d0.addingTimeInterval(at), finishedAt: d0.addingTimeInterval(at + dur), sha: "abc", title: title)
    }
    check(RiskHint.hints(titles: ["Add migration for users", "Revert x"], pending: 3) == [.migration, .revert], "risk: migration and revert")
    check(RiskHint.hints(titles: ["fix"], pending: 25) == [.bigQueue], "risk: big queue by the count")
    check(RiskHint.hints(titles: ["fix typo"], pending: 1).isEmpty, "risk: nothing to say")
    check(BuildCompare.of(r("a", "READY", 0, 150), typical: 100) == .slower(50), "compare: slower")
    check(BuildCompare.of(r("a", "READY", 0, 50), typical: 100) == .faster(50), "compare: faster")
    check(BuildCompare.of(r("a", "READY", 0, 105), typical: 100) == .usual, "compare: usual")
    check(BuildCompare.of(r("a", "READY", 0, 105), typical: nil) == nil, "compare: no typical time")
    let rs = [r("1", "READY", 0, 60), r("2", "ERROR", 3600, 30), r("3", "READY", 7200, 70), r("4", "CANCELED", 9000, 5)]
    check(HistoryFilter.failed.apply(rs).map(\.id) == ["2"], "filter: failed excludes canceled")
    check(HistoryFilter.live.apply(rs).map(\.id) == ["1", "3"], "filter: live")
    check(HistoryFilter.all.apply(rs, since: d0.addingTimeInterval(3000)).count == 3, "filter: since")
    let csv = HistoryFilter.csv([r("1", "READY", 0, 60, title: "=cmd, \"x\"\nnext")])
    check(csv.hasPrefix("id,state,started,finished,seconds,commit,title\n1,READY,"), "csv: header and row")
    check(csv.contains(",60,abc,\"'=cmd, \"\"x\"\" next\""), "csv: quoting and formula guard")
    let st = DeployStats.from(rs)
    check(st.deploys == 4 && st.failureRate == 1.0 / 3.0, "stats: count and failure rate")
    check(st.recovery == 3600 + 70, "stats: recovery from the failure to the next live finish")
    check(DeployStats.from([]).perWeek == nil && DeployStats.from([]).failureRate == nil, "stats: empty history")
    check(DeployStats.duration(45) == "45 s" && DeployStats.duration(600) == "10 min", "stats: duration text")
}

// MARK: Note inbox, evening summary, stale waiting
do {
    var box = NoteInbox()
    box.add(noteId: "failed:vercel/a", text: "a failed", project: "vercel/a", at: rulesT0)
    box.add(noteId: "live:vercel/b", text: "b live", project: "vercel/b", at: rulesT0.addingTimeInterval(60))
    check(box.entries.first?.kind == "live" && box.unread == 2, "inbox: newest first, unread")
    box.markRead(box.entries[0].id)
    check(box.unread == 1, "inbox: mark one read")
    box.markAllRead(); check(box.unread == 0, "inbox: mark all read")
    for i in 0..<150 { box.add(noteId: "failed:x", text: "n\(i)", project: nil, at: rulesT0.addingTimeInterval(Double(i))) }
    check(box.entries.count == NoteInbox.limit && box.entries[0].text == "n149", "inbox: capped, newest kept")
    let ibox = UserDefaults(suiteName: "deploycenter-tests-inbox")!; ibox.removePersistentDomain(forName: "deploycenter-tests-inbox")
    box.save(ibox); check(NoteInbox.load(ibox) == box, "inbox: round trip")
    ibox.set(Data("not json".utf8), forKey: NoteInbox.defaultsKey)
    check(NoteInbox.load(ibox).entries.isEmpty, "inbox: damaged value is dropped")
    check(["failed", "live", "recovered", "waiting", "queued", "x"].map { k in NoteInbox.Shown.allCases.filter { $0.holds(k) }.count } == [2, 2, 2, 2, 2, 1],
          "inbox: each kind shows under All and its own filter, an unknown kind under All only")
    check(EveningSummary.text(live: 0, waiting: 0, failed: 0, asOf: "18:00") == nil
          && EveningSummary.text(live: 2, waiting: 1, failed: 0, asOf: "18:00")?.contains("2") == true, "evening: nothing to tell, counts")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    check(EveningSummary.liveToday([rulesT0, rulesT0.addingTimeInterval(-86400 * 2), nil], now: rulesT0, calendar: cal) == 1, "evening: live today")
    check(StaleWaiting.stale(oldestPendingAt: rulesT0, now: rulesT0.addingTimeInterval(86400)) && !StaleWaiting.stale(oldestPendingAt: rulesT0, now: rulesT0.addingTimeInterval(86399))
          && !StaleWaiting.stale(oldestPendingAt: nil), "stale: after 24 h")
    let sw = UserDefaults(suiteName: "deploycenter-tests-stale")!; sw.removePersistentDomain(forName: "deploycenter-tests-stale")
    check(StaleWaiting.take("v/a", now: rulesT0, calendar: cal, sw) && !StaleWaiting.take("v/a", now: rulesT0, calendar: cal, sw)
          && StaleWaiting.take("v/a", now: rulesT0.addingTimeInterval(86400), calendar: cal, sw), "stale: once per project and day")
}

do {
    let m = fWithSplit.matching("B"); let all = fWithSplit.matching("  ")
    check(all.projects.count == fWithSplit.projects.count && fWithSplit.matching(nil).projects.count == fWithSplit.projects.count, "matching: empty text keeps all")
    check(m.projects.map(\.name) == ["b"] && m.waitingProjects == 1 && m.waitingPRs == 2 && m.building == 0 && m.failed == 0, "matching: rows by name and their numbers")
    let cm = UserDefaults(suiteName: "deploycenter-tests-cause")!; cm.removePersistentDomain(forName: "deploycenter-tests-cause")
    CauseMemo.set("v/a", "npm install failed", now: rulesT0, cm)
    check(CauseMemo.get("v/a", now: rulesT0.addingTimeInterval(3600), cm) == "npm install failed" && CauseMemo.get("v/a", now: rulesT0.addingTimeInterval(90000), cm) == nil
          && CauseMemo.get("v/b", now: rulesT0, cm) == nil, "cause memo: kept a day")
    check(Spoken.cause(nil, hideNames: false).isEmpty && Spoken.cause("x", hideNames: true).isEmpty && Spoken.cause("x", hideNames: false).contains("x"), "spoken cause")
}

// MARK: Insights
do {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; cal.firstWeekday = 2
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
    check(HealthGrade.letter(95) == "A" && HealthGrade.letter(80) == "B" && HealthGrade.letter(79) == "C" && HealthGrade.letter(60) == "D" && HealthGrade.letter(50) == "E" && HealthGrade.letter(10) == "F", "grade: A to F")
    let tue = d(2026, 12, 15), fri = d(2026, 12, 18, 16), sat = d(2026, 12, 19)
    check(DayLight.verdict(failed: 0, building: 0, now: tue, calendar: cal).light == .green, "light: green on a quiet Tuesday")
    check(DayLight.verdict(failed: 0, building: 1, now: tue, calendar: cal).light == .yellow, "light: yellow while a build runs")
    check(DayLight.verdict(failed: 0, building: 0, bigQueue: 2, now: tue, calendar: cal).reasons == [.bigQueue(2)], "light: a migration in a big queue")
    check(DayLight.verdict(failed: 0, building: 0, now: fri, calendar: cal).reasons == [.lateWeek] && DayLight.verdict(failed: 0, building: 0, now: d(2026, 12, 18, 10), calendar: cal).light == .green, "light: Friday afternoon")
    check(DayLight.verdict(failed: 0, building: 0, now: sat, calendar: cal).reasons == [.weekend], "light: weekend")
    check(DayLight.verdict(failed: 2, building: 1, now: tue, calendar: cal).light == .red, "light: red when something failed")
    let iced = DayLight.verdict(failed: 0, building: 0, frozen: true, now: tue, calendar: cal)
    check(iced.light == .red && iced.reasons == [.frozen], "light: red during a freeze")
    let empty = DayLight.verdict(failed: 0, building: 0, loaded: false, now: tue, calendar: cal)
    check(empty.light == .unknown && empty.reasons == [.notLoaded], "light: no yes without a loaded list")
    let recs = [DeployRecord(id: "1", state: "READY", at: d(2026, 12, 1)), DeployRecord(id: "2", state: "ERROR", at: d(2026, 12, 1, 13)),
                DeployRecord(id: "3", state: "READY", at: d(2026, 12, 3)), DeployRecord(id: "3", state: "READY", at: d(2026, 12, 3)),
                DeployRecord(id: "4", state: "READY", at: d(2026, 11, 30)), DeployRecord(id: "5", state: "READY", at: d(2026, 12, 4)),
                DeployRecord(id: "6", state: "BUILDING", at: d(2026, 12, 5))]
    let m = DeployCalendar.month(of: d(2026, 12, 10), records: recs, calendar: cal)
    check(m.cells.count == 31 && m.leading == 1 && m.cells[0].good == 1 && m.cells[0].failed == 1 && m.cells[2].good == 1 && m.total == 4, "calendar: December 2026 (starts on Tuesday)")
    let s = Review.stats(recs, year: 2026, calendar: cal)
    check(s.deploys == 4 && s.failures == 1 && s.busiest == cal.startOfDay(for: d(2026, 12, 1)) && s.cleanStreak == 2, "review: counts, busiest day, clean streak")
    check(Review.stats([], year: 2026, calendar: cal) == Review.Stats(deploys: 0, failures: 0, busiest: nil, busiestWeekday: nil, cleanStreak: 0), "review: empty")
    check(HandoverNote.text(failed: [], waiting: [], building: [], asOf: "9:00").contains("Nothing") && HandoverNote.text(failed: ["a"], waiting: ["b", "c"], building: [], asOf: "9:00").contains("b, c"), "handover note")
    check(TipOfDay.index(count: 5, now: d(2026, 12, 15), calendar: cal) != TipOfDay.index(count: 5, now: d(2026, 12, 16), calendar: cal) && TipOfDay.index(count: 0) == 0, "tip of the day turns daily")
    let wn = UserDefaults(suiteName: "deploycenter-tests-whatsnew")!; wn.removePersistentDomain(forName: "deploycenter-tests-whatsnew")
    check(WhatsNew.unseen(current: "1.2", wn), "whats new: unseen at first"); WhatsNew.markSeen("1.2", wn)
    check(!WhatsNew.unseen(current: "1.2", wn) && WhatsNew.unseen(current: "1.3", wn), "whats new: once per version")
}

check(StartTimer.verdict(0.25) == "list after 250 ms" && StartTimer.verdict(0.5).hasSuffix("(over 400 ms)"), "start timer: verdict against the 400 ms target")

do {
    func w(_ id: String, repo: String, titles: [String]) -> PhoneProject {
        var p = PhoneProject(provider: .vercel, id: id, name: id)
        p.repo = repo; p.branch = "main"; p.deployable = true; p.pendingCommits = titles.count; p.pendingTitles = titles; p.headSha = "b"; p.liveSha = "a"; p.liveState = "READY"; p.latestState = "READY"
        return p
    }
    let rows = [w("a", repo: "x/y", titles: ["one"]), w("b", repo: "x/y", titles: ["one"]), w("c", repo: "x/z", titles: ["one"]), w("d", repo: "x/y", titles: ["two"])]
    check(rows[0].changed, "same changes: fixture waits")
    check(SameChanges.repeated(rows) == ["Vercel/b"], "same changes: only the repeat of the same repository")
    var nogit = PhoneProject(provider: .vercel, id: "n", name: "n"); nogit.liveState = "READY"
    check(nogit.noGitSource && !w("g", repo: "x/y", titles: []).noGitSource, "no Git source")
    check(RowDensity.allCases.count == 2, "row density")
    var w = PhoneProject(provider: .vercel, id: "p", name: "n")
    w.liveSha = "a"; w.headSha = "b"; w.deployable = true
    check(w.whyNotLive?.contains("Auto-deploy is off") == true || w.whyNotLive?.contains("Auto-Deploy ist aus") == true, "why not live: auto-deploy off")
    w.autoDeploy = true
    check(w.whyNotLive != nil, "why not live: auto-deploy on but not built")
    w.liveSha = "b"
    check(w.whyNotLive == nil, "why not live: nothing to explain when up to date")
    check(DeployPlan.usualTime(nil) == nil, "plan: no usual time without history")
}
do {
    let v = EnvName.vercel(["envs": [["key": "B", "value": "SECRET", "target": ["production", "preview"], "updatedAt": 1_700_000_000_000], ["key": "A", "target": ["production"]]]])
    check(v.map(\.name) == ["A", "B"] && v[1].targets == ["preview", "production"] && v[1].changed != nil, "env names: vercel keys, targets, time")
    check(EnvName.differences(v).productionOnly == ["A"] && EnvName.differences(v).previewOnly.isEmpty, "env names: production-only")
    check(EnvName.render([["envVar": ["key": "K", "value": "v"]], ["cursor": "x"]]).map(\.name) == ["K"], "env names: render keys")
    check(!String(describing: v).contains("SECRET"), "env names: a value never lands in the result")
}

// MARK: Many projects, unknown states (G108, G113)
do {
    let odd = ["", "WEIRD_STATE", "ready", "Building", "created", "ERROR", "x\u{0}y", "canceled"]
    let many = (0..<200).map { i -> PhoneProject in
        var p = PhoneProject(provider: i % 2 == 0 ? .vercel : .render, id: "id\(i)", name: "Project-\(i)")
        p.liveState = odd[i % odd.count]; p.latestState = odd[(i + 3) % odd.count]; p.deployable = true
        return p
    }
    let t = Date()
    let groups = many.map(\.group), hits = many.filter { $0.matches("project-1") }
    check(groups.count == 200 && hits.count == 111 && Date().timeIntervalSince(t) < 0.5, "200 projects with odd states: grouped and searched fast, no crash")
    check(Set(many.map(\.key)).count == 200, "200 projects: keys are unique")
}

do {
    let f = Diagnostics.Facts(version: "1.2", build: "7", system: "iOS 27", language: "de", projects: 12, failed: 2, waiting: 3, histories: 4, pins: 1, hidden: 0,
                              listAt: Date().addingTimeInterval(-600), offline: true, demo: false, vercelKey: true, renderKey: false, githubKey: true,
                              errors: ["secret-project: 401"], cacheBytes: 1_500_000)
    let r = Diagnostics.report(f)
    check(r.contains("12 (waiting 3, failed 2)") && r.contains("10 min ago") && r.contains("offline") && r.contains("1.4 MB"), "diagnostics: facts")
    check(!r.contains("secret-project") && r.contains("Errors: 1"), "diagnostics: no error text")
    check(Diagnostics.size(500) == "500 B" && Diagnostics.size(2048) == "2 KB", "diagnostics: sizes")
    check(Diagnostics.unknownNames(["requireAppLok", "bad key!", String(repeating: "a", count: 41)]) == ["requireAppLok"], "diagnostics: unknown MDM key names, cleaned")
    var fm = f; fm.managed = true; fm.managedProblems = 2; fm.managedUnknown = ["requireAppLok"]; fm.policyCodes = ["DC-P003"]
    check(Diagnostics.report(fm).contains("Managed: yes · 2 wrong values · unknown keys: requireAppLok · policy: DC-P003") && !r.contains("Managed:"),
          "diagnostics: the managed line, only when managed")
    check(Diagnostics.bytes(of: [URL(fileURLWithPath: "/nonexistent-x")]) == 0, "diagnostics: missing file")
    let rows = [AuditLog.Row(at: "2026-01-02T10:00:00Z", event: "teamfile.loaded", result: "", platform: "GitHub", name: "secret-project", by: "", detail: "",
                             teamFile: "3f2a9c1d4e5b6a7f8899"),
                AuditLog.Row(at: "2026-01-03T10:00:00Z", event: AuditLog.Event.refused.rawValue, result: "", platform: "Vercel", name: "secret-project", by: "", detail: "")]
    check(Diagnostics.auditLines(rows) == ["Audit log: 2 entries, newest 2026-01-03", "Policy: 1 refused in the log, team file 3f2a9c1d4e5b"],
          "diagnostics: audit and team file in one line each, no name")
    check(Diagnostics.auditLines([]) == ["Audit log: 0 entries, newest none", "Policy: 0 refused in the log, team file not seen"], "diagnostics: an empty log")
}

runListTests()
runTeamRuleTests(fixtures: fixture("").path)
runManagedConfigTests()
runManagedMoreTests(fixtures: fixture("").path)
runManagedPolicyEngineTests()
runHardeningTests()
runAuditLogTests()
runAuditPrivacyTests()
runAuditEventTests()
runAuditExtrasTests()
runAuditChainTests(fixtures: fixture("").path)
runIncidentTests(fixtures: fixture("").path)
runTeamLinksTests(fixtures: fixture("").path)
runTenantsTests()
runApprovalRulesTests(fixtures: fixture("").path)
runAuditRotationTests()
runProviderAuditTests()
runTenantAccountsTests()
runDistributionTests()
runWhatsNewSecurityTests()
runChatFormatTests()
runTicketLinksTests()
runStatusExportTests(fixtures: fixture("").path)
runChangeClassTests(fixtures: fixture("").path)
runAccessReviewTests()
runKeyPolicyTests()
runChangeWindowTests()
runChangeLogTests()
runReportTests(fixtures: fixture("").path)
do {
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    let lines = ReportData.deploys(project: "shop-web", platform: "Vercel", records: [
        DeployRecord(id: "a", state: "READY", at: t, finishedAt: t.addingTimeInterval(90), title: "Cart"),
        DeployRecord(id: "b", state: "ERROR", at: t.addingTimeInterval(200)),
        DeployRecord(id: "c", state: "BUILDING", at: t.addingTimeInterval(300)),
        DeployRecord(id: "d", state: "CANCELED", at: t.addingTimeInterval(400)),
    ])
    check(lines.map(\.failed) == [false, true] && lines[0].seconds == 90 && lines[0].at == t.addingTimeInterval(90) && lines[1].seconds == nil,
          "report data: live and failed deploys count, running and cancelled ones do not")
    check(ReportData.spokenWeek(lines, now: t.addingTimeInterval(3600), zone: TimeZone(identifier: "UTC")!) == "This week: 1 deploy, 1 failed.", "report data: the spoken week")
}
runCostTests(fixtures: fixture("").path)
runRolesTests(fixtures: fixture("").path)
runHolidayTests(fixtures: fixture("").path)
runTeamTimeTests(fixtures: fixture("").path)
runTeamApprovalTests(fixtures: fixture("").path)
runOrgHygieneTests(fixtures: fixture("").path)
runOwnersTests(fixtures: fixture("").path)
runBranchProtectionTests(fixtures: fixture("").path)
runReleaseTrainTests(fixtures: fixture("").path)
runSetupLinkTests(fixtures: fixture("").path)
runFreezeBreachTests(fixtures: fixture("").path)
runTeamIphoneTests(fixtures: fixture("").path)
runApprovalsTests()
runApprovalInboxTests(fixtures: fixture("").path)
runApprovalShareTests(fixtures: fixture("").path)
runApprovalLockTests()
runDeploySourceTests()
runApprovalGapsTests()
runApprovalStatsTests()
runAccountsTests()
runRolesTests()
runPrivacyNetTests()
runPolicyTests(fixtures: fixture("").path)
runDeployGateTests(fixtures: fixture("").path)
runTeamPolicyTests(fixtures: fixture("").path)
runSupplyChainTests(fixtures: fixture("").path)
runAdminSummaryTests()
runTeamDailyTests()
runEnterpriseTests(fixtures: fixture("").path)
runFuzzTests()
runDemoEnterpriseTests()
u7Tests()
u11Tests()
do {

do {
    let cmp: JSON = ["files": [["additions": 10, "deletions": 2], ["additions": 5, "deletions": 0]]]
    let commits: [JSON] = [["commit": ["message": "old\nbody", "author": ["name": "Ann"], "committer": ["date": "2026-12-01T10:00:00Z"]]],
                           ["commit": ["message": "new", "author": ["name": "Bo"], "committer": ["date": "2026-12-02T10:00:00Z"]]]]
    let i = PendingInfo.parse(cmp, newest: commits)
    check(i?.commits.map(\.title) == ["new", "old"] && i?.commits.first?.author == "Bo" && i?.commits.first?.at != nil, "pending info: commits newest first with author and time")
    check(i?.files == 2 && i?.additions == 15 && i?.deletions == 2 && i?.big == false, "pending info: diff sums")
    check(PendingInfo.parse(nil, newest: []) == nil, "pending info: no compare answer")
    let signed = PendingInfo.parse(cmp, newest: [["commit": ["message": "s", "verification": ["verified": true]]], ["commit": ["message": "u"]]])
    check(signed?.commits.map(\.verified) == [nil, true], "pending info: GitHub's word about the signature, nil when not said")
    var off = PhoneProject(provider: .render, id: "srv-1", name: "api"), on = off
    on.autoDeploy = true
    check(AutoDeployWatch.backOn(old: [off], new: [on]).map(\.key) == [on.key], "auto-deploy: off and then on is noticed")
    off.autoDeploy = true
    check(AutoDeployWatch.backOn(old: [off], new: [on]).isEmpty && AutoDeployWatch.backOn(old: [], new: [on]).isEmpty, "auto-deploy: on all along, or new in the list, is not")
    let day = { (n: Double) in Date(timeIntervalSince1970: n * 86400) }
    check(DeployRecord.lastLive([DeployRecord(id: "a", state: "ERROR", at: day(3)), DeployRecord(id: "b", state: "READY", at: day(1), finishedAt: day(2))]) == day(2)
          && DeployRecord.lastLive([DeployRecord(id: "a", state: "build_failed", at: day(3))]) == nil && DeployRecord.lastLive(nil) == nil,
          "history: when production last worked")
    let risky: JSON = ["files": [["filename": "ci/old.yml", "previous_filename": ".github/workflows/build.yml"], ["filename": "package-lock.json"]]]
    let bot: [JSON] = [["commit": ["message": "bump\n\n[skip ci]", "author": ["name": "dependabot[bot]"]]]]
    let r = PendingInfo.parse(risky, newest: bot)
    check(r?.hints == [.lockfiles, .workflows, .skipCI], "pending info: hints from the paths, the old name of a moved file and the whole message")
    check(r?.worthALook(pending: 1).count == 4 && r?.worthALook(pending: 2).count == 3, "pending info: the bot-only line only when every commit was read")
    let big = PendingInfo(commits: [], files: 60, additions: 1, deletions: 1, filesCapped: false)
    check(RiskHint.hints(titles: [], pending: 1, info: big) == [.bigDiff], "risk: big diff")
}
do {
    KeyHealth.reset()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let h = ["x-ratelimit-remaining": "40", "x-ratelimit-limit": "5000", "x-ratelimit-reset": "1800000600", "github-authentication-token-expiration": "2027-01-10 10:00:00 UTC"]
    KeyHealth.note(host: "api.github.com", headers: { h[$0] }, now: now)
    let l = KeyHealth.limit(host: "api.github.com")
    check(l?.remaining == 40 && l?.limit == 5000 && l.map(KeyHealth.low) == true && KeyHealth.limit(host: "api.vercel.com") == nil, "key health: limit noted per host, low under a tenth")
    check(KeyHealth.expires(host: "api.github.com") != nil && KeyHealth.expiry("nonsense") == nil, "key health: token expiry parsed")
    let small = ["x-ratelimit-remaining": "3", "x-ratelimit-limit": "10", "x-ratelimit-reset": "1800000900"]
    for _ in 0..<3 { KeyHealth.note(host: "api.render.com", headers: { small[$0] }, now: now) }
    check(KeyHealth.shareNote(host: "api.render.com") == nil, "key health: up to 30 % is this device's share")
    KeyHealth.note(host: "api.render.com", headers: { small[$0] }, now: now)
    check(KeyHealth.shareNote(host: "api.render.com")?.contains("40 %") == true, "key health: a device over 30 % of the limit is told")
    check(KeyHealth.expiry(of: now.addingTimeInterval(5 * 86_400), now: now) == .soon(days: 5) && KeyHealth.expiry(of: now.addingTimeInterval(-1), now: now) == .over
          && KeyHealth.expiry(of: now.addingTimeInterval(40 * 86_400), now: now) == .ok(days: 40), "key health: expiry states")
    check(KeyHealth.ageDays(savedAt: now.addingTimeInterval(-95 * 86_400), now: now) == 95 && KeyHealth.ageDays(savedAt: nil, now: now) == nil, "key health: key age")
    KeyHealth.reset()
}
    var r = PhoneProject(provider: .render, id: "r", name: "r"); r.pendingTitles = ["Add migration for users", "Fix typo"]
    var c = PhoneProject(provider: .render, id: "c", name: "c"); c.pendingTitles = ["Fix typo"]
    check(ListSearch("is:migration").matches(r, pinned: false, masked: false) && !ListSearch("is:migration").matches(c, pinned: false, masked: false), "query: is:migration")
    check(ListSearch("is:risky").matches(r, pinned: false, masked: false) && !ListSearch("is:risky").matches(c, pinned: false, masked: false), "query: is:risky")
}

// MARK: Crash-proof decoding of odd answers (G113)
do {
    Stub.reset()
    Stub.routes["/v9/projects/prj_9"] = (200, [:], #"{"targets":{"production":{"id":"dpl_b"}},"newField":{"deep":[1,2]}}"#)
    Stub.routes["/v6/deployments?projectId=prj_9&target=production&limit=15"] = (200, [:], #"""
    {"deployments":[{"uid":"dpl_a","state":"SOMETHING_NEW","created":"not a number","futureField":[1]},{"uid":7,"state":"READY"},{"state":"READY"},
                    {"uid":"dpl_b","readyState":"READY","created":1800000000000,"ready":null,"creator":{"username":"sam"},"meta":{"githubCommitSha":5}}]}
    """#)
    let v = Vercel(token: "t", team: nil, session: Stub.session)
    let h = try? await v.history(PhoneProject(provider: .vercel, id: "prj_9", name: "odd"))
    check(h?.map(\.id) == ["dpl_a", "dpl_b"] && h?[0].state == "SOMETHING_NEW" && h?[0].at == nil && h?[1].sha == nil, "vercel history: unknown fields, wrong types and rows without id are tolerated")
    check(h?.map(\.creator) == [nil, "sam"], "vercel history: who started it")
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let busy = RecentDeploys.running([("web", [DeployRecord(id: "1", state: "BUILDING", at: at, creator: "sam"), DeployRecord(id: "0", state: "READY", at: at)]),
                                      ("api", [DeployRecord(id: "2", state: "queued", at: at)])], shown: { $0.uppercased() })
    check(TeamDaily.byStarter(busy).map(\.0) == ["?", "SAM"] && busy.map(\.project) == ["web", "api"], "who builds what: running ones only, grouped by starter")
    Stub.routes["/v6/deployments?projectId=prj_8&target=production&limit=15"] = (200, [:], #"{"deployments":null}"#)
    Stub.routes["/v9/projects/prj_8"] = (200, [:], #"[]"#)
    let none = try? await v.history(PhoneProject(provider: .vercel, id: "prj_8", name: "empty"))
    check(none?.isEmpty == true, "vercel history: null list is an empty history")
    Stub.routes["/v1/services/srv-9/deploys?limit=15"] = (200, [:], #"[{"deploy":{"id":"d1","status":"brand_new_state","commit":{"id":3}},"cursor":"x"},{"other":1},{"deploy":null}]"#)
    let r = try? await Render(key: "k", session: Stub.session).history(PhoneProject(provider: .render, id: "srv-9", name: "odd"))
    check(r?.map(\.id) == ["d1"] && r?[0].state == "brand_new_state" && r?[0].sha == nil, "render history: odd rows are skipped, unknown state kept")
    check(PhoneProject(provider: .render, id: "x", name: "n", latestState: "brand_new_state").group == .live, "an unknown state is neither building nor failed")
}

// MARK: Nachträge: inbox views, reminder, recovery
do {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; cal.firstWeekday = 2
    var box = NoteInbox()
    box.add(noteId: "failed:a", text: "a", project: "a", at: rulesT0)
    box.add(noteId: "live:b", text: "b", project: "b", at: rulesT0.addingTimeInterval(60))
    box.add(noteId: "failed:c", text: "c", project: "c", at: rulesT0.addingTimeInterval(-86400 * 40))
    check(box.filtered(kind: "failed").count == 2 && box.filtered(kind: nil).count == 3, "inbox: filter by kind")
    check(box.byDay(calendar: cal).count == 2 && box.byDay(calendar: cal)[0].entries.count == 2, "inbox: grouped by day, newest first")
    box.prune(now: rulesT0.addingTimeInterval(120)); check(box.entries.count == 2, "inbox: entries over 30 days are dropped")
    box.clear(); check(box.entries.isEmpty && box.unread == 0, "inbox: clear")
    check(FailureReminder.due(failed: true, since: rulesT0, now: rulesT0.addingTimeInterval(7200)) && !FailureReminder.due(failed: true, since: rulesT0, now: rulesT0.addingTimeInterval(7199))
          && !FailureReminder.due(failed: false, since: rulesT0, now: rulesT0.addingTimeInterval(9000)) && !FailureReminder.due(failed: true, since: nil), "reminder: after two hours, only when failed")
    let fr = UserDefaults(suiteName: "deploycenter-tests-reminder")!; fr.removePersistentDomain(forName: "deploycenter-tests-reminder")
    check(FailureReminder.take("d1", fr) && !FailureReminder.take("d1", fr) && FailureReminder.take("d2", fr), "reminder: once per deploy")
    check(MuteHour.until(from: rulesT0) == rulesT0.addingTimeInterval(3600) && MuteHour.extend(current: rulesT0.addingTimeInterval(7200), with: rulesT0.addingTimeInterval(3600)) == rulesT0.addingTimeInterval(7200)
          && MuteHour.extend(current: nil, with: rulesT0) == rulesT0, "mute for an hour never shortens a longer mute")
    func dd(_ y: Int, _ m: Int, _ day: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
    check(DayLight.verdict(failed: 0, building: 0, now: dd(2026, 12, 15, 22), calendar: cal).reasons == [.night] && DayLight.verdict(failed: 0, building: 0, now: dd(2026, 12, 15, 5), calendar: cal).light == .yellow
          && DayLight.verdict(failed: 0, building: 0, now: dd(2026, 12, 15, 12), calendar: cal).light == .green, "light: yellow at night")
    let rec = [DeployRecord(id: "1", state: "ERROR", at: dd(2026, 12, 1, 8)), DeployRecord(id: "2", state: "READY", at: dd(2026, 12, 1, 10)),
               DeployRecord(id: "3", state: "ERROR", at: dd(2026, 12, 2, 8)), DeployRecord(id: "4", state: "READY", at: dd(2026, 12, 2, 9)),
               DeployRecord(id: "5", state: "ERROR", at: dd(2026, 12, 3, 8))]
    check(Recovery.typical([rec]) == 5400 && Recovery.typical([]) == nil && Recovery.typical([[rec[4]]]) == nil, "recovery: median time to the next good deploy, open failures left out")
    check(Recovery.words(600) == "10 min" || Recovery.words(600).hasPrefix("10"), "recovery: words")
    check(Recovery.rates(["vercel": rec, "render": []]).map(\.host) == ["vercel"] && abs(Recovery.rates(["vercel": rec])[0].rate - 0.6) < 0.001, "recovery: failure share per host")
    let wk = Review.stats([DeployRecord(id: "a", state: "READY", at: dd(2026, 12, 14, 9)), DeployRecord(id: "b", state: "READY", at: dd(2026, 12, 21, 9)), DeployRecord(id: "c", state: "READY", at: dd(2026, 12, 15, 9))], year: 2026, calendar: cal)
    check(wk.busiestWeekday == 2, "review: busiest weekday (Monday)")
    check(HandoverNote.text(failed: ["a"], waiting: [], building: [], asOf: "9:00", cause: "npm install failed").contains("npm install failed"), "handover: with the likely cause")
}

do {
    check(SummaryRules.allowed(minute: 18 * 60, quietOn: true, from: 17 * 60, to: 19 * 60) == false && SummaryRules.allowed(minute: 18 * 60, quietOn: false, from: 17 * 60, to: 19 * 60)
          && SummaryRules.allowed(minute: 8 * 60, quietOn: true, from: 22 * 60, to: 7 * 60), "summaries: silent inside quiet hours")
    let st = Review.Stats(deploys: 5, failures: 1, busiest: nil, busiestWeekday: nil, cleanStreak: 3)
    check(st.text(year: 2026, recovery: 3600).contains("2026") && st.text(year: 2026, recovery: nil).contains("3") && !st.text(year: 2026, recovery: nil).contains("usually"), "review text for sharing")
    let ow = fWithSplit.onlyWaiting()
    check(ow.projects.map(\.name) == ["b", "d"] && ow.waitingProjects == 2 && ow.building == 0 && ow.failed == 0, "widget: only waiting rows, nothing else counted")
    check(fBoth.onlyWaiting().rowTotal == 2 && fBoth.onlyWaiting().listsAll, "widget: only waiting, a broken row with commits is not one more")
}

runDetailChecks()
// MARK: Guards (IDEEN-73 Mac points)
do {
    var a = AuthLockout(); let n = Date(timeIntervalSince1970: 1_800_000_000)
    a.failed(now: n); a.failed(now: n); check(a.remaining(now: n) == nil, "lockout: two fails do not pause")
    a.failed(now: n); check(a.remaining(now: n) == 300 && a.remaining(now: n.addingTimeInterval(299.5)) == 1 && a.remaining(now: n.addingTimeInterval(300)) == nil, "lockout: the third fail pauses for five minutes")
    a.failed(now: n.addingTimeInterval(301)); a.succeeded(); a.failed(now: n.addingTimeInterval(62)); a.failed(now: n.addingTimeInterval(62)); check(a.remaining(now: n.addingTimeInterval(62)) == nil, "lockout: a success starts the count again")
    check(!BatchGuard.needsSecondConfirm(count: 5) && BatchGuard.needsSecondConfirm(count: 6), "batch: more than five asks twice")
    check(ScopeHint.text(provider: "github", message: "").contains("Pull requests") && ScopeHint.text(provider: "unknown", message: "").isEmpty, "scope hint per host")
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func r(_ id: String, _ s: String, _ secs: Double) -> DeployRecord { DeployRecord(id: id, state: s, at: t0, finishedAt: t0.addingTimeInterval(secs)) }
    let recs = [r("5", "ERROR", 30), r("4", "READY", 100), r("3", "READY", 90), r("2", "READY", 40), r("1", "READY", 30), r("0", "READY", 2)]
    check(HistoryTrend.lastGreen(recs)?.id == "4" && HistoryTrend.lastGreen([r("x", "ERROR", 1)]) == nil, "history: the last green deploy")
    check(HistoryTrend.buildSeconds(recs) == [30, 40, 90, 100], "history: build seconds oldest first, noise left out")
    check(HistoryTrend.direction([30, 30, 30, 60, 60, 60]) == "slower" && HistoryTrend.direction([60, 60, 60, 30, 30, 30]) == "faster" && HistoryTrend.direction([30, 31, 30, 31, 30, 31]) == nil && HistoryTrend.direction([1, 2]) == nil, "history: build time direction")
    var box = NoteInbox(); box.add(noteId: "failed:a", text: "Café failed", project: nil, at: t0); box.add(noteId: "live:b", text: "b is live", project: nil, at: t0)
    check(box.searched("cafe").count == 1 && box.searched("  ").count == 2 && box.searched("live", kind: "live").count == 1 && box.searched("zzz").isEmpty, "inbox: search")
}

// MARK: Phone feed (IDEEN-72 bridge, IDEEN-73 Mac points)
do {
    let golden = try! Data(contentsOf: fixture("phonefeed-v1.json"))
    let feed = PhoneFeed.read(golden)
    check(feed != nil && feed?.deploys?.total == 3 && feed?.freeze?.closedNow == true && feed?.oncall?.name == "team-web", "feed: the golden file reads")
    check(feed?.health?.average == 71 && feed?.health?.projects?.first?.openOutage == true, "feed: the Mac's health scores read (IDEEN-74 1080)")
    check(feed?.actions?.writeAll == 1 && feed?.actions?.unpinned == 3 && feed?.actions?.list?.first?.repo == "demo/atlas", "feed: the Actions audit reads (write-all, unpinned)")
    check(feed?.slo?.goalPercent == 99.9 && feed?.slo?.rows?.isEmpty == false, "feed: the Mac's deploy goal reads")
    check(FeedWords.budgetUsed(goal: 99.9, deploys: 2499, failures: 1) == 40 && FeedWords.budgetUsed(goal: 100, deploys: 1, failures: 1) == nil
          && FeedWords.budgetUsed(goal: 99, deploys: 0, failures: 0) == nil, "feed: the error budget used")
    let slo = PhoneFeed.SLO(goalPercent: 99, rows: [.init(project: "Vercel/atlas", deploys: 48, failures: 2), .init(project: "Render/api-demo", deploys: 9, failures: 1),
                                                    .init(project: "Render/docs-demo", deploys: 5, failures: 0)])
    check(FeedWords.sloLine(slo, hideNames: false)?.text == "SLO 99 %: error budget used up (1000 %, Render/api-demo), 1 more project over"
          && FeedWords.sloLine(slo, hideNames: true)?.text.contains("api-demo") == false && FeedWords.sloLine(nil, hideNames: false) == nil, "feed: the deploy goal line")
    check(PhoneFeed.read(Data("{}".utf8)) == nil && PhoneFeed.read(Data("nonsense".utf8)) == nil && PhoneFeed.read(Data(#"{"format":"other"}"#.utf8)) == nil, "feed: not ours or damaged is nil")
    check(PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","version":9,"newThing":{"a":1},"deploys":{"total":"x"}}"#.utf8)) == nil
          || PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","version":9,"newThing":{"a":1}}"#.utf8))?.version == 9, "feed: a newer version still reads")
    // A feed of a newer Mac (version 2, fields renamed and added): known fields are kept, a renamed one is unknown (nil), never 0.
    let future = PhoneFeed.read(try! Data(contentsOf: fixture("phonefeed-future.json")))
    check(future?.version == 2 && future?.deploys?.total == 4 && future?.domains?.list?.first?.host == "shop.example.com" && future?.freeze?.closedNow == false
          && future?.secrets?.found == nil && future?.costs == nil, "feed: a newer feed keeps what this app knows, the rest stays unknown")
    let now = feed!.atDate!.addingTimeInterval(3600)
    let utc = TimeZone(identifier: "UTC")!
    let ls = FeedWords.lines(feed!, hideNames: false, now: now, timeZone: utc)
    check(ls.first?.tone == .alert && ls.first?.text.contains("Friday afternoon") == true, "feed: the freeze comes first")
    check(ls.contains { $0.text.contains("3 deploys today, 1 failed") } && ls.contains { $0.text.contains("team-web") } && ls.contains { $0.text.contains("shop.example.com") && $0.text.contains("12") }, "feed: deploys, on call, expiring domain")
    // The window opened at 18:00 (changesAt): an hour later the old "closed" is not said any more.
    let opened = feed!.atDate!.addingTimeInterval(4 * 3600)
    check(!FeedWords.lines(feed!, hideNames: false, now: opened).contains { $0.symbol == "lock.fill" } && !Spoken.feedNotes(feed!, now: opened).contains("Friday afternoon"),
          "feed: past the window's change nothing is called closed")
    check(!PhoneFeed.deploysAlarm(total: 3, failed: 1) && ls.first { $0.text.contains("deploys today") }?.tone == .warning, "feed: 1 of 3 failed stays a warning")
    let nextDay = FeedWords.lines(feed!, hideNames: false, now: feed!.atDate!.addingTimeInterval(10 * 3600), timeZone: utc)
    check(!nextDay.isEmpty && !nextDay.contains { $0.text.contains("deploys today") }, "feed: after midnight yesterday's count is not called today's")
    check(ls.contains { $0.text.contains("2 possible secrets") } && ls.contains { $0.text.contains("1 Claude session waits") } && ls.contains { $0.text.contains("$36") }, "feed: secrets, Claude, savings")
    var claude = PhoneFeed(format: PhoneFeed.format, at: feed!.at)
    let said = { (done: Int?) -> [String] in claude.claude = .init(waiting: 0, done: done); return FeedWords.lines(claude, hideNames: false, now: now).map(\.text) }
    check(said(38) == ["38 Claude sessions done"] && said(1) == ["1 Claude session done"] && said(0).isEmpty && said(nil).isEmpty, "feed: finished Claude sessions, unknown and 0 say nothing")
    let hidden = FeedWords.lines(feed!, hideNames: true, now: now)
    check(!hidden.contains { $0.text.contains("team-web") || $0.text.contains("shop.example.com") } && hidden.contains { $0.text.contains("Certificate") }, "feed: names are left out when hidden")
    check(FeedWords.lines(feed!, hideNames: false, now: feed!.atDate!.addingTimeInterval(90000)).isEmpty, "feed: older than a day shows nothing")
    check(FeedWords.lines(PhoneFeed(format: PhoneFeed.format, at: "2026-12-18T15:00:00Z"), hideNames: false, now: now).isEmpty, "feed: no parts, no lines")
    check(FeedWords.bars(feed!.deploys?.perDay)?.count == 14 && FeedWords.bars([0, 0]) == nil && FeedWords.bars(nil) == nil, "feed: sparkline bars")
    check(feed!.expiring(within: 14).count == 1 && feed!.expiring(within: 200).count == 2, "feed: expiring domains, unknown left out")
    // The golden file: closed now (15:00), opens again at 18:00 (IDEEN-73 58).
    let t0 = feed!.atDate!
    check(feed!.closed(at: t0.addingTimeInterval(3600)) == true && feed!.closed(at: t0.addingTimeInterval(4 * 3600)) == nil
          && feed!.closed(at: t0.addingTimeInterval(-60)) == nil, "feed: closed until the next change, unknown after it and before the feed")
    var openFeed = feed!; openFeed.freeze = PhoneFeed.Freeze(configured: false, closedNow: false)
    check(openFeed.closed(at: t0.addingTimeInterval(86_400)) == false && PhoneFeed(format: PhoneFeed.format).closed(at: t0) == nil, "feed: no window is open; no freeze part is unknown")
    check(feed?.readonly == PhoneFeed.ReadOnly(on: false, by: nil), "feed: observer mode off in the golden file")
    check(PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","version":1,"readonly":{"on":true,"by":"team"}}"#.utf8))?.readonly?.on == true, "feed: observer mode on reads")
}

do {
    let f = PhoneFeed.read(try! Data(contentsOf: fixture("phonefeed-v1.json")))!
    let now = f.atDate!.addingTimeInterval(60)
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let it = FeedNotes.items(f, hideNames: false, now: now, calendar: cal)
    check(it.map(\.id) == ["cert:shop.example.com:14:2026-12", "budget:2026-12:80"] && it[0].text.contains("shop.example.com") && it[0].text.contains("12"), "feed notes: a certificate 12 days out is told at the 14-day step, the budget at 80 %")
    check(FeedNotes.items(f, hideNames: false, now: now, calendar: cal, showCosts: false).map(\.id) == ["cert:shop.example.com:14:2026-12"], "feed notes: no budget when costs are hidden")
    check(FeedNotes.items(f, hideNames: false, now: f.atDate!.addingTimeInterval(13 * 86400), calendar: cal, admin: true).isEmpty
          && FeedNotes.items(f, hideNames: false, now: f.atDate!.addingTimeInterval(13 * 3600), calendar: cal, admin: true).map(\.id).contains("budget:2026-12:80"), "feed notes: a stale feed tells nothing")
    var me = f; me.at = "2026-12-31T08:00:00Z"
    check(FeedNotes.items(me, hideNames: false, now: me.atDate!, calendar: cal, admin: true).map(\.id).contains("month-end:2026-12")
          && !FeedNotes.items(me, hideNames: false, now: me.atDate!, calendar: cal).map(\.id).contains("month-end:2026-12"), "feed notes: month end only for admins")
    check(!FeedWords.lines(f, hideNames: false, now: now, showCosts: false).contains { $0.text.contains("$") || $0.text.contains("monthly budget") }, "feed: costs hidden by the MDM (the error budget is no cost)")
    check(ListSearch("center:Marketing").matches(PhoneProject(provider: .vercel, id: "p", name: "shop"), pinned: false, masked: false, center: "marketing")
          && !ListSearch("center:marketing").matches(PhoneProject(provider: .vercel, id: "p", name: "shop"), pinned: false, masked: false)
          && !ListSearch("-kostenstelle:marketing").matches(PhoneProject(provider: .vercel, id: "p", name: "shop"), pinned: false, masked: false, center: "marketing")
          && ListSearch.suggestions(for: "cen") == ["center:"], "search: center: filters by cost center")
    check(FeedNotes.items(f, hideNames: true, now: now, calendar: cal)[0].text.contains("shop") == false, "feed notes: no host when names are hidden")
    var g = f; g.domains?.list = [.init(host: "a.example", kind: "tls", daysLeft: 1, state: "warn"), .init(host: "b.example", kind: "registration", daysLeft: 40, state: "ok")]; g.budget?.over = true
    check(FeedNotes.items(g, hideNames: false, now: now, calendar: cal).map(\.id) == ["cert:a.example:1:2026-12", "budget:2026-12:100"], "feed notes: 1-day step, a far domain stays quiet, budget once a month and step")
    var renewed = f; renewed.at = "2027-03-18T15:00:00Z"
    check(FeedNotes.items(renewed, hideNames: false, now: renewed.atDate!, calendar: cal)[0].id == "cert:shop.example.com:14:2027-3", "feed notes: the next certificate of a host is told again")
    check(FeedNotes.items(f, hideNames: false, now: now.addingTimeInterval(90000), calendar: cal).isEmpty, "feed notes: a stale feed tells nothing")
    let fd = UserDefaults(suiteName: "deploycenter-tests-feednotes")!; fd.removePersistentDomain(forName: "deploycenter-tests-feednotes")
    check(FeedNotes.take("cert:x:7", fd) && !FeedNotes.take("cert:x:7", fd) && FeedNotes.take("cert:x:1", fd), "feed notes: once per id")
    check(DemoData.feed().fresh() && FeedWords.lines(DemoData.feed(), hideNames: false).contains { $0.symbol == "chart.bar" } && DemoData.inbox().unread == 2, "demo: a feed and an inbox with content")
}

// MARK: Remote commands (docs/REMOTE.md): the bytes that are signed, the fingerprint, the verbs of the Mac
do {
    let fx = try! JSONSerialization.jsonObject(with: Data(contentsOf: fixture("remote-v1.json"))) as! [String: Any]
    let pem = fx["publicKeyPEM"] as! String
    let key = try! RemoteKey.publicKey(pem: pem)
    check(try! RemoteKey.fingerprint(pem: pem) == fx["fingerprint"] as! String, "remote: the fingerprint is the Mac's (SHA-256 of the DER key, groups of four)")
    let cmds = fx["commands"] as! [[String: String]]
    let send = try! RemoteCommand.make(dev: "phone-a", seq: 12, now: 1797606000, verb: "session.send",
                                       args: ["session": "abc123", "text": "Bitte weiter, schöne Grüße / ok"], id: "7b2f1c9e-1111-4222-8333-444455556666")
    check(String(data: try! send.canonicalBytes(), encoding: .utf8) == cmds[0]["canonical"], "remote: canonical bytes equal the test vector (sorted keys, no spaces, / and umlauts as they are, pin null)")
    check(RemoteKey.verify(message: Data(cmds[0]["canonical"]!.utf8), signatureBase64: cmds[0]["signature"]!, key: key), "remote: a signature of openssl verifies")
    check(!RemoteKey.verify(message: Data((cmds[0]["canonical"]! + " ").utf8), signatureBase64: cmds[0]["signature"]!, key: key), "remote: one byte more does not verify")
    check(!RemoteKey.verify(message: Data(cmds[0]["canonical"]!.utf8), signatureBase64: "not base64!", key: key), "remote: a damaged signature does not verify")
    let live = try! RemoteCommand.make(dev: "phone-a", seq: 13, now: 1797606000, verb: "deploy", args: ["project": "atlas", "sha": "abcdef1234"],
                                       pin: RemotePin(project: "atlas", sha: "abcdef1234"), id: "aaaa1111-2222-4333-8444-555566667777")
    check(String(data: try! live.canonicalBytes(), encoding: .utf8) == cmds[1]["canonical"], "remote: canonical bytes with a pin equal the test vector")
    // a real round trip: sign with a key made here, verify as the Mac does
    let priv = P256.Signing.PrivateKey()
    let env = try! JSON(send.envelope { try priv.signature(for: $0).derRepresentation })
    check(RemoteKey.verify(message: Data((env["c"] as! String).utf8), signatureBase64: env["s"] as! String, key: priv.publicKey), "remote: the envelope {c, s} verifies over the bytes of c")
    check(send.itemName == "cmd.7b2f1c9e-1111-4222-8333-444455556666" && send.ackName.hasPrefix("ack."), "remote: item names cmd.<uuid> and ack.<uuid>")
    let t = try! RemoteCommand.make(dev: "p", seq: 1, now: 100, ttl: 9999, verb: "status")
    check(t.exp - t.iat == 300 && t.faceIDClass == nil && send.faceIDClass == .session && live.faceIDClass == .live, "remote: five minutes at most; Face ID from session on")
    func bad(_ v: String, _ a: [String: String], _ p: RemotePin? = nil) -> Bool { (try? RemoteCommand.make(dev: "p", seq: 1, now: 100, verb: v, args: a, pin: p)) == nil }
    check(bad("rm -rf", [:]) && bad("autoship.on", [:]) && bad("speed.set-deploy", [:]), "remote: an unknown verb, autoship and speed set deploy are no verbs")
    check(bad("session.show", ["session": "--yes"]) && bad("session.show", ["session": "a;b"]) && bad("session.show", ["session": "a", "x": "y"]), "remote: no argument starts with a dash, none holds a shell character, no extra one")
    check(bad("jobs.set", ["name": "autoship", "state": "on"]) && !bad("jobs.set", ["name": "autofix", "state": "off"]), "remote: jobs.set never takes an auto-deploy job")
    check(bad("deploy", ["project": "atlas", "sha": "abcdef1"]) && bad("deploy", ["project": "atlas", "sha": "abcdef1"], RemotePin(project: "atlas", sha: "1111111")), "remote: live needs a pin that equals the arguments")
    check(bad("session.send", ["session": "a", "text": ""]) && bad("session.send", ["session": "a", "text": String(repeating: "x", count: 2001)]), "remote: a message is 1 to 2000 characters")
    let verbs = try! JSONSerialization.jsonObject(with: Data(contentsOf: fixture("remote-verbs-v1.json"))) as! [[String: Any]]
    check(verbs.map { $0["verb"] as! String } == RemoteVerb.all.map(\.name) && verbs.map { $0["class"] as! String } == RemoteVerb.all.map(\.cls.rawValue)
          && verbs.map { $0["args"] as! [String] } == RemoteVerb.all.map(\.args), "remote: the verbs, classes and arguments are the Mac's (deploys remote verbs --json)")
    check(RemoteClass.allCases.filter(\.onByDefault) == [.read, .session, .ops, .panic] && RemoteClass.shell.needsFaceID, "remote: live, shell, mac, power and files are off by default, shell asks for Face ID")
    let ack = try! JSONDecoder().decode(RemoteAck.self, from: Data(#"{"id":"x","state":"rejected","reason":"the class live is switched off on this Mac","exit":null,"argv":null,"output":null}"#.utf8))
    check(ack.remoteState == .rejected("the class live is switched off on this Mac") && ack.remoteState.finished && !RemoteState.sent.finished, "remote: an ack shows as rejected with its reason")
    func JSON(_ d: Data) throws -> [String: Any] { try JSONSerialization.jsonObject(with: d) as! [String: Any] }
}

do {
    let item = Data(#"{"v":1,"at":1,"classes":{"files":true},"video":[{"id":"0123456789abcdef","name":"tour"},{"id":"b","name":"b","state":"failed","note":"x"}]}"#.utf8)
    check(RemoteVideo.list(item)?.map(\.name) == ["tour", "b"] && RemoteVideo.list(item)?.last?.note == "x", "remote: the Mac's video cuts are read")
    check(RemoteVideo.list(Data(#"{"v":1,"at":1}"#.utf8)) == nil && RemoteVideo.list(nil) == nil, "remote: a Mac that shares no cuts is not an empty list")
    check(RemoteCommand.shapeOK("cut", "0123456789abcdef") && !RemoteCommand.shapeOK("cut", "../a"), "remote: a cut is named by its id")
}

// MARK: Remote channel outbox (ios/App/RemoteLog.swift)
do {
    var log = RemoteLog()
    let t0 = Date(timeIntervalSince1970: 1_797_606_000)
    log.add(RemoteEntry(id: "a1", verb: "status", title: "Status", sentAt: t0))
    log.add(RemoteEntry(id: "b2", verb: "session.send", title: "Msg", sentAt: t0))
    check(log.open == ["b2", "a1"], "remote log: new commands are open, newest first")
    log.apply(RemoteAck(id: "a1", state: "accepted", reason: nil, exit: nil, argv: nil, output: nil))
    check(log.entries[1].state == .accepted && !log.entries[1].state.finished, "remote log: accepted is not finished")
    log.apply(RemoteAck(id: "a1", state: "done", reason: nil, exit: 0, argv: nil, output: "ok token ghp_abcdefghijklmnopqrstuvwxyz0123456789"))
    check(log.entries[1].state == .done && log.open == ["b2"], "remote log: done closes the command")
    check(log.entries[1].output?.contains("ghp_abcdef") == false, "remote log: the output is masked before it is kept")
    log.apply(RemoteAck(id: "a1", state: "accepted", reason: nil, exit: nil, argv: nil, output: nil))
    check(log.entries[1].state == .done, "remote log: a late answer never reopens a finished command")
    log.apply(RemoteAck(id: "b2", state: "rejected", reason: "the class session is switched off on this Mac", exit: nil, argv: nil, output: nil))
    check(log.entries[0].state == .rejected("the class session is switched off on this Mac"), "remote log: rejected with its reason")
    check(log.silent(RemoteEntry(id: "c", verb: "status", title: "", sentAt: t0), now: t0.addingTimeInterval(120)) && !log.silent(RemoteEntry(id: "c", verb: "status", title: "", sentAt: t0), now: t0.addingTimeInterval(30)), "remote log: no answer after 90 s is told")
    check(RemoteLog.nextSeq(last: 5, now: t0) == 1_797_606_000 && RemoteLog.nextSeq(last: 1_797_606_000, now: t0) == 1_797_606_001, "remote log: the number counts up and never falls below the clock")
    var many = RemoteLog(); for i in 0..<80 { many.add(RemoteEntry(id: "i\(i)", verb: "status", title: "", sentAt: t0)) }
    check(many.entries.count == RemoteLog.keep && many.entries[0].id == "i79", "remote log: the last 60 are kept")
    let wt = RemoteWake.target(Data(#"{"wol":{"mac":"aa:bb:cc:dd:ee:0f","bcast":"192.168.1.255"}}"#.utf8))
    check(wt?.mac == [0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0x0f] && wt?.broadcast == "192.168.1.255" && RemoteWake.packet(wt!.mac).count == 102
          && RemoteWake.packet(wt!.mac).prefix(6).allSatisfy { $0 == 0xFF } && RemoteWake.target(Data(#"{"wol":{"mac":"zz","bcast":"1.2.3.4"}}"#.utf8)) == nil, "remote wake: magic packet")
    // The send itself, to a listener on this machine; an address the system refuses is told.
    do {
        let listener = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP); defer { close(listener) }
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); inet_pton(AF_INET, "127.0.0.1", &a.sin_addr)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && getsockname(listener, $0, &size) == 0 } }
        var wait = timeval(tv_sec: 2, tv_usec: 0); setsockopt(listener, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let why = RemoteWake.send(Data("wake".utf8), to: "127.0.0.1", ports: [UInt16(bigEndian: a.sin_port)])
        var buffer = [UInt8](repeating: 0, count: 16)
        let n = recv(listener, &buffer, buffer.count, 0)
        check(why == nil && n == 4 && RemoteWake.send(Data("wake".utf8), to: "not an address") != nil, "remote wake: sent, and a failure is told")
    }
    let seen = RemoteLog.macSeen(Data(#"{"v":1,"at":1797606000,"classes":{"read":true,"live":false}}"#.utf8))
    check(seen?.at == t0 && seen?.classes["live"] == false && RemoteLog.macSeen(nil) == nil, "remote log: Mac last seen and its classes")
    let rows = RemoteRows.parse(#"{"sessions":[{"id":"s1","folder":"atlas","state":"working"},{"id":"s2","title":"api-demo"},{"x":1}]}"#)
    check(rows == [RemoteRows.Row(id: "s1", title: "atlas", detail: "working"), RemoteRows.Row(id: "s2", title: "api-demo", detail: "")], "remote rows: sessions from an answer, an element without id is left out")
    check(RemoteRows.parse("not json").isEmpty && RemoteRows.parse(nil).isEmpty, "remote rows: no rows from text")
    check(RemoteRows.filter("one\nTwo\nthree", "TW") == "Two" && RemoteRows.filter("a\nb", " ") == "a\nb", "remote rows: the search keeps the lines that hold the text")
}

// MARK: Mac screen on the iPhone (shared/ScreenLink.swift)
do {
    var buf = Data()
    buf.append(ScreenMsg.encode(.frame, Data([1, 2, 3]))); buf.append(ScreenMsg.encode(.bye, Data("{}".utf8)))
    let whole = buf; var cut = Data(whole.prefix(whole.count - 2))
    let first = ScreenMsg.decode(&cut)
    check(first?.count == 1 && first?[0].0 == .frame && first?[0].1 == Data([1, 2, 3]) && cut.count == whole.count - 2 - 8, "screen: a message cut in two waits for its rest")
    cut.append(whole.suffix(2)); let rest = ScreenMsg.decode(&cut)
    check(rest?.count == 1 && rest?[0].0 == .bye && cut.isEmpty, "screen: the rest completes the next message")
    var bad = Data([0, 0, 0, 0, 4]); check(ScreenMsg.decode(&bad) == nil, "screen: a length of zero ends the stream")
    var big = Data([0x7f, 0xff, 0xff, 0xff, 4]); check(ScreenMsg.decode(&big) == nil, "screen: a huge length ends the stream")
    var unk = Data([0, 0, 0, 2, 77, 0]); check(ScreenMsg.decode(&unk) == nil, "screen: an unknown type ends the stream")
    check(ScreenNet.allowed(host: "192.168.1.20") && ScreenNet.allowed(host: "10.0.0.5") && ScreenNet.allowed(host: "172.20.1.1") && ScreenNet.allowed(host: "100.101.102.103") && ScreenNet.allowed(host: "fe80::1%en0") && ScreenNet.allowed(host: "169.254.3.4"), "screen: the own network and Tailscale may connect")
    check(!ScreenNet.allowed(host: "8.8.8.8") && !ScreenNet.allowed(host: "172.32.0.1") && !ScreenNet.allowed(host: "100.128.0.1") && !ScreenNet.allowed(host: "100.63.0.1") && !ScreenNet.allowed(host: "example.com") && !ScreenNet.allowed(host: "2001:db8::1") && !ScreenNet.allowed(host: "1.2.3"), "screen: a public address never connects")
    let key = P256.Signing.PrivateKey(); let nonce = Data((0..<16).map { UInt8($0) }); let fp = ScreenAuth.fingerprint(certDER: Data("cert".utf8))
    let msg = ScreenAuth.message(token: "tok", nonce: nonce, certFingerprint: fp)
    let sig = try! key.signature(for: msg).derRepresentation.base64EncodedString()
    func ok(_ token: String = "tok", _ n: Data = nonce, _ f: String = fp, _ dev: String = "ph", k: P256.Signing.PublicKey = key.publicKey) -> Bool {
        ScreenAuth.verify(dev: dev, token: token, sig: sig, nonce: n, certFingerprint: f, expectDev: "ph", expectToken: "tok", key: k)
    }
    check(ok(), "screen: the paired phone's answer is accepted")
    check(!ok("tok2") && !ok("tok", Data(repeating: 9, count: 16)) && !ok("tok", nonce, "other") && !ok("tok", nonce, fp, "xx") && !ok(k: P256.Signing.PrivateKey().publicKey), "screen: another token, challenge, certificate, device or key is refused")
    check(ScreenAuth.newToken().count == 48 && ScreenAuth.newToken() != ScreenAuth.newToken(), "screen: a token is long and new each time")
    for i in [ScreenInput.tap(x: 0.5, y: 0.25), .drag(x: 0, y: 0, x2: 1, y2: 1), .scroll(dy: -40), .text("ls"), .key(.return), .key(.delete), .key(.escape), .key(.tab)] { check(ScreenInput.parse(i.json) == i, "screen: input \(i) survives the wire") }
    check(ScreenInput.parse(Data(#"{"k":"key","key":"f4"}"#.utf8)) == nil && ScreenKey.allCases.map(\.code) == [36, 51, 53, 48], "screen: only the four keys, by the Mac's key codes")
    check(ScreenInput.parse(Data(#"{"k":"tap","x":1.5,"y":0}"#.utf8)) == nil && ScreenInput.parse(Data(#"{"k":"key","t":"x"}"#.utf8)) == nil && ScreenInput.parse(Data(#"{"k":"scroll","dy":99999}"#.utf8)) == nil && ScreenInput.parse(Data("x".utf8)) == nil, "screen: a position outside the screen or an unknown input is dropped")
    let info = ScreenInfo(dev: "ph", hosts: ["192.168.1.5"], port: 50000, fp: fp, token: "t", exp: 100, control: false)
    check(info.usable(now: 99) && !info.usable(now: 100) && !ScreenInfo(dev: "ph", hosts: ["8.8.8.8"], port: 50000, fp: fp, token: "t", exp: 100, control: false).usable(now: 1) && !ScreenInfo(dev: "ph", hosts: [], port: 1, fp: fp, token: "t", exp: 100, control: false).usable(now: 1), "screen: the connection data holds 60 s and only own-network addresses")
    // Before the sign-in: one auth message only; anything else closes that connection (the Mac never ends the session for it)
    func gate(_ parts: [(ScreenMsg, Data)], raw: Data = Data()) -> ScreenGate { var b = raw; for (t, d) in parts { b.append(ScreenMsg.encode(t, d)) }; return ScreenGate.beforeSignIn(&b) }
    check(gate([(.auth, Data("{}".utf8))]) == .auth(Data("{}".utf8)), "screen gate: a single sign-in is checked")
    check(gate([]) == .wait && gate([], raw: Data([0, 0, 0, 9])) == .wait, "screen gate: half a message waits")
    check(gate([(.bye, Data("{}".utf8))]) == .close && gate([(.input, ScreenInput.tap(x: 0.5, y: 0.5).json)]) == .close, "screen gate: bye or input before the sign-in closes the connection")
    check(gate([(.auth, Data("{}".utf8)), (.input, Data("{}".utf8))]) == .close, "screen gate: more than the sign-in closes the connection")
    check(gate([], raw: Data([0, 0, 0, 0, 2])) == .close && gate([], raw: Data("GET / HTTP/1.1\r\n\r\n".utf8)) == .close, "screen gate: bytes that are no message close the connection")
    check(gate([(.auth, Data(repeating: 65, count: ScreenGate.maxBytes))]) == .close, "screen gate: a big sign-in closes the connection")
    check(RemoteVerb.named("screen.open")?.cls == .screen && RemoteClass.screen.needsFaceID && !RemoteClass.screen.onByDefault && !RemoteClass.control.onByDefault, "screen: opening needs Face ID and is off by default")
}

// The calls of one refresh do not grow faster than the projects: Vercel reads any number (a page) with two, Render
// with one for the list and one per service that is not paused.
do {
    let many = (1...40).map { "{\"id\":\"prj_\($0)\",\"name\":\"p\($0)\"}" }.joined(separator: ",")
    Stub.reset()
    Stub.routes["/v10/projects?limit=100"] = (200, [:], "{\"projects\":[\(many)]}")
    Stub.routes["/v6/deployments?limit=100&target=production"] = (200, [:], #"{"deployments":[]}"#)
    let v = try? await Vercel(token: "t", team: nil, session: Stub.session).projects().list
    check(v?.count == 40 && Stub.seen.count == 2, "calls: 40 Vercel projects take 2 calls")
    let services = (1...6).map { "{\"service\":{\"id\":\"srv-c\($0)\",\"name\":\"s\($0)\",\"suspended\":\"\($0 > 4 ? "suspended" : "not_suspended")\"}}" }.joined(separator: ",")
    Stub.reset()
    Stub.routes["/v1/services?limit=100"] = (200, [:], "[\(services)]")
    for i in 1...4 { Stub.routes["/v1/services/srv-c\(i)/deploys?limit=10"] = (200, [:], "[]") }
    let r = try? await Render(key: "k", session: Stub.session).projects().list
    check(r?.count == 6 && Stub.seen.count == 5, "calls: 6 Render services, 2 paused, take 5 calls")
}

// Linked to Git but "create deployments" off: a push builds nothing, so auto-deploy is off.
do {
    Stub.reset()
    Stub.routes["/v10/projects?limit=100"] = (200, [:], #"{"projects":[{"id":"prj_on","name":"a","link":{"type":"github"}},{"id":"prj_off","name":"b","link":{"type":"github"},"gitProviderOptions":{"createDeployments":"disabled"}}]}"#)
    Stub.routes["/v6/deployments?limit=100&target=production"] = (200, [:], #"{"deployments":[]}"#)
    let v = (try? await Vercel(token: "t", team: nil, session: Stub.session).projects().list) ?? []
    check(v.first { $0.id == "prj_on" }?.autoDeploy == true && v.first { $0.id == "prj_off" }?.autoDeploy == false,
          "Vercel: switched-off deployments are not auto-deploy")
}

// A monorepo project's folder, and Vercel Rolling Releases.
Stub.reset()
Stub.routes["/v10/projects?limit=100"] = (200, [:], #"{"projects":[{"id":"prj_1","name":"web","rootDirectory":"apps/web"},{"id":"prj_2","name":"top","rootDirectory":null}]}"#)
Stub.routes["/v6/deployments?limit=100&target=production"] = (200, [:], #"{"deployments":[]}"#)
do {
    let l = try await Vercel(token: "t", team: nil, session: Stub.session).projects().list
    check(l.map(\.rootDir) == ["apps/web", nil], "vercel: the project's folder is its rootDirectory")
} catch { check(false, "vercel projects with a folder: \(error)") }
Stub.routes["/v1/services?limit=100"] = (200, [:], #"[{"service":{"id":"srv-1","name":"api","rootDir":"services/api","suspended":"suspended"}},{"service":{"id":"srv-2","name":"top","rootDir":"","suspended":"suspended"}}]"#)
do {
    let l = try await Render(key: "k", session: Stub.session).projects().list.sorted { $0.id < $1.id }
    check(l.map(\.rootDir) == ["services/api", nil], "render: the service's folder is its rootDir")
} catch { check(false, "render services with a folder: \(error)") }
Stub.routes["/repos/acme/shop/contents/apps/my web/deploy-center.json"] = (200, [:], #"{"encoding":"base64","content":"e30="}"#)
let folderFile = try? await GitHub(token: "t", session: Stub.session).teamFile(repo: "acme/shop", rootDirectory: "apps/my web")
check(folderFile == Data("{}".utf8), "github: the team file in a folder with a space")
func rolls(_ json: String) -> String? { Vercel.rollingText(try? JSONSerialization.jsonObject(with: Data(json.utf8))) }
let stage = rolls(#"{"rollingRelease":{"state":"ACTIVE","activeStage":{"index":1,"targetPercentage":25},"stages":[{},{},{},{}]}}"#)
check(stage?.contains("25 %") == true && stage?.contains("2") == true && stage?.contains("4") == true, "rolling release: the active stage's percentage")
check(rolls(#"{"rollingRelease":{"state":"ACTIVE","currentCanaryPercentage":40,"activeStage":{"index":0,"targetPercentage":50},"stages":[{},{}]}}"#)?.contains("40 %") == true, "rolling release: the current percentage wins")
check(rolls(#"{"rollingRelease":null}"#) == nil && rolls(#"{"rollingRelease":{"state":"COMPLETE","activeStage":{"index":1,"targetPercentage":100}}}"#) == nil && rolls("[]") == nil, "rolling release: nothing when none is active")
Stub.reset()
Stub.routes["/v1/projects/prj_1/rolling-release?state=ACTIVE&teamId=team_1"] = (200, [:], #"{"rollingRelease":{"state":"ACTIVE","activeStage":{"index":0,"targetPercentage":10},"stages":[{}]}}"#)
let asked = try? await Vercel(token: "t", team: "team_1", session: Stub.session).rollingRelease(PhoneProject(provider: .vercel, id: "prj_1", name: "web"))
check(asked?.text.contains("10 %") == true && Stub.seen.last?.httpMethod == "GET", "rolling release: one GET with the team")
func rollout(_ json: String) -> Vercel.RollingRelease? { Vercel.rollingState(try? JSONSerialization.jsonObject(with: Data(json.utf8))) }
let manual = rollout(#"{"rollingRelease":{"state":"ACTIVE","advancementType":"manual-approval","canaryDeployment":{"id":"dpl_new"},"currentDeployment":{"id":"dpl_old"},"activeStage":{"index":0,"targetPercentage":10},"nextStage":{"index":1,"targetPercentage":50},"stages":[{},{},{}]}}"#)
check(manual?.canaryId == "dpl_new" && manual?.liveId == "dpl_old" && manual?.nextStage == 1 && manual?.nextPercent == 50, "rolling release: what advancing and aborting need")
let automatic = rollout(#"{"rollingRelease":{"state":"ACTIVE","advancementType":"automatic","canaryDeployment":{"id":"dpl_new"},"currentDeployment":{"id":"dpl_old"},"activeStage":{"index":0,"targetPercentage":10},"nextStage":{"index":1,"targetPercentage":50},"stages":[{},{}]}}"#)
check(automatic != nil && automatic?.nextStage == nil, "rolling release: nothing to approve when Vercel advances by itself")
if var moved = manual, let manual {
    moved.text = "other"; check(manual.sameStep(as: moved), "rolling release: a moving percentage is the same step")
    moved.nextStage = 2; check(!manual.sameStep(as: moved), "rolling release: a new stage is not what was confirmed")
}
Stub.reset()
Stub.routes["/v1/projects/prj_1/rolling-release/approve-stage?teamId=team_1"] = (200, [:], "{}")
try? await Vercel(token: "t", team: "team_1", session: Stub.session).advanceRolling(PhoneProject(provider: .vercel, id: "prj_1", name: "web"), canary: "dpl_new", to: 1)
check(Stub.seen.last?.httpMethod == "POST" && Stub.seen.last?.url?.path == "/v1/projects/prj_1/rolling-release/approve-stage", "rolling release: advancing is one POST")

// IDEEN-74 (iPhone UI): the logic behind the view points, one file per part.
runUI74ListChecks(); runUI74DetailChecks(); runUI74DetailB1Checks(); runUI74SettingsChecks(); runUI74ConnectChecks(); runUI74RootChecks(); runUI74FrameChecks(); runUI74ToastChecks(); runUI74AppChecks()
runUI74CardChecks(); runUI74HealthKeyChecks(); runUI74EnvChecks(); runUI74BuildLogChecks(); runUI74RecentChecks(); runUI74HistoryChecks()
runUI74ListPartAChecks()
runUI74SettingsC1Checks(); runUI74AppDataC1Checks()
do {
    let demo = DemoData.projects()
    check(!Spoken.listed(demo, failed: true).isEmpty && Spoken.listed(demo, failed: true).allSatisfy(\.failed), "intent list: the failed projects")
    check(!Spoken.listed(demo, failed: false).isEmpty && Spoken.listed(demo, failed: false).allSatisfy(\.waits), "intent list: the waiting projects")
    check(Spoken.listed([], failed: true).isEmpty, "intent list: nothing read gives nothing")
}
runChangeEventsChecks()
await runDeployRunChecks()

// A list and a history saved by an older app, without the flags: read, not thrown away.
let oldList = try? JSONDecoder().decode([PhoneProject].self, from: Data(#"[{"provider":"Vercel","id":"prj_1","name":"shop"}]"#.utf8))
let oldPast = try? JSONDecoder().decode([DeployRecord].self, from: Data(#"[{"id":"1","state":"READY"}]"#.utf8))
check(oldList?.first?.paused == false && oldList?.first?.autoDeploy == false && oldPast?.first?.current == false, "old saved data: missing flags read as false")

check(AppLink.parse(URL(string: "deploycenter://log?key=vercel:prj_1")!) == .log(key: "vercel:prj_1")
      && AppLink.parse(URL(string: "deploycenter://log")!) == .home, "links: the build log of a project")

// Vercel: exactly one team is picked by itself; none or several are not.
for (teams, id) in [(#"[]"#, nil), (#"[{"id":"team_a"}]"#, "team_a"), (#"[{"id":"team_a"},{"id":"team_b"}]"#, nil)] as [(String, String?)] {
    Stub.reset(); Stub.routes["/v2/teams"] = (200, [:], #"{"teams":"# + teams + "}")
    let picked = try? await Vercel.resolveTeam(token: "t", session: Stub.session)
    check(picked?.id == id && picked?.teams == teams.components(separatedBy: "\"id\"").count - 1, "vercel team: \(teams)")
}

// The project list follows `pagination.next` up to 1000 projects and says when there are more.
func projectPage(_ from: Int, next: Int) -> String {
    let rows = (from..<from + 500).map { #"{"id":"prj_\#($0)","name":"p\#($0)","latestDeployments":[{"target":"production","id":"dpl_\#($0)","readyState":"ERROR"}]}"# }
    return #"{"projects":["# + rows.joined(separator: ",") + #"],"pagination":{"next":\#(next)}}"#
}
Stub.reset()
Stub.routes["/v10/projects?limit=100"] = (200, [:], projectPage(0, next: 5))
Stub.routes["/v10/projects?limit=100&until=5"] = (200, [:], projectPage(500, next: 9))
let paged = try? await Vercel(token: "t", team: nil, session: Stub.session).projects()
check(paged?.list.count == 1000 && paged?.notes.isEmpty == false && !Stub.seen.contains { $0.url?.query?.contains("until=9") == true },
      "vercel projects: pages are followed, the limit of 1000 is said")
// A project with no deploy among the newest 100 of the team still shows its own newest one.
check(paged?.list.first { $0.id == "prj_3" }?.latestId == "dpl_3", "vercel projects: latestDeployments as the fallback")

// The argument forms of the Mac remote: translated fields, little to type, no commit of another project.
do {
    let a = PhoneProject(provider: .vercel, id: "prj_a", name: "shop", headSha: "abc1234"), twin = PhoneProject(provider: .render, id: "srv-b", name: "Shop")
    let spaced = PhoneProject(provider: .render, id: "srv-c", name: "My Shop")
    check(RemoteForm.label("sha") == "Commit" && RemoteVerb.all.flatMap(\.args).allSatisfy { RemoteForm.label($0) != $0 }, "remote form: every argument has a label")
    check(RemoteForm.defaults(["state", "level", "lines", "pid"]) == ["state": "off", "level": "50", "lines": "100"]
          && RemoteForm.defaults(["level"]).allSatisfy { RemoteCommand.shapeOK($0.key, $0.value) }, "remote form: a switch and a slider start with a value")
    check(RemoteForm.projectArg(a, in: [a, spaced]) == "shop" && RemoteForm.projectArg(a, in: [a, twin]) == "vercel:shop"
          && RemoteForm.projectArg(spaced, in: [a, spaced]) == "srv-c", "remote form: the project as the Mac reads it")
    check(RemoteForm.filled(["project", "sha"], project: a) == ["sha": "abc1234"] && RemoteForm.filled(["project", "sha"], project: twin) == ["sha": ""]
          && RemoteForm.filled(["platform", "project"], project: twin) == ["platform": "render"] && RemoteForm.filled(["project", "id"], project: a) == ["id": ""],
          "remote form: the picked project fills the commit and host, and no earlier value stays")
}

// The background budget: a quick load answers, a hanging one is cancelled and reads as "not done".
let quick = await withBudget(.seconds(5)) { true }
let slow = await withBudget(.milliseconds(50)) { (try? await Task.sleep(for: .seconds(30))) != nil }
check(quick == true && slow == nil, "background budget")

var titled = found
titled.headSha = "abc1234def"; titled.pendingTitles = ["Fix the checkout button"]
check(titled.matches("checkout", masked: false) && titled.matches("abc1234", masked: false) && !titled.matches("abc12", masked: false)
      && !titled.matches("checkout", masked: true) && !titled.matches("abc1234", masked: true), "search: commit titles and commits, not while names are hidden")
check(HTTP.safePath("/repos/acme/shop/compare/a...b?per_page=1") && HTTP.safePath("/v1/x?path=..%2F") && !HTTP.safePath("/v13/deployments/../x")
      && !HTTP.safePath("/services/..") && !HTTP.safePath("/repos/acme/shop#x"), "api paths: no segment leaves its place")
let noteNow = Date()
let detail = WaitingDetail.text(commits: 3, prs: 2, since: noteNow.addingTimeInterval(-2 * 86_400), now: noteNow)
check(detail.hasPrefix(" (3 ") && detail.contains("2 PRs") && detail.hasSuffix(")") && WaitingDetail.text(commits: nil, prs: 0, since: noteNow, now: noteNow) == "",
      "waiting note: commits, PRs and age; nothing when unknown")

print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
