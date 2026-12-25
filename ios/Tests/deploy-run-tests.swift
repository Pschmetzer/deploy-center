// Checks of ios/App/PhoneStoreDeploy.swift: a deploy and a rollback with a fake store and a fake host, and the search for
// a deploy whose answer got lost against made-up JSON. Called from main.swift.

import Foundation

private final class FakeHost: DeployClient, @unchecked Sendable {
    var sent: [PhoneProject] = []
    var rolledBack: [String] = []
    var error: Error?
    var found: String?
    var rollbackId: String?
    func deploy(_ p: PhoneProject, clearCache: Bool) async throws -> String { sent.append(p); if let error { throw error }; return "dpl_new" }
    func recentDeploy(_ p: PhoneProject, since: Date) async throws -> String? { found }
    var source = Vercel.PreviewSource(sha: "feed333", message: "New header", repo: "example/web", ready: true, production: false)
    var promoted: [String] = []
    func previewSource(_ id: String) async throws -> Vercel.PreviewSource { source }
    func promote(_ p: PhoneProject, preview: String) async throws -> String { promoted.append(preview); if let error { throw error }; return "dpl_promoted" }
    func rollBack(_ p: PhoneProject, to target: String) async throws -> String? { rolledBack.append(target); if let error { throw error }; return rollbackId }
}

@MainActor private final class FakeStage: DeployStage {
    var demo = false
    var running: [String: String] = [:]
    var deployIds: [String: String] = [:]
    let host = FakeHost()
    var approved: String?
    var faceID = true
    var whileAsking: (() async -> Void)?
    var said: [(text: String, error: Bool, reload: Bool)] = []
    var followed: [String] = []
    var sent: [String?] = []
    var rolled: [String?] = []
    var unclear: [String?] = []
    var failed = 0

    func say(_ text: String, error: Bool, project: String?, success: Bool, reload: Bool) { said.append((text, error, reload)) }
    func describe(_ error: Error, _ provider: ProviderKind) -> String { "failed" }
    var roleTaken = false
    func refusedByRole(_ a: Roles.Action, _ p: PhoneProject?, bulk: Int?) -> Bool { roleTaken }
    func requireOnline(missed: [String]) -> Bool { true }
    func movedOn(_ p: PhoneProject, askAgain: Bool) -> Bool { false }
    var newer = false
    func headMoved(_ p: PhoneProject) async -> Bool { newer }
    func passGate(_ p: PhoneProject, _ kind: Policy.Kind, sha: String?, count: Int, message: String?, quiet: Bool) async -> DeployGate.Outcome? {
        DeployGate.Outcome(decision: Policy.Decision(), lines: [], lock: nil, sha: approved ?? sha, need: 0, have: [], rules: nil)
    }
    func authenticate(_ reason: String) async -> Bool {
        if let again = whileAsking { whileAsking = nil; await again() }
        return faceID
    }
    func waitOutUndo(_ p: PhoneProject) async -> Bool { true }
    func deployClient(_ p: PhoneProject) async throws -> any DeployClient { host }
    func deployConfirmed(_ p: PhoneProject) {}
    func rollbackConfirmed(_ p: PhoneProject, to target: RollbackTarget) {}
    func deploySent(_ p: PhoneProject) { sent.append(p.headSha) }
    func rollbackSent(_ p: PhoneProject, to target: RollbackTarget) { rolled.append(target.sha) }
    func rollbackFailed(_ p: PhoneProject) { failed += 1 }
    func runUnclear(_ p: PhoneProject, sha: String?, detail: String) { unclear.append(sha) }
    func followRun(_ p: PhoneProject, _ id: String, rollback: Bool, sha: String?) async { followed.append(id) }
    func followTarget(_ p: PhoneProject, _ target: String, sha: String?, since: Date?) async { followed.append("target " + target) }
    func simulate(_ p: PhoneProject, _ start: String, _ done: String) async {}
}

