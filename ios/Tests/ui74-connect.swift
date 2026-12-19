// Checks for the logic points of docs/IDEEN-74-ios-ui.md, part connect to the Mac. Called once from main.swift.

import Foundation

func runUI74ConnectChecks() {
    let d = UserDefaults(suiteName: "ui74-connect-tests")!
    d.removePersistentDomain(forName: "ui74-connect-tests")
    check(!UsedCodes.isUsed("a", d) && !UsedCodes.isUsed(nil, d) && !UsedCodes.isUsed("", d), "ui74 connect: nothing used at first, an empty id never")
    UsedCodes.mark("a", d); UsedCodes.mark("a", d); UsedCodes.mark("", d); UsedCodes.mark(nil, d)
    check(UsedCodes.isUsed("a", d) && (d.stringArray(forKey: UsedCodes.key) ?? []) == ["a"], "ui74 connect: a code is kept once, empty ids not at all")
    for i in 0..<25 { UsedCodes.mark("c\(i)", d) }
    let kept = d.stringArray(forKey: UsedCodes.key) ?? []
    check(kept.count == UsedCodes.keep && !UsedCodes.isUsed("a", d) && UsedCodes.isUsed("c24", d) && !UsedCodes.isUsed("c4", d) && UsedCodes.isUsed("c5", d),
          "ui74 connect: only the last 20 codes are kept")
    d.removePersistentDomain(forName: "ui74-connect-tests")

    var k = LinkedKeys(); k.vercel = "v"; k.render = "r"
    check(LinkWords.items(k).map(\.given) == [true, true, false], "ui74 connect: what a code holds")
    check(LinkWords.hosts(k) == L("Vercel, Render (no GitHub)", "Vercel, Render (kein GitHub)"), "ui74 connect: the gap is named")
    k.vercelTeam = "team_x"; k.github = "g"
    check(LinkWords.items(k).first?.name == L("Vercel (with team)", "Vercel (mit Team)") && LinkWords.hosts(k) == "Vercel, Render, GitHub", "ui74 connect: all three, team in the preview only")
    check(!LinkWords.describe(k).contains("v,") && LinkWords.describe(k).contains("GitHub") && !LinkWords.describe(k).contains(", from"), "ui74 connect: one sentence, never a key")
    check(LinkWords.hosts(LinkedKeys()) == L("No keys", "Keine Schlüssel"), "ui74 connect: no keys")
    let now = Date(timeIntervalSince1970: 10_000_000)
    check(!LinkWords.stale(now.addingTimeInterval(-29 * 86_400), now: now) && LinkWords.stale(now.addingTimeInterval(-31 * 86_400), now: now), "ui74 connect: Mac keys stale after 30 days")
    check(LinkPolling.goOn(since: now, now: now.addingTimeInterval(599)) && !LinkPolling.goOn(since: now, now: now.addingTimeInterval(600)), "ui74 connect: polling stops after 10 minutes")
    check(!LinkPolling.showHelp(since: now, now: now.addingTimeInterval(119)) && LinkPolling.showHelp(since: now, now: now.addingTimeInterval(120)), "ui74 connect: the checklist after 2 minutes")
}
