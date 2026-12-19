// Favourite repos and repo aliases (RepoFavorites.swift).
import Foundation

@MainActor func suite_repo_favorites() {
    func row(_ n: String, _ repo: String?) -> Item {
        var i = Item(id: n, name: n, detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil); i.repo = repo; return i
    }
    let rows = [row("a", "org/one"), row("b", "org/SHOP"), row("c", nil), row("d", "https://github.com/org/shop.git"), row("e", "org/one")]
    let fav = RepoFavorites.parse("org/shop")
    expect("favorites: lifted together, order kept", RepoFavorites.lift(rows, favorites: fav).map(\.name), ["b", "d", "a", "c", "e"])
    expect("favorites: none changes nothing", RepoFavorites.lift(rows, favorites: []).map(\.name), ["a", "b", "c", "d", "e"])
    expect("favorites: never folded", RepoFavorites.unfavoritedCollapsed(["org/SHOP", "org/one"], favorites: fav).sorted(), ["org/one"])
    expect("favorites: round trip", RepoFavorites.parse(RepoFavorites.encode(["x/y", "a/b"])).sorted(), ["a/b", "x/y"])
    var m = RepoFavorites.setAlias("  Storefront ", for: "org/SHOP", in: [:])
    expect("alias: trimmed, keyed by repo", RepoFavorites.display("github.com/org/shop", m), "Storefront")
    expect("alias: survives storage", RepoFavorites.parseAliases(RepoFavorites.encodeAliases(m)), m)
    m = RepoFavorites.setAlias("", for: "org/shop", in: m)
    expect("alias: empty removes it", RepoFavorites.display("org/SHOP", m), "org/SHOP")
    expect("alias: broken storage is empty", RepoFavorites.parseAliases("nope").isEmpty, true)
}