@MainActor func runDeployRunChecks() async {
    var web = PhoneProject(provider: .vercel, id: "prj_1", name: "web")
    web.headSha = "head111"

    var s = FakeStage()
    s.approved = "okay222"
    s.whileAsking = { [s, web] in await s.deploy(web) }
    await s.deploy(web)
    check(s.host.sent.map(\.headSha) == ["okay222"], "deploy run: a second tap during Face ID starts nothing; the approved commit goes out")
    check(s.sent == ["okay222"] && s.followed == ["dpl_new"] && s.running.isEmpty, "deploy run: sent, followed, released")

    s = FakeStage(); s.faceID = false
    await s.deploy(web)
    await s.rollback(web, to: RollbackTarget(id: "dpl_old", sha: "old"))
    check(s.host.sent.isEmpty && s.host.rolledBack.isEmpty && s.running.isEmpty, "deploy run: without Face ID nothing is sent")

    s = FakeStage()
    s.whileAsking = { [s] in s.roleTaken = true }
    await s.deploy(web)
    check(s.host.sent.isEmpty && s.running.isEmpty, "deploy run: a role taken away during Face ID sends nothing")

    s = FakeStage()
    s.whileAsking = { [s] in s.roleTaken = true }
    await s.rollback(web, to: RollbackTarget(id: "dpl_old", sha: "old"))
    check(s.host.rolledBack.isEmpty && s.running.isEmpty, "rollback run: a role taken away during Face ID sends nothing")

    s = FakeStage(); s.newer = true
    await s.deploy(web)
    check(s.sent.isEmpty && s.followed.isEmpty && s.running.isEmpty, "deploy run: a commit that came after the list was read starts nothing")

    var shop = web
    shop.repo = "example/web"
    s = FakeStage()
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted == ["dpl_pre"] && s.sent == ["feed333"] && s.followed == ["dpl_promoted"] && s.running.isEmpty,
          "promote: the preview's own commit is sent and followed")
    s = FakeStage(); s.faceID = false
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted.isEmpty && s.running.isEmpty, "promote: without Face ID nothing is sent")
    s = FakeStage(); s.host.source.repo = "stranger/web"
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted.isEmpty && s.said.count == 1 && s.said[0].error, "promote: a fork's preview is refused")
    s = FakeStage(); s.host.source.sha = nil
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted.isEmpty && s.said.count == 1 && s.said[0].error, "promote: no commit, no rules to check: refused")
    s = FakeStage(); s.host.source.ready = false
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted.isEmpty && s.said.count == 1, "promote: a preview that is not ready is refused")
    s = FakeStage(); s.roleTaken = true
    await s.promote(shop, preview: "dpl_pre")
    check(s.host.promoted.isEmpty && s.running.isEmpty, "promote: the role is asked first")
    let body = Vercel.promoteBody(shop, preview: "dpl_pre")
    check(body["deploymentId"] as? String == "dpl_pre" && body["target"] as? String == "production" && body["name"] as? String == "web" && body["gitSource"] == nil,
          "promote: the body names the preview and production")

    let noon = Date(timeIntervalSince1970: 1_798_200_000)    // Fri, 25 Dec 2026 12:00:00 GMT
    ServerClock.note("Fri, 25 Dec 2026 12:00:00 GMT", now: noon.addingTimeInterval(90))
    ServerClock.note("not a date", now: noon)
    check(ServerClock.server(noon.addingTimeInterval(90)) == noon, "server clock: a device 90 s ahead is moved back")
    ServerClock.note("Fri, 25 Dec 2026 12:00:00 GMT", now: noon)

    s = FakeStage(); s.host.error = URLError(.timedOut); s.host.found = "dpl_lost"
    await s.deploy(web)
    check(s.followed == ["dpl_lost"] && !s.said.contains { $0.error }, "deploy run: a lost answer finds the build and follows it")
    check(s.sent == ["head111"] && s.unclear.isEmpty, "deploy run: a found build counts as sent")

    s = FakeStage(); s.host.error = URLError(.timedOut)
    await s.deploy(web)
    check(s.followed.isEmpty && s.said.count == 1 && s.said[0].error && s.said[0].reload && s.said[0].text != "failed",
          "deploy run: a lost answer with no build found is unclear, with Reload")
    check(s.sent.isEmpty && s.unclear == ["head111"], "deploy run: an unclear start is written down as unclear")

    s = FakeStage(); s.host.error = APIError(status: 403, message: "no")
    await s.deploy(web)
    check(s.said.map(\.text) == ["failed"] && !s.said[0].reload && s.sent.isEmpty && s.unclear.isEmpty, "deploy run: a clear no is the error itself")

    let back = RollbackTarget(id: "dpl_old", sha: "old")
    s = FakeStage()
    await s.rollback(web, to: back)
    s.host.rollbackId = "dep_back"
    await s.rollback(web, to: back)
    check(s.host.rolledBack == ["dpl_old", "dpl_old"] && s.followed == ["target dpl_old", "dep_back"], "rollback run: follows the new deploy, else the target")
    check(s.rolled == ["old", "old"], "rollback run: each sent rollback is written down")
    s = FakeStage(); s.host.error = URLError(.networkConnectionLost)
    await s.rollback(web, to: back)
    check(s.said.count == 1 && s.said[0].reload && s.rolled.isEmpty && s.unclear == ["old"], "rollback run: a lost answer is unclear")

    // The search after a lost answer: only a deploy from this attempt on, with 5 seconds between phone and server.
    let since = Date(timeIntervalSince1970: 1_800_000_000)
    Stub.reset()
    let v = Vercel(token: "t", team: nil, session: Stub.session)
    func vercelFound(_ created: Int) async -> String? {
        Stub.routes["/v6/deployments?projectId=prj_1&target=production&limit=3"] = (200, [:], #"{"deployments":[{"uid":"dpl_9","created":\#(created)}]}"#)
        return (try? await v.recentDeploy(web, since: since)) ?? nil
    }
    let near = await vercelFound(1_799_999_996_000), old = await vercelFound(1_799_999_990_000)
    check(near == "dpl_9" && old == nil, "recent deploy: Vercel, this attempt only")
    let api = PhoneProject(provider: .render, id: "srv_1", name: "api")
    let r = Render(key: "k", session: Stub.session)
    func renderFound(_ created: String) async -> String? {
        Stub.routes["/v1/services/srv_1/deploys?limit=3"] = (200, [:], #"[{"deploy":{"id":"dep_9","createdAt":"\#(created)"}}]"#)
        return (try? await r.recentDeploy(api, since: since)) ?? nil
    }
    let fresh = await renderFound("2027-01-15T07:59:56Z"), stale = await renderFound("2027-01-15T07:59:50Z")
    check(fresh == "dep_9" && stale == nil, "recent deploy: Render, this attempt only")
    Stub.reset()
}
