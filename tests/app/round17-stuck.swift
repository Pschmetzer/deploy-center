// App tests: round 17 (app), idea 4: the "Stuck?" hint. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_stuck() {
    // 4: "Stuck?" after twice the usual time, also before the build.
    do {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func stuck(_ s: RunState, _ secs: Double, _ usual: Int?) -> Bool {
            StuckHint.maybeStuck(s, startedAt: t0, usualMinutes: usual, now: t0.addingTimeInterval(secs))
        }
        expect("17-4 building, under twice the usual", stuck(.running("building"), 500, 5), false)
        expect("17-4 building, past twice the usual", stuck(.running("building"), 601, 5), true)
        expect("17-4 starting, past twice the usual", stuck(.starting, 241, 2), true)
        expect("17-4 starting, no usual time: ten minutes", stuck(.starting, 601, nil), true)
        expect("17-4 starting, no usual time: not yet", stuck(.starting, 500, nil), false)
        expect("17-4 initializing counts as before the build", stuck(.running(DeployState.running("initializing")), 601, nil), true)
        expect("17-4 building without a usual time: no guess", stuck(.running("building"), 5000, nil), false)
        expect("17-4 queued in this app is no deploy yet", stuck(.queued, 5000, 1), false)
        expect("17-4 a zero usual time counts as one minute", stuck(.running("building"), 100, 0), false)
        expect("17-4 no start time", StuckHint.maybeStuck(.starting, startedAt: nil, usualMinutes: 1, now: t0), false)
    }
}
