// App tests: account suggestion, saved error patterns, first seen, fix PR text. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_r33_claude_logs() {
    func p(_ name: String, _ week: Double?, active: Bool = false, loggedIn: Bool = true) -> ClaudeProfile {
        ClaudeProfile(name: name, loggedIn: loggedIn, email: nil, plan: nil, active: active,
                      usage: week.map { .init(week: $0, resetsAt: nil) })
    }
    expect("most left wins", ClaudeProfile.suggestion([p("a", 0.1, active: true), p("b", 0.7), p("c", 0.2), p("d", 0.0, loggedIn: false), p("e", nil)])?.name ?? "", "c")
    expect("nothing with room", ClaudeProfile.suggestion([p("b", 1.0), p("e", nil)]) == nil, true)

    let d = UserDefaults(suiteName: testSuite("r33-patterns"))!
    d.removePersistentDomain(forName: testSuite("r33-patterns"))
    expect("too short is not saved", ErrorPatterns.remember(needle: "a", title: "x", command: "", d), false)
    ErrorPatterns.remember(needle: "Flux Capacitor Missing", title: "Flux", command: "make flux", d)
    expect("saved, lowercased, with its command", ErrorPatterns.custom(d).first.map { $0.needles.joined() + "|" + ($0.command ?? "") } ?? "", "flux capacitor missing|make flux")
    ErrorPatterns.forget("custom-flux capacitor missing", d)
    expect("forgotten", ErrorPatterns.custom(d).isEmpty, true)
    d.removePersistentDomain(forName: testSuite("r33-patterns"))

    let first = LogFirstSeen.update([:], signatures: ["s"], now: 1000)
    let later = LogFirstSeen.update(first, signatures: ["s"], now: 5000)
    expect("first seen stays", later["s"] ?? [], [1000.0, 5000.0])
    expect("long gone is dropped", LogFirstSeen.update(later, signatures: [], now: 5000 + 31 * 86400).isEmpty, true)

    expect("probe answer", ClaudeProbe.answered("noise\n{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}\n"), true)
    expect("setup flags a missing deploys", ClaudeProbe.setup(node: "/n/node", server: "/s/server.mjs", deploys: "/x/deploys", isExecutable: { _ in false }).ok, false)
    expect("setup accepts a runnable deploys", ClaudeProbe.setup(node: "/n/node", server: "/s/server.mjs", deploys: "/x/deploys", isExecutable: { _ in true }).ok, true)
    expect("no answer", ClaudeProbe.answered("{\"jsonrpc\":\"2.0\",\"method\":\"x\"}"), false)
    expect("repo short name", SessionLinks.short("acme/Atlas-Web") ?? "", "atlas-web")
    expect("unknown repo says nothing", SessionLinks.isLive(pr: 1, repo: "a/b", items: []) == nil, true)
    expect("speed demo has steps", SampleTour.speedDemo.count > 3, true)
}
