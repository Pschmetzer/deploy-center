// App tests: an append counts the lines the script added and moves the oldest to the archive only past
// 550. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_journal_append() {
    let fm = FileManager.default
    Journal.flush()
    let before = try? Data(contentsOf: Journal.url)
    let archivesBefore = Set(Journal.archives(beside: Journal.url).map(\.lastPathComponent))
    let archiveData = Journal.archives(beside: Journal.url).map { ($0, try? Data(contentsOf: $0)) }
    defer {
        Journal.flush()
        for file in Journal.archives(beside: Journal.url) where !archivesBefore.contains(file.lastPathComponent) { try? fm.removeItem(at: file) }
        for (file, data) in archiveData { if let data { try? data.write(to: file) } }
        if let before { try? before.write(to: Journal.url) } else { try? fm.removeItem(at: Journal.url) }
    }
    func entry(_ name: String) -> JournalEntry { JournalEntry(at: Date(timeIntervalSince1970: 1_800_000_000), platform: "vercel", name: name, result: "live", seconds: 1, detail: nil) }
    func lines() -> Int { Journal.newlines(in: Journal.url, from: 0) ?? 0 }
    /// Lines as `deploys journal_add` writes them: appended to the file, past the app's own count.
    func script(_ count: Int) {
        guard let h = try? FileHandle(forWritingTo: Journal.url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        let text = (0..<count).map { "{\"at\":\"2027-01-15T08:00:00Z\",\"platform\":\"Vercel\",\"name\":\"s\($0)\",\"result\":\"started\"}\n" }.joined()
        try? h.write(contentsOf: Data(text.utf8))
    }
    // Twice from an empty file, the second line shorter: the app's count starts again at one.
    try? fm.createDirectory(at: Journal.dir, withIntermediateDirectories: true)
    try? Data().write(to: Journal.url)
    Journal.append(entry("a-long-name-so-that-the-next-file-is-shorter")); Journal.flush()
    try? Data().write(to: Journal.url)
    Journal.append(entry("b")); Journal.flush()
    script(548)
    Journal.append(entry("line-550")); Journal.flush()
    expect("append: 550 lines stay", lines(), 550)
    Journal.append(entry("line-551")); Journal.flush()
    expect("append: the 551st moves the oldest away", lines(), Journal.maxEntries)
    let text = (try? String(contentsOf: Journal.url, encoding: .utf8)) ?? ""
    expect("append: the newest stays", text.hasSuffix("\n") && (text.split(separator: "\n").last?.contains("line-551") ?? false), true)
    expect("append: nothing lost", Journal.load(limit: .max).filter { $0.name == "s0" }.count, 1)
}
