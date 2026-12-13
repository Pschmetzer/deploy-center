// Starred projects (Stars.swift, `deploys star`): reading stars.json, which project a star means, what --off takes.
import Foundation

func suite_stars() {
    let s = Stars.parse(Data(#"["web","vercel:shop","",7]"#.utf8))
    expect("stars: the names, empty and odd entries left out", s.sorted(), ["vercel:shop", "web"])
    expect("stars: a damaged file is no stars", Stars.parse(Data("{broken".utf8)).isEmpty, true)
    expect("stars: no file is no stars", Stars.parse(nil).isEmpty, true)
    expect("stars: by the name alone, any platform", Stars.starred(name: "web", platform: "Render", in: s), true)
    expect("stars: with its platform", Stars.starred(name: "shop", platform: "Vercel", in: s), true)
    expect("stars: another platform's star does not count", Stars.starred(name: "shop", platform: "Render", in: s), false)
    expect("stars: --off takes the spelling that is starred", Stars.offNames(name: "shop", platform: "Vercel", in: s), ["vercel:shop"])
    expect("stars: --off takes both when both are", Stars.offNames(name: "web", platform: "Vercel", in: s.union(["vercel:web"])), ["web", "vercel:web"])
    expect("stars: nothing to take off", Stars.offNames(name: "blog", platform: "Vercel", in: s), [String]())
    expect("stars: a plain name goes to the CLI", Stars.takes("my-app.v2"), true)
    expect("stars: a name with a space does not", Stars.takes("my app"), false)
    expect("stars: nor an empty one", Stars.takes(""), false)
}
