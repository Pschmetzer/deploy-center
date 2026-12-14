import Foundation

@MainActor func suite_r33_rest() {
    expect("file: is an operator", SearchQuery("file:migrations").file ?? "", "migrations")
    expect("a job that runs at once never deploys or merges", BackgroundJob.runNow.keys.sorted(), ["evening", "guard", "morning"])
    expect("no rated project, nothing to the phone", RiskShare.risks([]) == nil, true)
}
