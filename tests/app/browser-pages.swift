// What both built-in browsers do for a page (app/BrowserPages.swift): that WebKit finds the panel methods.

import WebKit

@MainActor func suite_browser_pages() {
    let wanted = ["webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
                  "webView:decidePolicyForNavigationAction:decisionHandler:",
                  "webView:didFinishNavigation:",
                  "webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:"]
    for nav: NSObject in [BrowserNav(AppBrowser.shared), ClaudeBrowserNav()] {
        expect("browser: WebKit finds every method of \(type(of: nav))", wanted.filter { !nav.responds(to: NSSelectorFromString($0)) }, [])
    }
}
