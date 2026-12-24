// Deploy Center — what a web page asks the browser to show: the file picker, alert and confirm, and saving a
// download. WebKit does nothing for any of these on its own. The delegates of the built-in browsers inherit it.

import AppKit
import WebKit

/// The methods the two browsers have of their own are declared here too and overridden there: an optional
/// method that only a subclass declares is not reliably seen by WebKit.
@MainActor class WebPanels: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {

    // MARK: overridden by the browsers

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { .allow }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webViewDidClose(_ webView: WKWebView) {}

    // MARK: files and dialogs

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        return await Self.ok(panel, on: webView.window) ? panel.urls : nil
    }

    // A page nobody sees (a background sign-in check, a tab that is not shown) gets WebKit's silent answer:
    // no dialog pops up over other work, and confirm() stays "no".

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        guard let window = webView.window, window.isVisible else { return }
        let a = Self.dialog(message, from: frame)
        a.addButton(withTitle: "OK")
        _ = await a.beginSheetModal(for: window)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard let window = webView.window, window.isVisible else { return false }
        let a = Self.dialog(message, from: frame)
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: L("Cancel", "Abbrechen")).keyEquivalent = "\u{1b}"
        return await a.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// The site's name heads the dialog, so a page cannot pass its text off as the app's own question.
    private static func dialog(_ message: String, from frame: WKFrameInfo) -> NSAlert {
        let a = NSAlert()
        a.messageText = L("\(frame.securityOrigin.host) says:", "\(frame.securityOrigin.host) meldet:")
        a.informativeText = message
        return a
    }
    private static func ok(_ panel: NSSavePanel, on window: NSWindow?) async -> Bool {
        if let window { return await panel.beginSheetModal(for: window) == .OK }
        return panel.runModal() == .OK
    }

    // MARK: downloads

    /// An answer the server marks as an attachment, or a whole page of a kind the browser cannot show.
    nonisolated static func isDownload(_ response: URLResponse, showable: Bool, mainFrame: Bool) -> Bool {
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return disposition.lowercased().hasPrefix("attachment") || (mainFrame && !showable)
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        Self.isDownload(response.response, showable: response.canShowMIMEType, mainFrame: response.isForMainFrame) ? .download : .allow
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    /// Where to save it: the person chooses; "Cancel" drops the download.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard await Self.ok(panel, on: download.webView?.window), let url = panel.url else { return nil }
        // WebKit fails on an existing file and the panel already asked to replace it. To the Trash, in case the download fails.
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        return url
    }
}
