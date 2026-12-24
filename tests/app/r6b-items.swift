// Spotlight words, row initials, unpushed work before archiving, project marks and the why of a cost jump.
import Foundation

func suite_r6b_items() {
    expect("spotlight: search words follow", Spotlight.entries([(key: "a", name: "shop", platform: "Vercel")], words: ["a": ["acme/shop", "shop.example"]]),
           ["a\tshop\tVercel\tacme/shop\tshop.example"])
    expect("logo: initials", [Logo.initials("acme-web"), Logo.initials("shop"), Logo.initials("")], ["AW", "S", ""])

    let marks = CarriedMarks(notes: ["vercel/a": "old", "vercel/b": "keep"], pinned: ["vercel/a"], colors: [:])
    let file = CarriedMarks(json: ["notes": ["vercel/a": "new", "vercel/c": 1], "pinned": ["render/x", 2], "projectColors": ["vercel/a": "red"]])
    let both = marks.adding(file)
    expect("marks: the file's note wins, nothing is removed", both.notes == ["vercel/a": "new", "vercel/b": "keep"], true)
    expect("marks: pins of both, wrong shapes left out", both.pinned, ["render/x", "vercel/a"])
    expect("marks: colors", both.colors, ["vercel/a": "red"])
    expect("marks: none in an older file", CarriedMarks(json: nil).isEmpty, true)

    expect("unpushed: nothing left, no reminder", StrandedText.beforeArchive(StrandedText.left([], titles: ["x"])) == nil, true)
    expect("spike: no project, nothing to say", CostInsights.spikeWhy([], project: nil, day: "2026-11-01") == nil, true)
}
