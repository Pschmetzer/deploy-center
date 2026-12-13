// IDEEN-33 app-extras.
import Foundation

@MainActor func suite_extras33_data() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("extras33-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let f = dir.appendingPathComponent("perf.json")
    try? Data("{\"shed\": true,".utf8).write(to: f)
    var c = QuitAppsConfig(); c.enabled = true
    expect("33 perf.json with a typo is not written", QuitApps.save(c, to: f), false)
    expect("33 perf.json with a typo stays", (try? String(contentsOf: f, encoding: .utf8)) ?? "", "{\"shed\": true,")
    try? Data("{\"shed\": true}".utf8).write(to: f)
    expect("33 perf.json is written", QuitApps.save(c, to: f), true)
    expect("33 perf.json keeps other keys", (try? String(contentsOf: f, encoding: .utf8))?.contains("\"shed\":true") ?? false, true)
    expect("33 helper plural", QuitApps.helpersStopped(1).contains("(s)") || QuitApps.helpersStopped(1) == QuitApps.helpersStopped(2), false)
}
