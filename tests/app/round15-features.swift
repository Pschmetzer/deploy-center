// App tests, round 15: deep links, status pages. Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round15_features() {
    func act(_ s: String) -> String { DeepLink.action(URL(string: s)!).map { "\($0.kind) \($0.project)" } ?? "none" }
    expect("deep link: select", act("deploycenter://select?project=shop"), "select shop")
    expect("deep link: log with a platform", act("deploycenter://log?project=render:shop"), "log render:shop")
    expect("deep link: nothing that starts a build", act("deploycenter://deploy?project=shop"), "none")
    expect("deep link: no project", act("deploycenter://log"), "none")
    expect("deep link: other scheme", act("https://log?project=shop"), "none")
    expect("deep link: empty project", act("deploycenter://log?project=%20"), "none")

    expect("deep link: log line", DeepLink.action(URL(string: "deploycenter://log?project=shop&line=42")!)?.line ?? 0, 42)
    expect("deep link: line is only for a log", DeepLink.action(URL(string: "deploycenter://select?project=shop&line=42")!)?.line, nil as Int?)
    expect("deep link: bad lines dropped", ["0", "-3", "abc", "", "2000000"].map { DeepLink.lineNumber($0) }, [nil, nil, nil, nil, nil] as [Int?])
    expect("deep link: no line", DeepLink.action(URL(string: "deploycenter://log?project=shop")!)?.line, nil as Int?)

    let two = ProviderInfo.watchedGitHosts(repos: ["acme/shop", nil]).map(\.label)
    expect("status: GitHub only without GitLab repos", two, ["GitHub"])
    expect("status: GitLab with a gitlab.com repo", ProviderInfo.watchedGitHosts(repos: ["gitlab.com/team/shop"]).map(\.label), ["GitHub", "GitLab"])
}
