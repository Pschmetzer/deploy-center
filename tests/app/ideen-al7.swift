// Fixes from the list "Mac app A-L" (17.12.2026), batch 7: time limits.
import Foundation

func suite_ideen_al7() {
    let re = try! NSRegularExpression(pattern: "err(or)?", options: .caseInsensitive)
    expect("al7: a regex finds its line", LogGroups.found(re, in: "Build ERROR in x", deadline: Date().addingTimeInterval(5)), true)
    expect("al7: and not another", LogGroups.found(re, in: "all fine", deadline: Date().addingTimeInterval(5)), false)
    let hits = LogGroups.search("err(or)?", in: [("demo", "ok\nan error\nfine")], regex: true)
    expect("al7: the search still lists the hit", hits.map(\.line), [2])
    let spent = LogGroups.search("err", in: [("demo", "an error")], regex: true, seconds: -1)
    expect("al7: a spent time limit stops the regex search", spent.isEmpty, true)
}
