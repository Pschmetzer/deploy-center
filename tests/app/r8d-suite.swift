// Round r8d: reading build logs a few at a time. All names are made up; no real call goes out (Tool.testRunner).

import Foundation

@MainActor private final class FakeVoice: Voice {
    var voiceOver = false
    var speaking = false
    var said: [String] = []
    func announce(_ text: AttributedString) { said.append("announce " + String(text.characters)) }
    func speak(_ text: String, language: String) { said.append("\(language) \(text)"); speaking = true }
    func cutOff() { said.append("cut"); speaking = false }
}

@MainActor func suite_r8d() {
    var keys = LinkedKeys(); keys.vercel = "x"
    expect("iPhone: which keys were sent", PhoneLinkModel.sentLine(keys), "Vercel ✓  Render –  GitHub –")
    let made = Date(timeIntervalSince1970: 1_000_000)
    let rows = PhoneLinkModel.keyRows(hasVercel: true, vercel: made, render: nil, github: .gh, githubSaved: nil)
    expect("iPhone: a row per provider", rows.map(\.name), ["Vercel", "Render", "GitHub"])
    expect("iPhone: the date it was saved", rows[0].state.contains("1970"), true)
    expect("iPhone: no key here, still listed", rows[1].state, L("Not saved on this Mac", "Auf diesem Mac nicht gespeichert"))
    expect("iPhone: revoke pages", rows.map(\.revoke.absoluteString),
           ["https://vercel.com/account/tokens", "https://dashboard.render.com/u/settings#api-keys", "https://github.com/settings/applications"])
    expect("iPhone: an own GitHub token is revoked among the tokens",
           PhoneLinkModel.keyRows(hasVercel: false, vercel: nil, render: nil, github: .own, githubSaved: nil)[2].revoke.path, "/settings/personal-access-tokens")
    expect("token check: the account", (try? VercelTokenCheck.name(status: 200, body: Data(#"{"user":{"username":"acme"}}"#.utf8))) ?? "-", "acme")
    expect("token check: refused", (try? VercelTokenCheck.name(status: 403, body: Data("{}".utf8))) ?? "-", "-")

    let fake = FakeVoice(), real = Speech.voice
    Speech.voice = fake
    defer { Speech.voice = real }
    fake.voiceOver = true
    Speech.say("summary")
    fake.voiceOver = false
    Speech.say("done", priority: .low)
    Speech.say("failed", priority: .high)
    Speech.next()
    fake.speaking = false
    Speech.next()
    let lang = isGerman ? "de-DE" : "en-US"
    expect("speech: VoiceOver announces; a failure cuts in", fake.said, ["announce summary", "\(lang) done", "cut", "\(lang) failed"])

    Tool.testRunner = { args in
        if args.last == "bad" { throw CocoaError(.fileReadUnknown) }
        return Data("log of \(args.last ?? "")".utf8)
    }
    defer { Tool.testRunner = nil }
    var got: [String?]?
    Task { @MainActor in got = await LogRead.all([["a"], ["bad"], ["c"], ["d"], ["e"], ["f"]], limit: 2) }
    let end = Date().addingTimeInterval(5)
    while got == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    expect("log read: in order, a failure is nil", got?.map { $0 ?? "-" } ?? [], ["log of a", "-", "log of c", "log of d", "log of e", "log of f"])
}
