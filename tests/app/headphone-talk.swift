// App tests: talking to the chat with the headphone button (app/HeadphoneTalk.swift). Called from tests/app/main.swift.

import AVFoundation
import CryptoKit

@MainActor func suite_headphone_talk() {
    var h = TalkText.Heard()
    h.take("Fix the", pause: 0.2); h.take("Fix the login page", pause: 0.3)
    expect("spoken grows", h.text, "Fix the login page")
    h.take("and", pause: 2); h.take("and the footer", pause: 0.3)
    expect("spoken keeps the words before a pause", h.text, "Fix the login page and the footer")
    h.take("Fix the login page and the footer.", pause: 0.3)
    expect("spoken takes the whole text once", h.text, "Fix the login page and the footer.")
    var c = TalkText.Heard()
    c.take("Web chop is", pause: 0.2); c.take("Webshop is down", pause: 0.2)
    expect("spoken correction is no new sentence", c.text, "Webshop is down")

    let a = Spoken.split("This puts two changes live.\nACTION deploy web-shop")
    expect("spoken action", "\(a.text)|\(a.action?.verb ?? "")|\(a.action?.project ?? "")", "This puts two changes live.|deploy|web-shop")
    for bad in ["ACTION deploy --all", "ACTION delete shop", "ACTION deploy a b", "ACTION deploy shop\nand more", "Say ACTION deploy shop"] {
        expect("spoken no action: \(bad)", Spoken.split(bad).action == nil ? "none" : "action", "none")
    }
    expect("spoken plain", TalkText.plain("**Done**: [the request](https://example.com/1)\n- one `x`"), "Done : the request\none x")
    expect("spoken cut at a sentence", TalkText.plain("One two. Three four five.", limit: 14), "One two.")
    expect("spoken silence is a sound", (try? AVAudioPlayer(data: TalkText.silence)).map { String($0.duration) } ?? "unreadable", "1.0")

    let key = P256.Signing.PrivateKey(), now = 1_800_000_000
    let said = TalkSay(session: "s1", n: 2, at: now, text: "How is the shop?", lang: "en-US")
    let sealed = (try? said.envelope(key)) ?? Data()
    func opened(_ d: Data, _ session: String = "s1", _ k: P256.Signing.PublicKey? = nil, after: Int = 1, now t: Int = 1_800_000_010) -> String {
        TalkSay.open(d, session: session, key: k ?? key.publicKey, after: after, now: t)?.text ?? "refused"
    }
    expect("say opens", opened(sealed), "How is the shop?")
    expect("say of another session", opened(sealed, "s2"), "refused")
    expect("say with another key", opened(sealed, "s1", P256.Signing.PrivateKey().publicKey), "refused")
    expect("say twice", opened(sealed, after: 2), "refused")
    expect("say too old", opened(sealed, now: now + 301), "refused")
    expect("say changed", opened(Data(String(decoding: sealed, as: UTF8.self).replacingOccurrences(of: "shop", with: "bank").utf8)), "refused")
    expect("talk key there and back", TalkSay.key(TalkSay.text(key.publicKey))?.rawRepresentation == key.publicKey.rawRepresentation ? "same" : "other", "same")
    expect("talk key has the shape talk.open wants", RemoteCommand.shapeOK("key", TalkSay.text(key.publicKey)) ? "ok" : "no", "ok")
    var f = TalkFeed(session: "s1")
    for i in 1...25 { f.add("line \(i)", lang: "en-US", answer: false, now: now) }
    expect("feed keeps the last ones", "\(f.lines.count) \(f.new(after: 23).map(\.text))", #"20 ["line 24", "line 25"]"#)
    expect("voice of a German title", TalkVoice.language(of: "Die Anmeldung im Laden reparieren", otherwise: "en-US"), "de-DE")
    expect("voice of an English title", TalkVoice.language(of: "A session waits for your answer", otherwise: "de-DE"), "en-US")
    expect("voice of one word", TalkVoice.language(of: "Shop", otherwise: "de-DE"), "de-DE")

    var w = ButtonWatch()
    let t0 = Date(timeIntervalSince1970: 0)
    func watch(_ s: Double, _ on: Bool, _ busy: Bool) -> String { w.take(headphones: on, busy: busy, now: t0.addingTimeInterval(s)) ? "take" : "-" }
    expect("button: none without headphones", watch(0, false, false), "-")
    expect("button: taken when headphones come", watch(10, true, false), "take")
    expect("button: once is enough", watch(20, true, false) + watch(200, true, false), "--")
    expect("button: left to the music", watch(210, true, true), "-")
    expect("button: a short pause is the music's", watch(220, true, false) + watch(270, true, false), "--")
    expect("button: back after a quiet minute", watch(280, true, false), "take")
    expect("button: music while they connect", watch(290, false, false) + watch(300, true, true) + watch(310, true, false) + watch(370, true, false), "---take")
}
