// Suggestions in "Link … to a repo" (RepoMatch.swift): the answer of `deploys repo-match --json`.
import Foundation

func suite_repo_match() {
    let json = #"[{"platform":"vercel","name":"shop-web","matches":[{"repo":"acme/shop","score":85},{"repo":"acme/shop-api","score":70}]}]"#
    expect("repo match: the repos, best first", RepoMatchAnswer.repos(Data(json.utf8)), ["acme/shop", "acme/shop-api"])
    expect("repo match: no match, no buttons", RepoMatchAnswer.repos(Data(#"[{"platform":null,"name":"x","matches":[]}]"#.utf8)), [String]())
    expect("repo match: garbage is nothing", RepoMatchAnswer.repos(Data("no".utf8)), [String]())
}
