// Stale previews (StalePreviews.swift, `deploys stale-previews`): reading the list, the reasons, the headline.
import Foundation

func suite_stale_previews() {
    let json = #"[{"project":"docs","platform":"cloudflare","pr":null,"branch":"draft","url":"https://draft.docs.example.dev","at":1,"why":"old","days":115},{"project":"shop","platform":"vercel","pr":"41","branch":"fix-tax","url":null,"at":2,"why":"merged","days":1}]"#
    let l = StalePreviews.parse(Data(json.utf8)) ?? []
    expect("stale previews: two read", l.map(\.project), ["docs", "shop"])
    expect("stale previews: no answer is nil", StalePreviews.parse(nil) == nil, true)
    expect("stale previews: a broken answer is nil", StalePreviews.parse(Data("{".utf8)) == nil, true)
    expect("stale previews: old", StalePreviews.reason(l[0]), L("untouched for 115 days", "seit 115 Tagen nicht angefasst"))
    expect("stale previews: merged", StalePreviews.reason(l[1]), L("PR #41 is merged", "PR #41 ist gemergt"))
    let u = StalePreviews.parse(Data(#"[{"project":"shop","platform":"vercel","pr":"39","branch":null,"url":null,"at":1,"why":"unknown","days":30}]"#.utf8)) ?? []
    expect("stale previews: unknown is not one that can go", [StalePreviews.split(l + u).gone.count, StalePreviews.split(l + u).unknown.count], [2, 1])
    expect("stale previews: unknown, in words", StalePreviews.reason(u[0]), L("PR #39: state unknown, it may still be open", "PR #39: Zustand unbekannt, vielleicht noch offen"))
    expect("stale previews: headline", StalePreviews.summary(2), L("2 previews can go.", "2 Vorschauen können weg."))
    expect("stale previews: none", StalePreviews.summary(0), L("No stale preview.", "Keine veraltete Vorschau."))
}
