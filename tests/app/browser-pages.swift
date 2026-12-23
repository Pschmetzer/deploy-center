// What both built-in browsers do for a page (app/BrowserPages.swift): load errors, and that WebKit finds
// the panel and error methods.

import WebKit

@MainActor func suite_browser_pages() {
    let error = { (domain: String, code: Int) in BrowserStatus.isFailure(NSError(domain: domain, code: code)) }
    expect("load: offline is a failure", error(NSURLErrorDomain, NSURLErrorNotConnectedToInternet), true)
    expect("load: cancelled is none", error(NSURLErrorDomain, NSURLErrorCancelled), false)
    expect("load: stopped by the browser's own rule is none", error("WebKitErrorDomain", 102), false)

    let wanted = ["webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:decidePolicyForNavigationAction:decisionHandler:",
                  "webView:didFailProvisionalNavigation:withError:", "webView:didFinishNavigation:",
                  "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"]
    for nav: NSObject in [BrowserNav(AppBrowser.shared), ClaudeBrowserNav()] {
        expect("browser: WebKit finds every method of \(type(of: nav))", wanted.filter { !nav.responds(to: NSSelectorFromString($0)) }, [])
    }
}
