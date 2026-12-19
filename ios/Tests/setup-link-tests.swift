// Checks of ios/App/SetupLink.swift against ios/Tests/fixtures/setup-link/cases.json, the cases `deploys phone-setup-link`
// (tests/x/phone-setup-link.sh) is checked with too: the links the Mac writes, and what the phone reads or refuses.
// Called from main.swift; ios/Tests/team-rules.sh runs them alone.

import Foundation

func runSetupLinkTests(fixtures: String) {
    let url = URL(fileURLWithPath: fixtures).appendingPathComponent("setup-link/cases.json")
    guard let data = try? Data(contentsOf: url), let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let build = all["build"] as? [[String: Any]], let parse = all["parse"] as? [[String: Any]], !build.isEmpty, !parse.isEmpty else {
        check(false, "setup link: the fixture can be read"); return
    }
    func fields(_ d: [String: Any]?) -> SetupLink.Fields? {
        guard let d = d else { return nil }
        return .init(providers: d["providers"] as? [String] ?? [], vercelTeam: d["vercelTeam"] as? String,
                     githubOrgs: d["githubOrgs"] as? [String] ?? [], teamRepos: d["teamRepos"] as? [String] ?? [], label: d["label"] as? String)
    }
    for c in build {
        let name = c["case"] as? String ?? "?", link = c["link"] as? String ?? ""
        guard let f = fields(c["fields"] as? [String: Any]) else { check(false, "setup link: write \(name)"); continue }
        check(SetupLink.build(f) == link, "setup link: write \(name)\(SetupLink.build(f) == link ? "" : " (have \(SetupLink.build(f)))")")
        check(SetupLink.parse(link) == .success(f), "setup link: what the Mac writes reads back: \(name)")
    }
    for c in parse {
        let name = c["case"] as? String ?? "?", link = c["link"] as? String ?? ""
        let have: String
        switch SetupLink.parse(link) { case .success(let f): have = "\(f)"; case .failure(let r): have = "refused " + r.code }
        let want = fields(c["fields"] as? [String: Any]).map { "\($0)" } ?? "refused " + (c["refused"] as? String ?? "?")
        check(have == want, "setup link: read \(name)\(have == want ? "" : " (want \(want), have \(have))")")
    }
    check(!SetupLink.Refusal.key.says.isEmpty && SetupLink.Refusal.unknown("colour").says.contains("colour"), "setup link: every refusal says why")
    check(SetupLink.escape("a/b c~") == "a%2Fb%20c~", "setup link: escaped as jq's @uri")
    // On a managed phone a link cannot widen what the MDM allows.
    let f = SetupLink.Fields(providers: ["vercel", "render"], vercelTeam: "team_other", githubOrgs: ["Acme-Web", "evil-org"],
                             teamRepos: ["acme-web/shop", "evil-org/shop"], label: "Ops")
    check(SetupLink.refusals(f, managed: ManagedConfig.read(nil)).isEmpty, "setup link: without MDM settings nothing is refused")
    let strict = ManagedConfig.read(["allowedProviders": ["vercel", "github"], "vercelTeamIds": ["team_x1y2z3"], "githubOrgs": ["acme-web"]])
    let r = SetupLink.refusals(f, managed: strict)
    check(r.count == 4 && r[0].contains("render") && r[1].contains("team_other") && r[2].contains("evil-org") && r[3].contains("evil-org/shop"),
          "setup link: a host, a Vercel team, an organization and a repo the MDM does not allow are refused (\(r.count))")
    let fits = SetupLink.Fields(providers: ["vercel"], vercelTeam: "team_x1y2z3", githubOrgs: ["ACME-WEB"], teamRepos: ["Acme-Web/shop"], label: nil)
    check(SetupLink.refusals(fits, managed: strict).isEmpty, "setup link: what the MDM allows passes, organizations in any case")
}
