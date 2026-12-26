// "Not live yet" (Parking.swift, `deploys park`): which marks a deploy takes along, and the commit that leaves them out.
import Foundation

func suite_parking() {
    let c = { (s: String) in Details.Commit(sha: String(s.prefix(7)), full: s, url: nil, msg: "m", author: nil, bot: nil, at: 0, pr: nil) }
    let commits = [c("cccccccccc"), c("bbbbbbbbbb"), c("aaaaaaaaaa")]   // newest first
    let marks = [ParkedCommit(project: "vercel:web", sha: "bbbbbbb", reason: "wait for the mail")]
    expect("parking: the platform name and the bare name match", Parking.marks(marks + [ParkedCommit(project: "web", sha: "a")], platform: "vercel", name: "web").count, 2)
    expect("parking: another platform does not", Parking.marks(marks, platform: "render", name: "web").count, 0)
    let all = Parking.check(commits, upTo: nil, marks: marks)
    expect("parking: the newest takes the mark along", all.taken.map(\.sha), ["bbbbbbb"])
    expect("parking: the commit before it is suggested", all.before, "aaaaaaa")
    expect("parking: up to an older commit leaves it out", Parking.check(commits, upTo: "aaaaaaaaaa", marks: marks), Parking.Check())
    expect("parking: up to the marked commit takes it", Parking.check(commits, upTo: "bbbbbbbbbb", marks: marks).taken.count, 1)
    expect("parking: nothing older to suggest", Parking.check(commits, upTo: nil, marks: [ParkedCommit(project: "web", sha: "aaaaaaa")]).before, nil)
    expect("parking: a commit that is not listed cannot be checked", Parking.check(commits, upTo: "dddd", marks: marks).unknown, true)
    expect("parking: the reason is said", Parking.text(all, project: "web")?.contains("wait for the mail") ?? false, true)
    expect("parking: nothing to say without a hit", Parking.text(Parking.Check(), project: "web"), nil)
}
