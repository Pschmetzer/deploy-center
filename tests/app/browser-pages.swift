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
}
