// Checks for the build log screen's logic (docs/IDEEN-74-ios-ui.md, part B, BuildLogView). Called once from main.swift.

import Foundation

func runUI74BuildLogChecks() {
    do {
        let log = LogLines(lines: (0..<14).map { "step \($0)" } + ["Error: boom", "----", "done"], errorAt: 14)
        let blocks = LogLines.spokenBlocks(Array(log.lines.indices), kinds: log.kinds, size: 10)
        check(blocks == [Array(0..<10), Array(10..<14), [14], [15], [16]], "build log blocks: at most ten, error and last line alone")
        check(LogLines.spokenBlocks([0, 1, 5, 6, 16], kinds: log.kinds) == [[0, 1], [5, 6], [16]], "build log blocks: a gap starts a new block")
        check(LogLines.spokenBlocks([0, 1, 2, 3], kinds: log.kinds, hits: [1]) == [[0], [1], [2], [3]], "build log blocks: a search hit stands alone")
        check(LogLines.spokenBlocks([], kinds: log.kinds).isEmpty, "build log blocks: an empty log")
        check(log.spoken([15, 16]).hasSuffix("done"), "build log blocks: the lines are read after their numbers")
        check(!log.spoken([15, 16]).contains("----"), "build log blocks: no dashes")
    }
    // The error line found again in the whole log: the one with the same lines around it, not an earlier repeat.
    let full = ["start", "Build failed", "retry", "a", "b", "Build failed", "c", "d"]
    check(LogLines.fullIndex(excerpt: ["a", "b", "Build failed", "c"], errorAt: 2, in: full) == 5, "buildlog: the error's place in the whole log by its neighbours")
    check(LogLines.fullIndex(excerpt: ["x", "Build failed"], errorAt: 1, in: full) == 1, "buildlog: no matching neighbours falls back to the first equal line")
    check(LogLines.fullIndex(excerpt: ["a"], errorAt: nil, in: full) == nil && LogLines.fullIndex(excerpt: ["a"], errorAt: 3, in: full) == nil, "buildlog: no error, no place")
    check(LogLines.fullIndex(excerpt: ["ld start", "boom error"], errorAt: 1, in: ["start", "boom error"]) == 1, "buildlog: a first line cut by the 60,000 characters still fits")

    let log = BuildLog(lines: ["a", "b", "Build failed", "c"], errorAt: 2, full: full.joined(separator: "\n"))
    let ex = LogLines.make(log, whole: false), all = LogLines.make(log, whole: true)
    check(ex.lines.count == 4 && ex.errorAt == 2 && all.lines == full && all.errorAt == 5, "buildlog: excerpt and whole log with their error line")
    check(LogLines.make(BuildLog(lines: ["x"], errorAt: 9), whole: true).errorAt == nil, "buildlog: an error index outside the lines is dropped")
    check(all.kinds[1] == .error && all.kinds[0] == .plain, "buildlog: lines classified once")
    check(LogLines(lines: ["warning: old api", "ok"], errorAt: nil).kinds == [.warning, .plain], "buildlog: a warning line")
    check(all.counts.errors == 2 && all.errorLines == [1, 5], "buildlog: counts from the lines shown")
    check(all.nextError(after: nil) == 1 && all.nextError(after: 1) == 5 && all.nextError(after: 5) == 1, "buildlog: next error line, round again")
    check(LogLines(lines: ["ok"], errorAt: nil).nextError(after: nil) == nil, "buildlog: no error line, nowhere to go")

    check(LogLines.decorative("-----") && LogLines.decorative("│ ─ │") && !LogLines.decorative("--- step 2") && !LogLines.decorative(""), "buildlog: symbol lines are decoration")
    let stamped = "12:01:02.345 Installing"
    check(LogLines.timestampEnd(stamped).map { String(stamped[..<$0]) } == "12:01:02.345 " && LogLines.timestampEnd("Installing 12:01:02") == nil
          && LogLines.timestampEnd("[09:15:00] ok").map { String("[09:15:00] ok"[..<$0]) } == "[09:15:00] ", "buildlog: a time at the line's start")
    check(LogLines.fileName("shop-web", "build.log") == "shop-web-build.log" && LogLines.fileName("my app/€", "history.csv") == "my-app-history.csv"
          && LogLines.fileName("///", "build.log") == "deploy-build.log", "buildlog: a safe file name")

    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let de = Locale(identifier: "de_DE")
    let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 18))!
    let today = utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 5))!
    let earlier = utc.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 14, minute: 5))!
    let lastYear = utc.date(from: DateComponents(year: 2025, month: 12, day: 14, hour: 14, minute: 5))!
    let a = LogLines.savedLabel(today, now: now, locale: de, calendar: utc)
    let b = LogLines.savedLabel(earlier, now: now, locale: de, calendar: utc)
    let c = LogLines.savedLabel(lastYear, now: now, locale: de, calendar: utc)
    check(a.hasSuffix("14:05") && !a.contains("("), "buildlog: saved today says the time only (\(a))")
    check(b.contains("14:05 (") && b.contains("14") && !b.contains("2026"), "buildlog: saved earlier says time, then day (\(b))")
    check(c.contains("2025"), "buildlog: saved last year names the year (\(c))")

    // Search: plain, case, regex, context, stepping.
    let lines = ["Error: one", "two", "error two", "three", "ERROR three", "four"]
    var s = LogSearch(text: "error")
    check(s.hits(lines) == [0, 2, 4] && s.matches("an ERROR") && !s.matches("fine"), "buildlog: search ignores case by default")
    s.caseSensitive = true
    check(s.hits(lines) == [2], "buildlog: search with case")
    s = LogSearch(text: "^e", caseSensitive: false, regex: true)
    check(s.hits(lines) == [0, 2, 4] && !s.invalid, "buildlog: search by regular expression")
    s.text = "(("
    check(s.invalid && s.hits(lines).isEmpty && !s.matches("((") && s.ranges(in: "((").isEmpty, "buildlog: a broken expression finds nothing and says so")
    s = LogSearch(text: "three", context: 2)
    check(s.shown(lines, hits: s.hits(lines)) == [1, 2, 3, 4, 5], "buildlog: hits with two lines around, each once")
    check(LogSearch().shown(lines, hits: []) == Array(lines.indices) && LogSearch(text: "two").shown(lines, hits: [1, 2]) == [1, 2], "buildlog: no search shows all, no context only hits")
    let r = LogSearch(text: "o").ranges(in: "foo bo")
    check(r.count == 3 && r.allSatisfy { "foo bo"[$0] == "o" }, "buildlog: every hit in a line")
    check(LogSearch.step(nil, count: 3, forward: true) == 0 && LogSearch.step(nil, count: 3, forward: false) == 2
          && LogSearch.step(2, count: 3, forward: true) == 0 && LogSearch.step(0, count: 3, forward: false) == 2 && LogSearch.step(1, count: 0, forward: true) == nil,
          "buildlog: next and previous hit around the ends")

    // Pieces: time grey, hits marked, the rest plain.
    let line = "12:01:02 npm ERR! boom"
    let p = LogPiece.pieces(line, timeEnd: LogLines.timestampEnd(line), hits: LogSearch(text: "err").ranges(in: line))
    check(p == [LogPiece(text: "12:01:02 ", kind: .time), LogPiece(text: "npm ", kind: .plain), LogPiece(text: "ERR", kind: .hit), LogPiece(text: "! boom", kind: .plain)],
          "buildlog: a line in pieces")
    check(LogPiece.pieces("plain", timeEnd: nil, hits: []) == [LogPiece(text: "plain", kind: .plain)], "buildlog: a plain line is one piece")

    // Commit spelled for VoiceOver; hint feedback counted locally.
    check(LogLines.spelled("a1b2") == "a 1 b 2" && LogLines.spelled("") == "", "buildlog: a commit spelled sign by sign")
    var fb = HintFeedback.add("", key: "env-missing", good: true)
    fb = HintFeedback.add(fb, key: "env-missing", good: false)
    fb = HintFeedback.add(fb, key: "out\tof\nmemory", good: true)
    let parsed = HintFeedback.parse(fb)
    check(parsed["env-missing"].map { $0.yes == 1 && $0.no == 1 } == true && parsed["out of memory"].map { $0.yes == 1 && $0.no == 0 } == true && parsed.count == 2,
          "buildlog: hint feedback counted per hint, tabs and line breaks kept out of the key")
    check(HintFeedback.parse("broken\nx\t1").isEmpty, "buildlog: unreadable feedback lines are skipped")
}
