// App tests: the store's part of backlog G. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_backlog_g_store() {
    expect("403 for a rate limit is no login failure", Store.isAuthFailure("HTTP 403: API rate limit exceeded"), false)
    expect("a plain 403 still is", Store.isAuthFailure("Render GET /services -> HTTP 403"), true)

    let now = Date(timeIntervalSince1970: 100_000)
    let live = Store.liveUnsure(["render/a": 100_000 - 60, "render/b": 100_000 - 3600], now: now)
    expect("an unsure start holds only for its ten minutes", live.keys.sorted(), ["render/a"])

    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
    let old = try? dec.decode(Store.Message.self, from: Data(#"{"date":"2026-12-01T10:00:00Z","text":"x","ok":true}"#.utf8))
    expect("a message saved without an id still reads", old?.text ?? "nil", "x")
    let m = Store.Message(date: now, text: "y", ok: false)
    let again = (try? enc.encode(m)).flatMap { try? dec.decode(Store.Message.self, from: $0) }
    expect("a message keeps its id", again?.id == m.id, true)
}
