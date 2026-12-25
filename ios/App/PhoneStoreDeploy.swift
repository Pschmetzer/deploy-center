// Deploy Center for iPhone — The run of a deploy and of a rollback: role, team rules, Face ID, undo window, the call, and
// what happens when its answer gets lost. No UIKit: PhoneStore does the steps, ios/Tests checks their order with a fake.

import Foundation

/// The host calls of a deploy and a rollback.
protocol DeployClient: Sendable {
    func deploy(_ p: PhoneProject, clearCache: Bool) async throws -> String
    func recentDeploy(_ p: PhoneProject, since: Date) async throws -> String?
    /// The id of the deploy this made; nil when there is none to follow.
    func rollBack(_ p: PhoneProject, to target: String) async throws -> String?
}

extension Vercel: DeployClient {
    func deploy(_ p: PhoneProject, clearCache: Bool) async throws -> String { try await deploy(p) }
    /// Vercel moves the domain to the old deploy: there is no new one.
    func rollBack(_ p: PhoneProject, to target: String) async throws -> String? { try await rollback(p, to: target); return nil }
}

extension Render: DeployClient {
    func rollBack(_ p: PhoneProject, to target: String) async throws -> String? { try await rollback(p, to: target) }
}

/// The steps of a run: PhoneStore on the phone, a fake in ios/Tests.
@MainActor protocol DeployStage: AnyObject {
    var demo: Bool { get }
    var running: [String: String] { get set }
    var deployIds: [String: String] { get set }
    func say(_ text: String, error: Bool, project: String?, success: Bool, reload: Bool)
    func describe(_ error: Error, _ provider: ProviderKind) -> String
    func refusedByRole(_ a: Roles.Action, _ p: PhoneProject?, bulk: Int?) -> Bool
    func requireOnline(missed: [String]) -> Bool
    /// The list has a newer commit of <p> than the one that was asked about: says so (and asks again); the older one
    /// would go back over it.
    func movedOn(_ p: PhoneProject, askAgain: Bool) -> Bool
    /// Reads the branch once more before the question: true (and says so) when a commit came after the list was read.
    func headMoved(_ p: PhoneProject) async -> Bool
    func passGate(_ p: PhoneProject, _ kind: Policy.Kind, sha: String?, count: Int, message: String?, quiet: Bool) async -> DeployGate.Outcome?
    func authenticate(_ reason: String) async -> Bool
    /// The question for <p> was confirmed but Face ID was not: the note may offer to ask again.
    func offerRetry(_ p: PhoneProject)
    func waitOutUndo(_ p: PhoneProject) async -> Bool
    func deployClient(_ p: PhoneProject) async throws -> any DeployClient
    /// Confirmed: the call goes out now.
    func deployConfirmed(_ p: PhoneProject)
    func rollbackConfirmed(_ p: PhoneProject, to target: RollbackTarget)
    /// What the note says once a deploy is on its way. A run of several counts them instead ("3 of 5 started").
    func startedNote(_ p: PhoneProject, demo: Bool) -> String
    /// The host took the deploy; `p.headSha` is the commit that was sent.
    func deploySent(_ p: PhoneProject)
    func rollbackSent(_ p: PhoneProject, to target: RollbackTarget)
    /// The host refused it, or could not be asked at all.
    func rollbackFailed(_ p: PhoneProject)
    /// The request went out, its answer did not come back: it may or may not have started.
    func runUnclear(_ p: PhoneProject, sha: String?, detail: String)
    func followRun(_ p: PhoneProject, _ id: String, rollback: Bool, sha: String?) async
    func followTarget(_ p: PhoneProject, _ target: String, sha: String?, since: Date?) async
    func simulate(_ p: PhoneProject, _ start: String, _ done: String) async
}

extension DeployStage {
    func startedNote(_ p: PhoneProject, demo: Bool) -> String {
        demo ? L("Deploy started (demo).", "Deploy gestartet (Demo).") : L("Deploy of \(p.shownName) started.", "Deploy von \(p.shownName) gestartet.")
    }

