import Foundation

@MainActor func suite_r33_rest() {
    expect("file: is an operator", SearchQuery("file:migrations").file ?? "", "migrations")
    expect("a job that runs at once never deploys or merges", BackgroundJob.runNow.keys.sorted(), ["evening", "guard", "morning"])
    // Jobs by group
    func job(_ n: String) -> BackgroundJob? { try? JSONDecoder().decode(BackgroundJob.self, from: Data(#"{"name":"\#(n)","enabled":true,"deploys":false,"merges":false,"what":"x"}"#.utf8)) }
    let listed = ["morning", "autoship", "disk", "mystery", "guard"].compactMap(job)
    expect("job groups: fixed order, each keeps the list order", BackgroundJob.grouped(listed).map { $0.jobs.map(\.name) },
           [["autoship", "guard"], ["disk"], ["morning"], ["mystery"]])
    // The automatic deploy's choices and command lines
    expect("deploy choice: an interval wins over a daily time", AutoDeployChoice.from(everyMinutes: 30, dailyAt: "08:00"), AutoDeployChoice.every(30))
    expect("deploy choice: daily with a time", AutoDeployChoice.from(everyMinutes: nil, dailyAt: "08:00"), AutoDeployChoice.daily)
    expect("deploy choice: nothing set is off", AutoDeployChoice.from(everyMinutes: nil, dailyAt: nil), AutoDeployChoice.off)
    expect("deploy args: off", AutoDeployChoice.off.args(at: "08:00", skipFailed: true), ["schedule", "off"])
    expect("deploy args: minutes", AutoDeployChoice.every(15).args(at: "08:00", skipFailed: false), ["schedule", "every", "15m"])
    expect("deploy args: whole hours", AutoDeployChoice.every(120).args(at: "08:00", skipFailed: true), ["schedule", "every", "2h", "--skip-failed"])
    expect("deploy args: daily", AutoDeployChoice.daily.args(at: "07:30", skipFailed: false), ["schedule", "daily", "07:30"])
    expect("autofix minutes: the list", AutofixChoice.minutes(including: nil), [10, 15, 30, 60, 120])
    expect("autofix minutes: a known one adds nothing", AutofixChoice.minutes(including: 30), [10, 15, 30, 60, 120])
    expect("autofix minutes: an odd one is kept, in order", AutofixChoice.minutes(including: 45), [10, 15, 30, 45, 60, 120])
    expect("no rated project, nothing to the phone", RiskShare.risks([]) == nil, true)
}
