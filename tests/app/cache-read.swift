// App tests: the saved lists of the last run are read off the main thread. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_cache_read() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-cache-read-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let good = dir.appendingPathComponent("vercel.json"), bad = dir.appendingPathComponent("render.json")
    try? Data("[]".utf8).write(to: good)
    try? Data("not json".utf8).write(to: bad)
    let read = Store.decodeCache([(.vercel, good), (.render, bad)])
    expect("cache: a readable copy has its list and time", read.first?.list?.count == 0 && read.first?.at != nil, true)
    expect("cache: an unreadable copy is reported without a list", read.count == 2 && read[1].list == nil, true)
    expect("cache: a missing file has no entry", Store.decodeCache([(.vercel, dir.appendingPathComponent("none.json"))]).isEmpty, true)

    let now = Date()
    expect("team flag: not read again right after the start", Store.teamReadDue(last: now.addingTimeInterval(-30), now: now), false)
    expect("team flag: the hourly round reads it", Store.teamReadDue(last: now.addingTimeInterval(-3600), now: now), true)
}
