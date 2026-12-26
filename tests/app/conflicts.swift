// Conflict pilot (ConflictPilot.swift, `deploys conflicts`): reading the list, the order, the headline.
import Foundation

func suite_conflicts() {
    let json = #"[{"repo":"acme/web","order":[11,10],"hotFiles":[{"file":"app/a.swift","prs":2}],"prs":[{"number":10,"title":"Big","url":"u10","lines":351,"partial":false,"draft":false,"createdAt":"x","overlaps":[{"number":11,"files":["app/a.swift","b","c"]}]},{"number":11,"title":"Small","url":"u11","lines":3,"partial":false,"draft":true,"createdAt":"x","overlaps":[{"number":10,"files":["app/a.swift"]}]}]}]"#
    let l = ConflictPilot.parse(Data(json.utf8)) ?? []
    expect("conflicts: one repo read", l.map(\.repo), ["acme/web"])
    expect("conflicts: order", ConflictPilot.order(l[0]), "#11 → #10")
    expect("conflicts: shares", ConflictPilot.shares(l[0].prs[0]), L("shares app/a.swift, b and 1 more with #11", "teilt app/a.swift, b und 1 weitere mit #11"))
    expect("conflicts: headline", ConflictPilot.summary(l), L("2 pull requests share files with others.", "2 Pull Requests teilen Dateien mit anderen."))
    expect("conflicts: none", ConflictPilot.summary([]), L("No two open pull requests change the same file.", "Keine zwei offenen Pull Requests ändern dieselbe Datei."))
    expect("conflicts: a broken answer is nil", ConflictPilot.parse(Data("{".utf8)) == nil, true)
    expect("conflicts: no answer is nil", ConflictPilot.parse(nil) == nil, true)
    let hot = ConflictPilot.parseHot(Data(#"{"days":30,"total":5,"share":60,"files":[{"repo":"acme/web","file":"a","conflicts":2,"percent":40},{"repo":"acme/web","file":"b","conflicts":1,"percent":20}]}"#.utf8))
    expect("conflicts: the files of the month", hot.flatMap(ConflictPilot.hotSummary),
           L("These 2 files cause 60 % of the conflicts of the last 30 days.", "Diese 2 Dateien verursachen 60 % der Konflikte der letzten 30 Tage."))
    expect("conflicts: nothing noted, no line", ConflictPilot.hotSummary(ConflictHot(days: 30, total: 0, share: 0, files: [])) == nil, true)
}
