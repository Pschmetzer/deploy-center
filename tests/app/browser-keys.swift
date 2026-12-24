// Browser window keys, the question before a saved login is deleted, and the saved Apple data. Fakes only, no keychain.
import AppKit
import Foundation

@MainActor func suite_browser_keys() {
    expect("browser key: ⌘W closes the tab", BrowserKey(characters: "w", modifiers: .command), BrowserKey.closeTab)
    expect("browser key: ⌘L is the address", BrowserKey(characters: "l", modifiers: .command), BrowserKey.address)
    expect("browser key: ⌘R reloads, caps lock or not", BrowserKey(characters: "R", modifiers: [.command, .capsLock]), BrowserKey.reload)
    expect("browser key: ⇧⌘R is another key", BrowserKey(characters: "r", modifiers: [.command, .shift]) == nil, true)
    expect("browser key: a plain w is typing", BrowserKey(characters: "w", modifiers: []) == nil, true)
    expect("browser key: ⌘Q stays the app's", BrowserKey(characters: "q", modifiers: .command) == nil, true)

    let store = FakeLogins()
    _ = store.save(host: "a.example.com", user: "ada", password: "p")
    let login = SavedLogin(host: "a.example.com", user: "ada")
    var asked = ""
    expect("remove login: no deletes nothing", BrowserLogins.remove(login, store: store) { t, m in asked = t + " " + m; return false }, false)
    expect("remove login: still there", store.list().count, 1)
    expect("remove login: the question names site and user", asked.contains("a.example.com") && asked.contains("ada"), true)
    expect("remove login: yes deletes", BrowserLogins.remove(login, store: store) { _, _ in true }, true)
    expect("remove login: gone", store.list().count, 0)
    let alone = BrowserLogins.removeQuestion(SavedLogin(host: "a.example.com", user: SavedLogin.passwordOnly), automatic: false)
    expect("remove login: the stand-in user is not named", alone.title.contains(SavedLogin.passwordOnly), false)
    expect("remove login: the automatic sign-in is mentioned", BrowserLogins.removeQuestion(login, automatic: true).text == alone.text, false)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("apple-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("apple.json"), key = dir.appendingPathComponent("AuthKey_ABCDE12345.p8")
    expect("apple: no file, no menu entry", AppleSetupState.saved(file) == nil, true)
    try? Data("{}".utf8).write(to: file)
    expect("apple: an empty file, no menu entry", AppleSetupState.saved(file) == nil, true)
    try? Data(#"{"teamId":"ABCDE12345"}"#.utf8).write(to: file)
    expect("apple: a team alone is incomplete", AppleSetupState.saved(file)?.ready, false)
    try? Data("x".utf8).write(to: key)
    try? Data("""
    {"teamId":"ABCDE12345","keyId":"ABCDE12345","issuerId":"00000000-0000-0000-0000-000000000000","keyPath":"\(key.path)"}
    """.utf8).write(to: file)
    expect("apple: all four and the key file are ready", AppleSetupState.saved(file)?.ready, true)
    try? FileManager.default.removeItem(at: key)
    expect("apple: without the key file not ready", AppleSetupState.saved(file)?.ready, false)
}
