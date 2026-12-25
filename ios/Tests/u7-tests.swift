// Checks for the iPhone roadmap round: log excerpts and real log shapes, repository addresses, small pure rules.

import Foundation

@MainActor func u7Tests() {
    let log = ["compiling src/error.js", "console.error is patched", "0 errors so far"]
        + Array(repeating: "ok", count: 30) + ["src/a.ts(1,1): error TS2345: nope", "done"]
    let cut = LogMask.excerpt(log, before: 2, after: 5)
    check(cut.errorAt == 2 && cut.lines[2].contains("TS2345"), "excerpt: a clear error line wins over the word in a file name")
    check(LogMask.excerpt(["a", "Build failed"]).errorAt == 1, "excerpt: without a clear line any error word counts")

    check(RepoRef.parse("https://www.github.com/o/n/").github == "o/n" && RepoRef.parse("https://github.com/o/n.git/").github == "o/n"
              && RepoRef.parse("git@github.com:o/my.github.io.git").github == "o/my.github.io",
          "repo: www, a slash behind .git, and .git in the middle of a name")
    check(RepoRef.parse("git@bitbucket.org:t/n.git").otherHost == "Bitbucket", "repo: Bitbucket is named")

    var costly = DeploySnapshot.sample
    costly.weekUsd = 2
    let part = costly.filtered(platform: "Vercel", onlyFailed: false)
    check(costly.saving != nil && part.saving == nil && part.weekUsd == nil && costly.filtered(platform: nil, onlyFailed: false).saving != nil,
          "filtered widget: no total saving or cost beside one platform's rows")

    var linked = LinkedKeys()
    linked.vercel = "made-up"
    var later = linked
    later.version = LinkedKeys.schema + 1
    let read = { (k: LinkedKeys) in (try? JSONEncoder().encode(k)).flatMap(LinkedKeys.item) }
    check(read(linked) != nil && read(later) == nil, "iCloud keys: an item without a version is read, a newer format is left alone")

    let shared = PhoneProject(provider: .vercel, id: "p1", name: "atlas")
    check(shared.statusLine.hasPrefix("atlas: ") && shared.statusLine.hasSuffix(", Vercel"), "share: one project's line has name, state and host")

    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_798_200_000)
    check(MuteHour.tomorrow(from: noon, calendar: utc) == noon.addingTimeInterval(12 * 3600), "mute for today: until the start of tomorrow")
    let file = noon.addingTimeInterval(-60), old = noon.addingTimeInterval(-600)
    check(ListAge.of([shared], times: ["Vercel": old], fileDate: file) == old && ListAge.of([shared], times: [:], fileDate: file) == file,
          "list age: the oldest host, else the file")

    check(WaitingAuthors.line([]) == nil && WaitingAuthors.line(["ada", "ada", "bo"])?.hasSuffix("ada, bo") == true
              && WaitingAuthors.line(["ada", "bo", "cy", "di"])?.contains("1") == true, "deploy question: each author once, the rest counted")

    // A file that is there but cannot be read (here: a folder in its place) must not be overwritten with less.
    let kept = HistoryCache.url
    let unreadable = FileManager.default.temporaryDirectory.appendingPathComponent("ios-tests-unreadable-\(UUID().uuidString)")
    HistoryCache.clear()
    _ = HistoryCache.bytes    // the removal is done before the address changes
    try? FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
    HistoryCache.url = unreadable
    HistoryCache.forget()
    HistoryCache.save([], for: "one")
    check(HistoryCache.load("one") == nil, "history cache: an unreadable file is left alone")
    HistoryCache.url = kept
    HistoryCache.forget()
    try? FileManager.default.removeItem(at: unreadable)

    // Next.js, Vite and Docker lines with what must not be shown, and one endless line.
    let raw = ["[ 12:00:01 ] ▲ Next.js 15 build", "> cookie: session=abc123secretvalue; path=/", "Authorization: Bearer abcdefghijklmnop123456",
               "#8 [deps 3/4] RUN git clone https://user:hunter2pass@git.example.test/a.git", "vite v6 building for production…",
               String(repeating: "a.", count: 20_000)]
    let masked = LogMask.mask(raw) ?? []
    let all = masked.joined(separator: "\n")
    check(masked.count == raw.count && !all.contains("abc123secretvalue") && !all.contains("abcdefghijklmnop123456") && !all.contains("hunter2pass"),
          "log mask: cookie, bearer and URL password are gone")
    check(masked.allSatisfy { $0.count <= LogMask.maxLine + 40 }, "log mask: no line grows past the cap")
}
