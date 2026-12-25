// The build stamp, the command timing line and the GitHub use per reload.
import Foundation

func suite_backlog_u14() {
    expect("build stamp: both", BuildStamp.line(commit: "1a2b3c4", compiler: "Swift 6"), "build 1a2b3c4, Swift 6")
    expect("build stamp: no commit", BuildStamp.line(commit: "", compiler: "Swift 6"), "Swift 6")
    expect("build stamp: nothing", BuildStamp.line(commit: nil, compiler: nil), "")
    expect("timing: changed", CommandTiming.line(["changed", "--json"], seconds: 2.34), "deploys changed --json: 2.3 s")
    expect("timing: a list", CommandTiming.line(["vercel", "json"], seconds: 1), "deploys vercel json: 1.0 s")
    expect("timing: other commands are not logged", CommandTiming.line(["costs", "14"], seconds: 9), "nil")
    expect("github use: first reading", GitHubUse.used(before: nil, remaining: 4900, limit: 5000, reset: 1), "nil")
    expect("github use: same hour", GitHubUse.used(before: (4908, 1), remaining: 4870, limit: 5000, reset: 1), 38)
    expect("github use: new hour", GitHubUse.used(before: (100, 1), remaining: 4990, limit: 5000, reset: 2), 10)
}
