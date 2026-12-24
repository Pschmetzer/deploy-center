// A note with a last day (NoteExpiry.swift).
import Foundation

func suite_note_expiry() {
    let d = UserDefaults(suiteName: "note-expiry-test")!
    d.removePersistentDomain(forName: "note-expiry-test")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    NoteExpiry.set("vercel/shop", day, defaults: d, calendar: cal)
    expect("note expiry: valid on the day", NoteExpiry.expired("vercel/shop", now: day, defaults: d), false)
    expect("note expiry: gone two days later", NoteExpiry.expired("vercel/shop", now: day.addingTimeInterval(2 * 86400), defaults: d), true)
    let end = NoteExpiry.until("vercel/shop", defaults: d)
    NoteExpiry.set("vercel/shop", NoteExpiry.lastDay("vercel/shop", defaults: d), defaults: d, calendar: cal)
    expect("note expiry: saving again keeps the day", NoteExpiry.until("vercel/shop", defaults: d) == end, true)
    NoteExpiry.set("vercel/shop", nil, defaults: d, calendar: cal)
    expect("note expiry: no date, stays", NoteExpiry.expired("vercel/shop", now: day.addingTimeInterval(9 * 86400), defaults: d), false)
}
