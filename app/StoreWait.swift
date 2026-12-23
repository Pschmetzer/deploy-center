// Deploy Center — The "why is this waiting?" line of a row and its button, gathered from the store (WaitReason).

import Foundation

extension Store {
    /// Why a waiting row still waits, if something known says so (see WaitReason).
    func waitReason(_ i: Item) -> String? { waitContext(i).flatMap(WaitReason.text) }
    /// The button that goes with the reason, if one helps.
    func waitFix(_ i: Item) -> (title: String, run: () -> Void)? {
        guard let fix = waitContext(i).flatMap(WaitReason.fix) else { return nil }
        return (fix.title, { [weak self] in self?.openSettings(fix.tab) })
    }
    private func waitContext(_ i: Item) -> WaitReason.Context? {
        guard i.hasNewCommits, i.state == .idle else { return nil }
        // The same rule as canLoad: Vercel needs its API too, not only the login.
        let keyOK: Bool? = doctor.map { i.platform == .vercel ? ($0.vercelLoggedIn && $0.vercelApi) : $0.renderKey }
        let f = freezeReply, speed = SpeedWatch.shared.status
        let guarded = teamApprovals[i.name] != nil ? i.name : i.id, approvals = teamApprovals[guarded]
        return .init(keyMissing: keyOK == false, observer: observer, freezeClosed: f?.closed == true, freezeReason: f?.reason,
                     queue: queueText(i), holdRule: WaitReason.holdRule(project: i.id, name: i.name, platform: i.platform, in: rulesConfig),
                     approvals: approvals, approvalRead: approvals == nil ? nil : approvalRead(guarded, head: i.headSha), opensAt: f?.closed == true ? f?.opensAt() : nil,
                     speedDeploys: speed?.on == true && speed?.deploy == true,
                     commitFailed: i.anyFailure && (i.latestSha == nil || i.latestSha == i.headSha))
    }
}
