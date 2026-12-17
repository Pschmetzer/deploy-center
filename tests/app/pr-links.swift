// The PR links of a project's detail: GitHub pull requests and GitLab merge requests.
import Foundation

@MainActor func suite_pr_links() {
    expect("shipped GitHub link", Shipped.prURL(repo: "me/app", n: 7)?.absoluteString ?? "nil", "https://github.com/me/app/pull/7")
    expect("shipped GitLab link", Shipped.prURL(repo: "gitlab.com/group/sub/app", n: 7)?.absoluteString ?? "nil", "https://gitlab.com/group/sub/app/-/merge_requests/7")
    expect("shipped link needs owner and name", Shipped.prURL(repo: "app", n: 7)?.absoluteString ?? "nil", "nil")
    expect("shipped link refuses a URL", Shipped.prURL(repo: "https://x.test/a/b", n: 7)?.absoluteString ?? "nil", "nil")
    expect("shipped link refuses three parts without a host", Shipped.prURL(repo: "a/b/c", n: 7)?.absoluteString ?? "nil", "nil")
    expect("shipped link needs a number", Shipped.prURL(repo: "me/app", n: 0)?.absoluteString ?? "nil", "nil")
    expect("GitLab is not called GitHub", Shipped.openLabel(repo: "gitlab.com/g/app", n: 3).contains("GitHub"), false)
}
