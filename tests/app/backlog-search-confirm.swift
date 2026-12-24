// App tests: SearchQuery edge cases and the deploy dialog's notes with demo mode and many projects.
// Called from tests/app/main.swift.

import Foundation

@MainActor func suite_backlog_search_confirm() {
    // SearchQuery: odd spellings of operators.
    expect("sq: IS:FAILED in capitals is the operator", SearchQuery("IS:FAILED").failed, true)
    expect("sq: mixed case leaves no word behind", SearchQuery("Is:Failed shop").terms, ["shop"])
    expect("sq: a doubled operator is read once", SearchQuery("is:failed is:failed").failed, true)
    expect("sq: a doubled operator leaves no word", SearchQuery("is:failed is:failed").terms, [String]())
    expect("sq: age:>3d is a stale filter with its own days", [SearchQuery("age:>3d").staleDays, SearchQuery("age:>3d").stale ? 1 : 0], [3, 1])
    expect("saved searches: moved right, and not past the end", [SavedSearches.moving("a", by: 1, in: "a\nb"), SavedSearches.moving("b", by: 1, in: "a\nb")], ["b\na", "a\nb"])
    expect("saved searches: a name is kept and taken away", [SavedSearches.names(SavedSearches.naming("is:failed", " Red ", in: ""))["is:failed"] ?? "", SavedSearches.naming("is:failed", "", in: "is:failed\tRed")], ["Red", ""])
    expect("sq: age:> without a number stays a word", SearchQuery("age:>x").terms, ["age:>x"])
    expect("sq: two excluded copies are two exclusions", SearchQuery("-is:failed -is:failed").excluded.count, 2)
    expect("sq: a quoted operator is a word", SearchQuery("\"is:failed\"").failed, false)
    expect("sq: a quoted operator is found as text", SearchQuery("\"is:failed\"").terms, ["is:failed"])
    expect("sq: only spaces is an empty search", SearchQuery("   ").terms, [String]())

    // repo: with a space after the colon is no operator; the two words stay words.
    expect("sq: repo: with a space reads no repo", SearchQuery("repo: shop").repo ?? "nil", "nil")
    expect("sq: repo: with a space keeps both words", SearchQuery("repo: shop").terms, ["repo:", "shop"])
    expect("sq: a quoted repo with a space is one word", SearchQuery("\"repo:my app\"").repo ?? "nil", "nil")
    expect("sq: a quoted repo with a space stays whole", SearchQuery("\"repo:my app\"").terms, ["repo:my app"])
    expect("sq: repo: is read in lower case", SearchQuery("repo:Shop").repo ?? "nil", "shop")

    // platform: unknown names are words, known ones are read in any case.
    expect("sq: an unknown platform reads none", SearchQuery("platform:nowhere").platform ?? "nil", "nil")
    expect("sq: an unknown platform stays a word", SearchQuery("platform:nowhere").terms, ["platform:nowhere"])
    expect("sq: an unknown host reads none", SearchQuery("host:nowhere").platform ?? "nil", "nil")
    expect("sq: PLATFORM:Vercel is read", SearchQuery("PLATFORM:Vercel").platform ?? "nil", "vercel")
    expect("sq: a near miss of a platform gets a suggestion", SearchQuery("platform:vercell").typo?.suggestion ?? "nil", "platform:vercel")
    expect("sq: a lone dash is a word", SearchQuery("-").terms, ["-"])

    // DeployConfirm: more projects than the dialog lists.
    func many(_ n: Int, changed: Bool = true, msg: Bool = true) -> [Item] {
        (0..<n).map { k in
            var i = Item(id: "p\(k)", name: "realname-\(k)", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
            i.changed = changed; i.lastSha = "a"; i.headSha = changed ? "b" : "a"; i.pendingCommits = changed ? 1 : 0
            if msg { i.headMsg = "fix thing \(k)\nsecond line" }
            return i
        }
    }
    let d = UserDefaults.standard, before = d.object(forKey: "demoMode")
    d.set(false, forKey: "demoMode")

    let twelve = DeployConfirm.message(many(12), platforms: false)
    expect("confirm: 12 projects are all listed", twelve.contains("realname-11"), true)
    let fourteen = DeployConfirm.message(many(14), platforms: false)
    expect("confirm: the 13th is cut", fourteen.contains("realname-12"), false)
    expect("confirm: 14 projects say 'and 2 more'", fourteen.contains(L("and 2 more", "und 2 weitere")), true)

    let five = DeployConfirm.headNote(many(5))
    expect("head note: 5 are listed", five.contains("realname-4: fix thing 4"), true)
    expect("head note: only the first line of a message", five.contains("second line"), false)
    expect("head note: 5 say no 'more'", five.contains(L("more", "weitere")), false)
    let seven = DeployConfirm.headNote(many(7))
    expect("head note: the 6th is cut", seven.contains("realname-5"), false)
    expect("head note: 7 say 'and 2 more'", seven.contains(L("and 2 more", "und 2 weitere")), true)
    expect("head note: without messages nothing", DeployConfirm.headNote(many(7, msg: false)), "")
    var long = many(1)[0]; long.headMsg = String(repeating: "x", count: 120)
    expect("head note: a long message is cut at 80", DeployConfirm.headNote([long]).contains(String(repeating: "x", count: 79) + "…"), true)

    // Notes that list names: demo mode puts stand-ins in, never the real name, however many there are.
    let now = Date()
    var fresh = many(15)
    for k in fresh.indices { fresh[k].lastAt = now.addingTimeInterval(-60) }
    let freshNote = DeployConfirm.freshnessNote(fresh, now: now)
    expect("freshness: 15 projects are all named", freshNote.contains("realname-14"), true)
    let same = DeployConfirm.unchangedNote(many(15, changed: false))
    expect("unchanged: 15 projects are all named", same.contains("realname-14"), true)

    d.set(true, forKey: "demoMode")
    expect("demo: head note is empty", DeployConfirm.headNote(many(7)), "")
    expect("demo: freshness note has no real name", DeployConfirm.freshnessNote(fresh, now: now).contains("realname"), false)
    expect("demo: freshness note still says what it is", DeployConfirm.freshnessNote(fresh, now: now).isEmpty, false)
    expect("demo: unchanged note has no real name", DeployConfirm.unchangedNote(many(15, changed: false)).contains("realname"), false)
    let demoMessage = DeployConfirm.message(many(14), platforms: false)
    expect("demo: message has no real name", demoMessage.contains("realname"), false)
    expect("demo: message still cuts at 12", demoMessage.contains(L("and 2 more", "und 2 weitere")), true)
    expect("demo: waiting list has no real name", DeployConfirm.waitingList(many(14)).contains("realname"), false)

    if let before { d.set(before, forKey: "demoMode") } else { d.removeObject(forKey: "demoMode") }
}
