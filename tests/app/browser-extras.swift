// The browser's extras (BrowserChatGPT, BrowserGitHub, BrowserUsage, BrowserSearch): pure parts only, with made-up data.
import Foundation

@MainActor func suite_browser_extras() {
    let a = CodexThreads.Entry(id: "1", title: "Fix the parser bug", cwd: nil, updated: 1)
    let b = CodexThreads.Entry(id: "2", title: "Dinner ideas", cwd: "/srv/demo/.codex/chat", updated: 2)
    let c = CodexThreads.Entry(id: "3", title: "Notes", cwd: "/srv/demo/work/demo-app", updated: 3)
    expect("browser: a task title is a candidate", ChatGPTCandidate.isCandidate(title: a.title, cwd: a.cwd, home: "/srv/demo"), true)
    expect("browser: chat in ~/.codex is none", ChatGPTCandidate.isCandidate(title: b.title, cwd: b.cwd, home: "/srv/demo"), false)
    expect("browser: a project folder is a candidate", ChatGPTCandidate.isCandidate(title: c.title, cwd: c.cwd, home: "/srv/demo"), true)
    expect("browser: search keeps matches", ChatGPTCandidate.filter([a, b, c], query: "dinner", onlyCandidates: false).map(\.id), ["2"])
    expect("browser: the filter keeps candidates", ChatGPTCandidate.filter([a, b, c], query: "", onlyCandidates: true).map(\.id).sorted(), ["1", "3"])
    expect("browser: code in a conversation", ChatGPTCandidate.isCandidate(messages: [ChatGPTMessage(role: "assistant", text: "```swift\nx\n```")]), true)
    expect("browser: only names tell the sign-in", ChatGPTLogin.signedIn(cookieNames: ["__Secure-next-auth.session-token.0"]), true)
    expect("browser: no cookie, not signed in", ChatGPTLogin.signedIn(cookieNames: ["_cfuvid"]), false)
    let pr = GitHubPR.parse(URL(string: "https://github.com/acme/demo/pull/12/files"))
    expect("browser: a pull request address", "\(pr?.repo ?? "") \(pr?.number ?? 0)", "acme/demo 12")
    expect("browser: a look-alike host is no pull request", GitHubPR.parse(URL(string: "https://github.com.evil.test/a/b/pull/1")) == nil, true)
    expect("browser: an issue is no pull request", GitHubPR.parse(URL(string: "https://github.com/acme/demo/issues/3")) == nil, true)
    let hits = [BrowserSearch.Hit(id: "p:1", kind: .pullRequest, title: "Add widget", detail: "acme/demo#1", url: nil)]
    expect("browser: every word must match", BrowserSearch.hits("widget demo", claude: [], chatgpt: [], prs: hits).count, 1)
    expect("browser: a missing word finds nothing", BrowserSearch.hits("widget other", claude: [], chatgpt: [], prs: hits).count, 0)
    expect("browser: no query, no hits", BrowserSearch.hits("  ", claude: [], chatgpt: [], prs: hits).count, 0)
    expect("browser: no figures, a dash", BrowserUsageText.line(nil), "–")
    // WebKit finds these by name only: a method that is a little off is silently never called.
    let wanted = ["webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:",
                  "webView:decidePolicyForNavigationAction:decisionHandler:",
                  "webView:decidePolicyForNavigationResponse:decisionHandler:",
                  "webView:navigationAction:didBecomeDownload:",
                  "webView:navigationResponse:didBecomeDownload:",
                  "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:"]
    for nav in [BrowserNav(AppBrowser.shared), ClaudeBrowserNav()] as [WebPageDelegate] {
        expect("browser: \(type(of: nav)) answers the page", wanted.filter { !nav.responds(to: NSSelectorFromString($0)) }, [])
    }
    let site = URL(string: "https://shop.example/f")!
    func answer(_ disposition: String) -> URLResponse {
        HTTPURLResponse(url: site, statusCode: 200, httpVersion: nil, headerFields: ["Content-Disposition": disposition])!
    }
    expect("browser: an attachment is saved", WebPageDelegate.isDownload(answer("Attachment; filename=a.txt"), showable: true, mainFrame: false), true)
    expect("browser: a page is shown", WebPageDelegate.isDownload(answer("inline"), showable: true, mainFrame: true), false)
    expect("browser: an unshowable page is saved", WebPageDelegate.isDownload(answer("inline"), showable: false, mainFrame: true), true)
}
