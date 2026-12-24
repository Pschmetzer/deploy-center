// An older answer never replaces a newer one, and a button waits while its action runs.
import Foundation

@MainActor func suite_stale_and_busy() {
    expect("details: a new live commit makes the shown list old", ProjectDetail.showsOlder(shown: "a|1|main", asked: "a|2|main"), true)
    expect("details: the same question again does not", ProjectDetail.showsOlder(shown: "a|1|main", asked: "a|1|main"), false)

    let s = try? JSONDecoder().decode(ControlSession.self, from: Data(#"{"session":"x1","folder":"shop","cwd":"/tmp/shop","state":"waiting","live":true,"stuck":false,"pending":false,"calls":[]}"#.utf8))
    if let s {
        expect("status: offered", SessionControlText.canAskStatus(s), true)
        expect("status: not while one is on its way", SessionControlText.canAskStatus(s, sending: ["x1"]), false)
    } else { expect("status: the session decodes", false, true) }

    let disk = DiskModel.shared, was = disk.clearing
    disk.clearing = "logs"
    expect("disk: no 'Free up space' while a folder is deleted", disk.freeBlocked, true)
    disk.clearing = was

    // The first read is slow and fails, the second answers at once: the list stays fresh.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("late-read-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let script = dir.appendingPathComponent("deploys")
    try? "#!/bin/bash\nif mkdir '\(dir.path)/first' 2>/dev/null; then sleep 1; echo slow >&2; exit 1; fi\necho '[]'\n".write(to: script, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    let oldScript = Tool.testPath
    Tool.testPath = script.path
    let store = SessionControlStore.shared
    store.window("late-read", open: true)
    defer { store.window("late-read", open: false); Tool.testPath = oldScript; try? FileManager.default.removeItem(at: dir) }
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    var finished = 0
    Task { await store.refresh(); finished += 1 }
    spin { FileManager.default.fileExists(atPath: dir.appendingPathComponent("first").path) }
    ToolShare.shared.outdate()   // as after a command that changes something: the second read starts its own call
    Task { await store.refresh(); finished += 1 }
    spin { finished == 2 }
    expect("sessions: both reads ended", finished, 2)
    expect("sessions: a late failure does not replace the newer list", store.failed ?? "fresh", "fresh")
}
