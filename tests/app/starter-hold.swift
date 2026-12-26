// Hand out tasks (app/SessionStarter.swift): a start without an answer holds its project, it is not offered again at once.
import Foundation

func suite_starter_hold() {
    let now = Date(timeIntervalSince1970: 100_000)
    let saved = ["acme/shop": now.timeIntervalSince1970 - 30, "acme/docs": now.timeIntervalSince1970 - Timing.unsureWait - 1]
    expect("starter hold: only fresh ones count", Starter.holds(saved, now: now).keys.sorted(), ["acme/shop"])
    let note = Starter.unsureNote(since: now.timeIntervalSince1970)
    expect("starter hold: says it may run and where to look", note.contains("claude.ai/code"), true)
    expect("starter hold: does not say try again", note.contains(L("try again", "nochmal versuchen")), false)
}
