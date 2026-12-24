// App tests: round 17 (app), idea 5: which backend a queued frontend waits for. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_backend() {
    var front = item(.vercel); front.repo = "me/shop"
    var api = item(.render); api.repo = "me/shop"; api.kind = "web_service"
    var cron = item(.render); cron.repo = "me/shop"; cron.kind = "cron_job"
    var other = item(.render); other.repo = "me/blog"; other.kind = "web_service"
    let apiKey = Store.key(api)
    func wait(_ renders: [Item], f: Item = front, preview: Bool = false, queued: Set<String> = [], batch: Set<String> = []) -> String {
        QueueBlock.backend(for: f, preview: preview, renders: renders, queued: queued, batch: batch)?.kind ?? "nil"
    }
    expect("17-5 backend in the queue holds the frontend", wait([api], queued: [apiKey]), "web_service")
    var building = api; building.state = .running("building")
    expect("17-5 a building backend holds it", wait([building]), "web_service")
    var spelled = building; spelled.repo = "Me/Shop"
    expect("17-5 the hosts spell the repo differently", wait([spelled]), "web_service")
    expect("17-5 an idle backend does not", wait([api]), "nil")
    var cronBusy = cron; cronBusy.state = .running("building")
    expect("17-5 a cron job does not", wait([cronBusy]), "nil")
    var otherBusy = other; otherBusy.state = .running("building")
    expect("17-5 another repo does not", wait([otherBusy]), "nil")
    expect("17-5 a preview does not wait", wait([building], preview: true), "nil")
    var failed = api; failed.state = .failed("x")
    expect("17-5 failed in this run holds it", wait([failed], batch: [api.id]), "web_service")
    expect("17-5 an old failure does not", wait([failed]), "nil")
    expect("17-5 a backend waits for nothing", wait([building], f: building), "nil")
    expect("17-5 link title", QueueBlock.showTitle(api), L("Show \(Demo.mask(api.name)) first", "\(Demo.mask(api.name)) zuerst zeigen"))
}
