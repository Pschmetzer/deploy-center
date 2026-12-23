// Demo mode leak test: with demo mode on, the text sources that carry a project's name (the toast and message
// from `say`, `confirmMarks`, the row's spoken line) must not show the real names. All names here are made up.

import Foundation

@MainActor func suite_demo_leak() {
    var it = Item(id: "quokka-shop", name: "quokka-shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    it.repo = "zebra-corp/quokka-shop"; it.domain = "quokka-shop.example"
    let secrets = ["quokka-shop", "zebra-corp", "quokka-shop.example"]
    func leaks(_ text: String) -> [String] { secrets.filter { text.localizedCaseInsensitiveContains($0) } }

    let st = Store()
    st.items[.vercel] = [it]
    st.notes[Store.key(it)] = "ask zebra-corp before shipping quokka-shop"
    UserDefaults.standard.set(true, forKey: "demoMode")
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))   // the KVO-kept demo flag can lag a write by a moment
    defer { UserDefaults.standard.removeObject(forKey: "demoMode"); RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
    expect("leak: demo mode is on", Demo.on, true)

    // `say`: the toast and the line in the messages.
    st.say("quokka-shop is live", "zebra-corp/quokka-shop built in 40 s", ok: true, key: Store.key(it))
    expect("leak: say, toast", leaks(st.toast?.text ?? ""), [])
    expect("leak: say, message", leaks(st.messages.first?.text ?? ""), [])
    expect("leak: say keeps the sentence", (st.messages.first?.text ?? "").contains("is live"), true)

    // The deploy question's marks: the name and the person's note.
    let marks = st.confirmMarks([it])
    expect("leak: confirmMarks", leaks(marks), [])
    expect("leak: confirmMarks keeps the note's words", marks.contains("before shipping"), true)

    // The standing helpers every text source goes through.
    expect("leak: scrub", leaks(Demo.scrub("see zebra-corp/quokka-shop and quokka-shop.example", items: [it])), [])
    expect("leak: mask", leaks(Demo.mask("quokka-shop")), [])
}
