// The worklog of a pull request in the cloud sessions list (Worklog.swift, `deploys worklog list --json`).
import Foundation

func suite_worklog() {
    let json = #"[{"repo":"example/shop","pr":12,"branch":"claude/cart","entries":3,"last":1797674400,"checks":{"rebased":{"check":"rebased","ok":true,"at":1797674400,"base":"abc1234"},"typecheck":{"check":"typecheck","ok":true,"text":"./build.sh --typecheck","at":1797674400,"model":"model-x"},"tests":null,"lint":null,"build":null,"precheck":null},"models":["model-x"],"typecheckOk":true,"hint":null},{"repo":"example/shop","pr":13,"branch":null,"entries":1,"last":1797674400,"checks":{"rebased":null,"typecheck":{"check":"typecheck","ok":false,"at":1797674400},"tests":{"check":"tests","ok":true,"at":1797674400},"lint":null,"build":null,"precheck":null},"models":[],"typecheckOk":false,"hint":"the newest type check says failed"},{"repo":"example/shop","pr":null,"branch":"claude/menu","entries":1,"last":1797674400,"checks":{"rebased":{"check":"rebased","ok":false,"at":1797674400},"typecheck":null,"tests":null,"lint":null,"build":null,"precheck":null},"models":[],"typecheckOk":false,"hint":"no \"typecheck ok\" entry yet"}]"#
    let all = WorklogText.parse(Data(json.utf8))
    expect("worklog: read", all.count, 3)
    expect("worklog: junk is empty", WorklogText.parse(Data("{}".utf8)).count, 0)
    let a = WorklogText.match(all, repo: "Example/Shop", pr: 12, branch: "other")
    expect("worklog: by pull request, repo without case", a?.pr ?? 0, 12)
    expect("worklog: a branch-only entry is found by its branch", WorklogText.match(all, repo: "example/shop", pr: 99, branch: "claude/menu")?.branch ?? "nil", "claude/menu")
    expect("worklog: another repo has none", WorklogText.match(all, repo: "example/other", pr: 12, branch: "x") == nil, true)
    expect("worklog: the line", WorklogText.line(a) ?? "nil", "✓ " + L("rebased", "aufgesetzt") + " · ✓ " + L("type check", "Typprüfung"))
    expect("worklog: green type check, no hint", WorklogText.hint(a, state: "waiting") == nil, true)
    let b = WorklogText.match(all, repo: "example/shop", pr: 13, branch: "")
    expect("worklog: a failed type check is said quietly", WorklogText.hint(b, state: "open") ?? "nil", L("newest type check: failed", "letzte Typprüfung: fehlgeschlagen"))
    expect("worklog: no entry, a quiet hint", WorklogText.hint(nil, state: "waiting") ?? "nil", L("no “type check green” entry", "kein Eintrag „Typprüfung grün“"))
    expect("worklog: merged or closed, no hint", [WorklogText.hint(nil, state: "merged"), WorklogText.hint(nil, state: "closed")].compactMap { $0 }.count, 0)
    expect("worklog: the tooltip names text and model", WorklogText.help(a).contains("./build.sh --typecheck (model-x)"), true)
    expect("worklog: no worklog, the tooltip says how to add one", WorklogText.help(nil).contains("deploys worklog <pr> add typecheck ok"), true)
}
