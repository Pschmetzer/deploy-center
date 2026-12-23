// The Info Center (InfoCenter.swift, CodexFixAll.swift): what counts as fixable and urgent, and the line on a run.
import Foundation

func suite_info_center() {
    func repo(_ extra: String, findings: Int = 2, pending: String = "[]") -> Overview.Repo {
        let f = Array(repeating: #"{"severity":"high","file":"a.js","line":1,"title":"t","detail":"d"}"#, count: findings).joined(separator: ",")
        let json = #"{"name":"shop","codex":{"at":"x","findings":[\#(f)],"pending":\#(pending)}\#(extra)}"#
        return try! JSONDecoder().decode(Overview.Repo.self, from: Data(json.utf8))
    }
    expect("info center: open findings are fixable", repo(#","repo":"acme/shop""#).fixable, 2)
    expect("info center: push access unknown counts", repo(#","repo":"acme/shop","push":null"#).fixable, 2)
    expect("info center: no push access, nothing to fix", repo(#","repo":"acme/shop","push":false"#).fixable, 0)
    expect("info center: no GitHub origin, nothing to fix", repo("").fixable, 0)
    expect("info center: an open fix PR comes first", repo(#","repo":"acme/shop""#, pending: #"[{"title":"x","pr":"https://github.com/acme/shop/pull/1"}]"#).fixable, 0)
    let night = repo(#","repo":"acme/shop","nightly":{"newFindings":3}"#, findings: 0)
    expect("info center: urgent says why", "\(night.urgent) \(night.reasons.count) \(night.reasons.first?.hasPrefix("3 ") ?? false)", "true 1 true")
    expect("info center: a clean tool is named", OverviewCheckDetails.verdict("clean", nil) != nil && OverviewCheckDetails.verdict("found", nil) == nil, true)

    let run = #"{"running":true,"scan":{"repo":"blog","done":11,"total":57},"run":{"step":"scan"}}"#
    let s = try! JSONDecoder().decode(CodexFixAllStatus.self, from: Data(run.utf8))
    let line = s.line(hideNames: false) ?? ""
    expect("info center: the scan says which repo", line.contains("blog") && line.contains("12") && line.contains("57"), true)
    expect("info center: demo mode hides the name", s.line(hideNames: true)?.contains("blog") ?? true, false)
}
