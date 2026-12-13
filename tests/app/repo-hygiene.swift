// Repo hygiene (RepoHygiene.swift, `deploys repo-hygiene`).
import Foundation

func suite_repo_hygiene() {
    let json = #"{"repos":[{"repo":"acme/shop","projects":["vercel:shop"],"private":false,"have":["readme","license","updates","gitignore"],"missing":[{"key":"security","label":"SECURITY.md"},{"key":"updates","label":"Dependabot or Renovate config"}],"checked":6},{"repo":"acme/full","projects":[],"private":true,"have":["readme","codeowners","updates","gitignore"],"missing":[],"checked":4}],"complete":1,"archived":[],"unreadable":["acme/closed"],"noRepo":0}"#
    let r = RepoHygieneReport.parse(Data(json.utf8))
    expect("repo-hygiene: read", "\(r?.repos.count ?? 0) \(r?.complete ?? 0) \(r?.unreadable.count ?? 0)", "2 1 1")
    expect("repo-hygiene: a broken answer is nil", RepoHygieneReport.parse(Data("[]".utf8)) == nil, true)
    expect("repo-hygiene: the headline", r!.summary, L("1 of 2 repos complete.", "1 von 2 Repos vollständig."))
    expect("repo-hygiene: the line", RepoHygieneReport.line(r!.repos[0]),
           L("Missing: ", "Fehlt: ") + "SECURITY.md, " + L("Dependabot or Renovate config", "Dependabot- oder Renovate-Konfiguration"))
    expect("repo-hygiene: private decodes", r!.repos[1].private, true)
    expect("repo-hygiene: the community page", RepoHygieneReport.url("acme/shop")?.absoluteString ?? "nil", "https://github.com/acme/shop/community")
}
