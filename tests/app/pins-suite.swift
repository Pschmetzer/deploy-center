// Known-good pins (Pins.swift, `deploys pin`): reading pins.json, finding a project's pin, the rollback line.
import Foundation

func suite_pins() {
    let json = #"{"vercel:web":{"sha":"3333333ccccccc","note":"before the refactor","at":1790000000,"deployId":"dpl_good"},"api":{"sha":"abcdef1234","note":null,"at":1790000000},"bad":{"sha":"12"},"odd":"x"}"#
    let all = Pins.parse(Data(json.utf8))
    expect("pins: two readable pins, the broken ones left out", all.keys.sorted(), ["api", "vercel:web"])
    expect("pins: by platform and name", Pins.pin(name: "web", platform: "Vercel", in: all)?.deployId ?? "", "dpl_good")
    expect("pins: by the name alone", Pins.pin(name: "api", platform: "Render", in: all)?.short ?? "", "abcdef1")
    expect("pins: another platform's pin does not count", Pins.pin(name: "web", platform: "Render", in: all) == nil, true)
    expect("pins: a damaged file is no pins", Pins.parse(Data("{broken".utf8)).isEmpty, true)
    expect("pins: no file is no pins", Pins.parse(nil).isEmpty, true)
    expect("pins: no pin, no line", Pins.line(nil) == nil, true)
    expect("pins: the line with the note", Pins.line(all["vercel:web"]) ?? "",
           L("Known good: commit 3333333 (before the refactor). To go back to it: deploys pin restore in the terminal.",
             "Bekannt gut: Commit 3333333 (before the refactor). Zurück dorthin: deploys pin restore im Terminal."))
    expect("pins: the line without a note", Pins.line(all["api"]) ?? "",
           L("Known good: commit abcdef1. To go back to it: deploys pin restore in the terminal.",
             "Bekannt gut: Commit abcdef1. Zurück dorthin: deploys pin restore im Terminal."))
}