    /// `clearCache` (Render only): the build skips the build cache. `gated`: the gate's outcome when a bulk deploy already
    /// asked it for this project (else it is asked here, before Face ID).
    func deploy(_ p: PhoneProject, authenticated: Bool = false, clearCache: Bool = false, gated: DeployGate.Outcome? = nil) async {
        // Taken before Face ID: a second tap meanwhile must not start a second build.
        guard running[p.key] == nil else { return }
        guard !movedOn(p, askAgain: !authenticated) else { return }
        guard !refusedByRole(.deploy, p, bulk: nil) else { return }
        running[p.key] = "starting"; defer { running[p.key] = nil; deployIds[p.key] = nil }
        // The demo deploys nothing: no device code needed (App Review devices may have none).
        // It waits out the undo window too, so "Undo" can be tried without risk.
        if demo {
            guard await waitOutUndo(p) else { return }
            await simulate(p, startedNote(p, demo: true), L("\(p.shownName) is live (demo).", "\(p.shownName) ist live (Demo).")); return
        }
        guard requireOnline(missed: [p.shownName]) else { return }
        // Not for a bulk deploy: it was asked once for all of them.
        if !authenticated, await headMoved(p) { return }
        // The team rules and approvals of deploy-center.json, before Face ID: a deploy that will be refused asks for nothing.
        let pass: DeployGate.Outcome
        if let gated { pass = gated } else {
            guard let o = await passGate(p, .deploy, sha: p.foreignRepo ? nil : p.headSha, count: 1, message: nil, quiet: false) else { return }
            pass = o
        }
        // Pinned: exactly the commit the gate checked (and that was approved) goes live, not a newer head.
        var target = p
        if let sha = pass.sha { target.headSha = sha }
        if !authenticated { guard await authenticate(L("Deploy \(p.shownName)", "\(p.shownName) deployen")) else { offerRetry(p); return } }
        guard await waitOutUndo(p) else { return }
        // Asked again right before the POST: the role may have changed while the question, Face ID or the undo wait ran.
        guard !refusedByRole(.deploy, p, bulk: nil) else { return }
        deployConfirmed(p)
        let client: any DeployClient
        do { client = try await deployClient(p) } catch { say(describe(error, p.provider), error: true, project: nil, success: false, reload: false); return }
        let started = Date()
        do {
            let id = try await client.deploy(target, clearCache: clearCache)
            say(startedNote(p, demo: false), error: false, project: nil, success: false, reload: false)
            deploySent(target)
            await followRun(p, id, rollback: false, sha: nil)
        } catch let e where deployMayHaveStarted(e) {
            // The request may have arrived although its answer did not (a lost connection, a 502 or 504 from a gateway):
            // look before calling it failed, so a second tap does not start a second build.
            if let id = try? await client.recentDeploy(p, since: ServerClock.server(started)) {
                _ = startedNote(p, demo: false)   // counted in a run of several; this note says more than the count
                say(L("The answer got lost, but a deploy of \(p.shownName) runs. Following it.",
                      "Die Antwort ging verloren, aber ein Deploy von \(p.shownName) läuft. Er wird verfolgt."), error: false, project: nil, success: false, reload: false)
                deploySent(target)
                await followRun(p, id, rollback: false, sha: nil)
            } else {
                // Not "try again": the build may run all the same, and a second tap would start a second one.
                runUnclear(target, sha: target.headSha, detail: "Deploy: the answer got lost")
                say(L("Unclear whether the deploy of \(p.shownName) started. Check its history first.",
                      "Unklar, ob der Deploy von \(p.shownName) gestartet ist. Prüfe zuerst den Verlauf."), error: true, project: p.key, success: false, reload: true)
            }
        } catch { say(describe(error, p.provider), error: true, project: nil, success: false, reload: false) }
    }

    func rollback(_ p: PhoneProject, to target: RollbackTarget) async {
        guard running[p.key] == nil else { return }
        guard !refusedByRole(.rollback, p, bulk: nil) else { return }
        running[p.key] = "rollback"; defer { running[p.key] = nil; deployIds[p.key] = nil }
        // A rollback weighs at least as much as a deploy: it waits out the undo window too.
        if demo {
            guard await waitOutUndo(p) else { return }
            await simulate(p, L("Rolling back (demo).", "Wird zurückgerollt (Demo)."), L("Rolled back (demo).", "Zurückgerollt (Demo).")); return
        }
        guard requireOnline(missed: []) else { return }
        // rollbackPolicy of deploy-center.json (off, or approvals of the commit it goes back to), before Face ID.
        guard await passGate(p, .rollback, sha: target.sha, count: 1, message: target.title, quiet: false) != nil else { return }
        guard await authenticate(L("Roll back \(p.shownName)", "\(p.shownName) zurückrollen")) else { return }
        guard await waitOutUndo(p) else { return }
        guard !refusedByRole(.rollback, p, bulk: nil) else { return }
        rollbackConfirmed(p, to: target)
        let client: any DeployClient
        do { client = try await deployClient(p) } catch { rollbackFailed(p); say(describe(error, p.provider), error: true, project: nil, success: false, reload: false); return }
        do {
            let id = try await client.rollBack(p, to: target.id)
            rollbackSent(p, to: target)
            say(L("\(p.shownName) is rolling back.", "\(p.shownName) wird zurückgerollt."), error: false, project: nil, success: false, reload: false)
            if let id { await followRun(p, id, rollback: true, sha: target.sha) } else {
                // No id to follow: wait until the old deploy or commit is live (Render builds it anew), at most 5 minutes.
                await followTarget(p, target.id, sha: target.sha, since: nil)
            }
        } catch let e where deployMayHaveStarted(e) {
            runUnclear(p, sha: target.sha, detail: "Rollback: the answer got lost")
            say(L("Unclear whether the rollback of \(p.shownName) started. Check its history first.",
                  "Unklar, ob der Rollback von \(p.shownName) gestartet ist. Prüfe zuerst den Verlauf."), error: true, project: p.key, success: false, reload: true)
        } catch { rollbackFailed(p); say(describe(error, p.provider), error: true, project: nil, success: false, reload: false) }
    }
}
