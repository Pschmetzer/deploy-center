// The Focus filter: which notifications it lets through, how long a rule holds, and its label.
import Foundation

func suite_focus_filter() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let chosen = FocusRule(keys: ["vercel/atlas", "render/srv-1"], failuresOnly: false, since: now)
    expect("focus: a chosen project comes", chosen.allows(key: "vercel/atlas", failed: false), true)
    expect("focus: another project stays away", chosen.allows(key: "vercel/nova", failed: false), false)
    expect("focus: even its failure", chosen.allows(key: "vercel/nova", failed: true), false)
    expect("focus: a broken live site always gets through", chosen.allows(key: "vercel/nova", failed: true, urgent: true), true)
    expect("focus: a note about no project comes", chosen.allows(key: nil, failed: false), true)

    let failures = FocusRule(keys: [], failuresOnly: true, since: now)
    expect("focus: only failures, a failure comes", failures.allows(key: "vercel/nova", failed: true), true)
    expect("focus: only failures, a success stays away", failures.allows(key: "vercel/nova", failed: false), false)
    expect("focus: only failures, a note about no project stays away", failures.allows(key: nil, failed: false), false)
    let both = FocusRule(keys: ["vercel/atlas"], failuresOnly: true, since: now)
    expect("focus: both, the chosen project's failure comes", both.allows(key: "vercel/atlas", failed: true), true)
    expect("focus: both, its success stays away", both.allows(key: "vercel/atlas", failed: false), false)

    // Stored while the Focus is on, removed when it ends (nothing chosen), and over after a day.
    let d = UserDefaults(suiteName: "focus-test-\(UUID().uuidString)")!
    expect("focus: no rule at first", FocusRule.current(d, now: now) == nil, true)
    FocusRule.store(chosen, d)
    expect("focus: the stored rule holds", FocusRule.current(d, now: now.addingTimeInterval(3600)) == chosen, true)
    expect("focus: after a day it is over", FocusRule.current(d, now: now.addingTimeInterval(FocusRule.maxAge + 1)) == nil, true)
    FocusRule.store(FocusRule(keys: [], failuresOnly: false, since: now), d)
    expect("focus: the Focus ended, the rule is gone", d.data(forKey: FocusRule.defaultsKey) == nil, true)
    FocusRule.store(failures, d)
    FocusRule.store(nil, d)
    expect("focus: none removes it too", FocusRule.current(d, now: now) == nil, true)
    d.set(Data("not json".utf8), forKey: FocusRule.defaultsKey)
    expect("focus: an unreadable rule is none", FocusRule.current(d, now: now) == nil, true)

    // The label in Settings and in the Focus settings.
    expect("focus: label, projects", chosen.summary, L("Only 2 projects", "Nur 2 Projekte"))
    expect("focus: label, one project", FocusRule(keys: ["a/b"], since: now).summary, L("Only 1 project", "Nur 1 Projekt"))
    expect("focus: label, failures", failures.summary, L("Only failures", "Nur Fehler"))
    expect("focus: label, failures of projects", FocusRule(keys: ["a/b", "c/d", "e/f"], failuresOnly: true, since: now).summary,
           L("Only failures of 3 projects", "Nur Fehler von 3 Projekten"))
}
