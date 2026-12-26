// What both built-in browsers do for a page (app/BrowserPages.swift): download names, load errors, and that WebKit
// finds the panel, download and error methods.

import WebKit

@MainActor func suite_browser_pages() {
    let folder = URL(fileURLWithPath: "/tmp/downloads")
    let name = { (s: String, taken: Set<String>) in BrowserStatus.destination(s, in: folder) { taken.contains($0.lastPathComponent) }.path }
    expect("download: the name", name("log.txt", []), "/tmp/downloads/log.txt")
    expect("download: nothing is overwritten", name("log.txt", ["log.txt", "log 2.txt"]), "/tmp/downloads/log 3.txt")
    expect("download: no way out of the folder", name("../../.zshrc", []), "/tmp/downloads/-..-.zshrc")
    expect("download: no hidden file", name(".zshrc", []), "/tmp/downloads/zshrc")
    expect("download: a name after all", name("..", []), "/tmp/downloads/download")

    let error = { (domain: String, code: Int) in BrowserStatus.isFailure(NSError(domain: domain, code: code)) }
    expect("load: offline is a failure", error(NSURLErrorDomain, NSURLErrorNotConnectedToInternet), true)
    expect("load: cancelled is none", error(NSURLErrorDomain, NSURLErrorCancelled), false)
    expect("load: stopped by the browser's own rule is none", error("WebKitErrorDomain", 102), false)

    let wanted = ["webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:decidePolicyForNavigationAction:decisionHandler:", "webView:decidePolicyForNavigationResponse:decisionHandler:",
                  "webView:navigationAction:didBecomeDownload:", "webView:navigationResponse:didBecomeDownload:",
                  "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:", "downloadDidFinish:",
                  "download:didFailWithError:resumeData:", "webView:didFailProvisionalNavigation:withError:", "webView:didFinishNavigation:",
                  "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"]
    expect("browser: a closed window drops web pages only", [AppBrowser.parks(AppBrowser.chatGPT, keep: false), AppBrowser.parks(AppBrowser.chatGPT, keep: true),
                                                           AppBrowser.parks(URL(string: "about:blank"), keep: false), AppBrowser.parks(nil, keep: false)], [true, false, false, false])
    for nav: NSObject in [BrowserNav(AppBrowser.shared), ClaudeBrowserNav()] {
        expect("browser: WebKit finds every method of \(type(of: nav))", wanted.filter { !nav.responds(to: NSSelectorFromString($0)) }, [])
    }

    let load = { (shown: String?, now: String?) in ClaudeBrowser.mustLoad("session_a", shown: shown, now: now.flatMap { URL(string: $0) }) }
    expect("session page: a new choice loads", [load(nil, nil), load("session_b", "https://claude.ai/code/session_a")], [true, true])
    expect("session page: another session in the shared view loads again", load("session_a", "https://claude.ai/code/session_b"), true)
    expect("session page: the right one, a sign-in and other pages stay",
           [load("session_a", "https://claude.ai/code/session_a?x=1"), load("session_a", "https://claude.ai/login?returnTo=%2Fcode%2Fsession_b"),
            load("session_a", "https://accounts.google.com/o/session_b"), load("session_a", "https://claude.ai/code"), load("session_a", nil)],
           [false, false, false, false, false])
}
