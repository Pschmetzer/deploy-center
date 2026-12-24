// A failed build during a provider's problem says so and is named again afterwards. All names are made up.

import Foundation

@MainActor func suite_outage_note() {
    let issues = ["Vercel: Elevated errors", "GitHub: Partial outage"]
    expect("outage: the host's own", Store.outage(in: issues, platform: .vercel, repo: "me/app") ?? "none", "Vercel")
    expect("outage: else the git host's", Store.outage(in: issues, platform: .render, repo: "me/app") ?? "none", "GitHub")
    expect("outage: GitHub is nothing to a GitLab repo", Store.outage(in: issues, platform: .render, repo: "gitlab.com/me/app") ?? "none", "none")

    Tool.testRunner = { _ in throw ToolError(message: "not in this test") }
    defer { Tool.testRunner = nil }
    let st = Store()
    func row(_ id: String) -> Item { Item(id: id, name: id, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil) }
    st.items[.vercel] = [row("shop-out"), row("shop-fine"), row("shop-again")]
    st.providerIssues = ["Vercel: Elevated errors"]
    st.set(.vercel, "shop-again", .failed("boom"))
    st.set(.vercel, "shop-again", .done(nil))
    st.set(.vercel, "shop-out", .failed("boom"))
    var text = ""
    if case .failed(let m) = st.items[.vercel]![0].state { text = m }
    expect("outage: the row names the provider", text.hasPrefix("boom") && text.contains("Vercel"), true)
    expect("outage: and the message too", st.messages.first?.text.contains(text) ?? false, true)
    st.providerIssues = []
    st.set(.vercel, "shop-fine", .failed("boom"))
    expect("outage: without one the text stays", "\(st.items[.vercel]![1].state)", "\(RunState.failed("boom"))")
    st.announceOutageOver(["GitHub"])
    expect("outage: another provider's page says nothing", st.messages.first?.text.contains("shop-out") ?? false, false)
    st.announceOutageOver(["Vercel"])
    let over = st.messages.first
    expect("outage over: names what failed meanwhile",
           (over?.ok ?? false) && (over?.text.contains("shop-out") ?? false) && !(over?.text.contains("shop-fine") ?? true), true)
    expect("outage over: not what went out since", over?.text.contains("shop-again") ?? true, false)
    st.announceOutageOver(["Vercel"])
    expect("outage over: said once", st.messages.first?.id == over?.id, true)
}
