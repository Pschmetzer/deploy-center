// Is it live yet? (IsLive.swift, `deploys is-live`): what can be asked, reading the answer, the toast.
import Foundation

func suite_is_live() {
    expect("is live: a commit can be asked", IsLiveReport.askable("1234567abc"), true)
    expect("is live: a PR can be asked", IsLiveReport.askable(" #42 "), true)
    expect("is live: a word cannot", IsLiveReport.askable("shop"), false)
    expect("is live: hex letters alone are a word", IsLiveReport.askable("deadbeef"), false)
    expect("is live: too short", IsLiveReport.askable("12345a"), false)
    expect("is live: # alone", IsLiveReport.askable("#"), false)
    let json = #"{"commit":"1234567abc","pr":"42","projects":[{"project":"shop","platform":"vercel","repo":"acme/shop","state":"live","liveSince":"2026-12-10 12:05 UTC"},{"project":"shop-docs","platform":"netlify","repo":"acme/shop","state":"waiting","liveSince":null}]}"#
    let r = IsLiveReport.parse(Data(json.utf8))
    expect("is live: read", r?.projects.map(\.state) ?? [], ["live", "waiting"])
    let t = r?.toast(mask: { $0.uppercased() })
    expect("is live: toast", t?.text ?? "", L("#42: live on SHOP; not yet on SHOP-DOCS", "#42: live auf SHOP; noch nicht auf SHOP-DOCS"))
    expect("is live: not ok while one waits", t?.ok ?? true, false)
    let unmerged = IsLiveReport.parse(Data(#"{"commit":null,"repo":"acme/shop","pr":"43","merged":false,"projects":[]}"#.utf8))
    expect("is live: not merged", unmerged?.toast().text ?? "", L("#43 is not merged yet", "#43 ist noch nicht gemergt"))
    expect("is live: a broken answer is nil", IsLiveReport.parse(Data("[]".utf8)) == nil, true)
    expect("pr lead: #42 is a pull request", IsLiveReport.isPullRequest("#42"), true)
    expect("pr lead: a commit is not", IsLiveReport.isPullRequest("1234567abc"), false)
    let pr = IsLiveReport.target(" https://github.com/acme/shop/pull/42/files ")
    expect("is live: a PR link", pr.what + " " + (pr.repo ?? ""), "#42 acme/shop")
    let commit = IsLiveReport.target("github.com/acme/shop/commit/1234567abc")
    expect("is live: a commit link", commit.what + " " + (commit.repo ?? ""), "1234567abc acme/shop")
    expect("is live: a PR link is a pull request", IsLiveReport.isPullRequest("https://github.com/acme/shop/pull/42"), true)
    expect("is live: another link is not asked", IsLiveReport.askable("https://shop.example/pull/42"), false)
    expect("is live: a link names its repo to the script", IsLiveReport.repoArgs("https://github.com/acme/shop/pull/42"), ["--repo", "acme/shop"])
}
