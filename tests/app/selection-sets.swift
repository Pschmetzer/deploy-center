// App tests: selection-sets. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_selection_sets() {
    // Named selection sets across platforms: saved by name, ticked from the palette, never deployed by themselves.
    let suite = testSuite("dc.test.selectionSets")
    guard let d = UserDefaults(suiteName: suite) else { return }
    d.removePersistentDomain(forName: suite)
    defer { d.removePersistentDomain(forName: suite) }

    expect("sets: nothing saved yet", SelectionSets.load(defaults: d).isEmpty, true)
    expect("sets: an empty name is refused", SelectionSets.save(name: "  ", keys: ["vercel/app"], defaults: d), false)
    expect("sets: no projects is refused", SelectionSets.save(name: "Shop", keys: [], defaults: d), false)
    expect("sets: saved", SelectionSets.save(name: "  Shop   komplett ", keys: ["render/srv-1", "vercel/app", "vercel/app"], defaults: d), true)
    expect("sets: name tidied, keys unique and sorted",
           SelectionSets.load(defaults: d).map { "\($0.name)=\($0.keys.joined(separator: ","))" }, ["Shop komplett=render/srv-1,vercel/app"])
    SelectionSets.save(name: "shop KOMPLETT", keys: ["vercel/app"], defaults: d)
    expect("sets: the same name in another case replaces", SelectionSets.load(defaults: d).map(\.keys), [["vercel/app"]])
    SelectionSets.remove(name: "Shop komplett", defaults: d)
    expect("sets: removed", SelectionSets.load(defaults: d).isEmpty, true)

    // Ticking: deployable, visible, not running; the rest is counted as skipped.
    let st = Store()
    let a = item(.vercel), b = item(.render)
    var running = Item(id: "run", name: "run", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    running.state = .running("building")
    let hiddenRow = Item(id: "hid", name: "hid", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    st.items[.vercel] = [a, running, hiddenRow]
    st.items[.render] = [b]
    st.hidden = [Store.key(hiddenRow)]
    let set = SelectionSets.Set(name: "Shop", keys: [Store.key(a), Store.key(b), Store.key(running), Store.key(hiddenRow), "vercel/gone"])
    let r = st.applySelectionSet(set)
    expect("sets: two ticked, three skipped", "\(r.ticked) \(r.skipped)", "2 3")
    expect("sets: the ticks are across platforms", st.selectedKeys.sorted(), [Store.key(a), Store.key(b)].sorted())
    expect("sets: a second tick changes nothing", st.applySelectionSet(set).ticked, 2)

    // "Deploy repo …" replaces the ticks for one question; Cancel puts the old ones back.
    st.clearSelection(.vercel)
    let before = st.tickMemory()
    st.clearSelection(.render)
    st.applySelectionSet(SelectionSets.Set(name: "repo", keys: [Store.key(a)]))
    st.restoreTicks(before)
    expect("sets: the ticks from before the repo question come back", st.selectedKeys, [Store.key(b)])
}

@MainActor func suite_row_drag() {
    // A dragged row: the key for the group chips, the line and a select link for a text field.
    let i = item(.vercel)
    let d = RowDrag.make(i)
    expect("drag: the key is the row key", d.key, Store.key(i))
    expect("drag: the text is the line and a select link", d.text.hasPrefix(DeployConfirm.line(i, platform: true) + "\ndeploycenter://select?project=vercel:app"), true)
    expect("drag: the link is one DeepLink reads", RowDrag.link(i).flatMap(URL.init(string:)).flatMap(DeepLink.action).map { "\($0.kind) \($0.project)" }, "select vercel:app")
    UserDefaults.standard.set(true, forKey: "demoMode")
    expect("drag, demo mode: no link with the real name", RowDrag.link(i) == nil && !RowDrag.make(i).text.contains("deploycenter"), true)
    UserDefaults.standard.removeObject(forKey: "demoMode")
}
