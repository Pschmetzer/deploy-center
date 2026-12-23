// Deploy Center — what both built-in browsers (AppBrowser.swift, ClaudeBrowser.swift) do the same for a page: its
// file and question panels.

import AppKit
import WebKit

/// The delegate of a browser's web views. The browsers override what differs; the methods they override stand here too,
/// so WebKit knows them.
class WebPageDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { .allow }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webViewDidClose(_ webView: WKWebView) {}

    // MARK: panels

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let p = NSOpenPanel()
        p.canChooseDirectories = parameters.allowsDirectories
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        return p.runModal() == .OK ? p.urls : nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = ask(message, frame, [L("OK", "OK")])
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        ask(message, frame, [L("OK", "OK"), L("Cancel", "Abbrechen")]) == .alertFirstButtonReturn
    }
    /// The site's name is the title, so a page's words do not pass for the app's.
    private func ask(_ message: String, _ frame: WKFrameInfo, _ buttons: [String]) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.messageText = L("\(frame.securityOrigin.host) says", "\(frame.securityOrigin.host) meldet")
        a.informativeText = message
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal()
    }
}
