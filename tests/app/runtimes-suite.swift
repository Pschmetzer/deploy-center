// Runtimes (Runtimes.swift, `deploys runtimes`): reading the report, the rows shown, the lines.
import Foundation

func suite_runtimes() {
    let json = #"{"warnDays":90,"projects":[{"platform":"vercel","name":"shop","repo":"acme/shop","runtime":"node","version":"20","spec":"v20.11.1","source":".nvmrc","eol":"2026-04-30","daysLeft":-214,"state":"ended"},{"platform":"render","name":"api","repo":"acme/api","runtime":"python","version":"3.12","spec":"3.12.1","source":".tool-versions","eol":"2028-10-31","daysLeft":700,"state":"ok"},{"platform":"vercel","name":"bare","repo":"acme/bare","runtime":null,"version":null,"spec":null,"source":null,"eol":null,"daysLeft":null,"state":"unknown"}],"problems":1,"noRepo":0}"#
    let r = RuntimesReport.parse(Data(json.utf8))
    expect("runtimes: read", "\(r?.projects.count ?? 0) \(r?.problems ?? 0)", "3 1")
    expect("runtimes: only ended and soon are shown", r?.shown.map(\.name) ?? [], ["shop"])
    expect("runtimes: a broken answer is nil", RuntimesReport.parse(Data("[]".utf8)) == nil, true)
    expect("runtimes: the line", RuntimesReport.line(r!.projects[0]), L("Node 20 – support ended 214 days ago (2026-04-30)", "Node 20 – Support seit 214 Tagen beendet (2026-04-30)"))
    expect("runtimes: python", RuntimesReport.line(r!.projects[1]).hasPrefix("Python 3.12"), true)
    expect("runtimes: the keys differ per runtime", r!.projects[0].key, "vercel:shop:node")
    expect("runtimes: the headline", r!.summary, L("1 runtime is out of support or soon will be.", "1 Laufzeit wird nicht mehr oder bald nicht mehr unterstützt."))
    let gap = RuntimesReport.parse(Data(#"{"warnDays":90,"projects":[],"problems":0,"noRepo":0,"unreadable":["acme/shop"]}"#.utf8))
    expect("runtimes: an unreadable repo is said", gap?.summary ?? "", L("1 repo could not be read.", "1 Repo ließ sich nicht lesen."))
    var some = r!
    some.unreadable = ["acme/a", "acme/b"]
    expect("runtimes: the headline names what is missing", some.summary.hasSuffix(L("2 repos could not be read.", "2 Repos ließen sich nicht lesen.")), true)
}
