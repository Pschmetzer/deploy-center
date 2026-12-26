// Checks of ios/App/ChangeEvents.swift: what a background refresh tells. Called from main.swift.

import Foundation

func runChangeEventsChecks() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func project(_ id: String, _ state: String?, _ provider: ProviderKind = .vercel) -> PhoneProject {
        var p = PhoneProject(provider: provider, id: id, name: id)
        p.latestState = state
        p.latestAt = now
        return p
    }
    func ids(_ before: [PhoneProject], _ after: [PhoneProject], stale: Set<ProviderKind> = []) -> [String] {
        ChangeEvents.of(before: before, now: after, stale: stale, at: now).events.map(\.id)
    }
    let fine = project("a", "ready"), broke = project("a", "error")
    let key = fine.key
    check(ids([fine], [broke]) == ["failed:" + key], "change events: newly failed")
    check(ids([broke], [broke]).isEmpty, "change events: a known failure is not told again")
    var back = fine
    back.liveState = "ready"
    let recovered = ChangeEvents.of(before: [broke], now: [back], stale: [], at: now)
    check(recovered.events.map(\.id) == ["recovered:" + key] && recovered.recovered == [key], "change events: live again")

    let waits = DemoData.projects().first { $0.group == .waiting }!
    var was = PhoneProject(provider: waits.provider, id: waits.id, name: waits.name)
    was.latestState = "ready"
    was.latestAt = now
    check(ids([was], [waits]).contains("waiting:" + waits.key), "change events: newly waiting")
    check(!ids([waits], [waits]).contains("waiting:" + waits.key), "change events: already waiting is not new")

    check(ids([], [broke]).isEmpty, "change events: a provider without a state before tells nothing")
    check(ids([project("r", "ready", .render)], [broke]).isEmpty, "change events: another provider's rows do not count")
    check(ids([fine], [broke], stale: [.vercel]).isEmpty, "change events: rows that could not be read now tell nothing")

    let many = (1...5).map { ChangeEvents.Event("waiting:\($0)", "\($0)", "p\($0) waits") }
    check(ChangeEvents.summary(Array(many.prefix(3)), burst: 0, onCall: false, hideNames: false) == nil, "change events: up to three get a note each")
    let all = ChangeEvents.summary(many, burst: 0, onCall: false, hideNames: false)
    check(all != nil && all!.text.hasPrefix("p1 waits · p2 waits · p3 waits · ") && all!.text.contains("+2") && all!.hiddenBody == nil,
          "change events: more than three are one note with the rest counted")
    check(ChangeEvents.summary(Array(many.prefix(2)), burst: 0, onCall: false, hideNames: true) != nil, "change events: hidden names are one note")
    let failed = (1...2).map { ChangeEvents.Event("failed:\($0)", "\($0)", "p\($0) failed") }
    check(ChangeEvents.summary(failed, burst: 3, onCall: false, hideNames: false)?.hiddenBody?.contains("3") == true, "change events: a burst of failures is one note")
    check(ChangeEvents.summary(failed, burst: 0, onCall: true, hideNames: true) == nil, "change events: on call each failure stays its own")
}
