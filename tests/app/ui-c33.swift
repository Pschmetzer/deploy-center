// IDEEN-33 welle2: settings search, "Try it", local checkouts, Claude links, language notice.

import Foundation

func suite_ui_c33() {
    expect("settings search: a word of another language", SettingsSearch.matches("Ruhezeit").first?.anchor ?? "-", "notifications")
    expect("settings search: every word must fit", "\(SettingsSearch.matches("speed zzz").count) \(SettingsSearch.matches("  ").count)", "0 0")
    expect("try it: the place of a line", "\(WhatsNewTry.place(for: "- Mac app, speed mode: the capsule") == .settings(.deploy, "speed"))", "true")
    expect("try it: nothing for other parts", "\(WhatsNewTry.place(for: "- iPhone app: disk") == nil) \(WhatsNewTry.place(for: "Disk text") == nil)", "true true")
    let cfg = "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = git@github.com:Acme/Shop.git\n\tfetch = x\n"
    expect("local checkout: the origin url", LocalCheckout.originURL(cfg) ?? "-", "git@github.com:Acme/Shop.git")
    expect("local checkout: by repo, any case", LocalCheckout.path(for: "acme/shop", in: ["acme/shop": "/tmp/shop"]) ?? "-", "/tmp/shop")
    expect("local checkout: no repo", LocalCheckout.path(for: nil, in: ["acme/shop": "/tmp/shop"]) ?? "-", "-")
    expect("claude link: query characters are encoded", ClaudeLink.url(prompt: "a&b c?")?.absoluteString ?? "-", "claude://code/new?q=a%26b%20c%3F")
    expect("language notice: once, when they differ",
           "\(LanguageNotice.due(shown: false, running: .en, mac: .de)) \(LanguageNotice.due(shown: true, running: .en, mac: .de)) \(LanguageNotice.due(shown: false, running: .de, mac: .de))",
           "true false false")
}

func suite_ui_c33_belongs() {
    let dir = NSTemporaryDirectory() + "ui-c33-" + UUID().uuidString
    try? FileManager.default.createDirectory(atPath: dir + "/.git", withIntermediateDirectories: true)
    try? "[remote \"origin\"]\n url = https://github.com/acme/shop.git\n".write(toFile: dir + "/.git/config", atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: dir) }
    expect("idle folder: names its project", "\(LocalCheckout.belongs(folder: dir, projects: [("shop", "Acme/Shop", "shop.example.com")])?.contains("shop.example.com") == true)", "true")
    expect("idle folder: any other folder says nothing", "\(LocalCheckout.belongs(folder: dir, projects: [("x", "acme/other", nil)]) == nil)", "true")
}
