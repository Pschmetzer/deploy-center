// Deploy Center — what both built-in browsers (AppBrowser.swift, ClaudeBrowser.swift) do the same for a page: its
// file and question panels and saying that it did not load.

import AppKit
import SwiftUI
import WebKit

/// What the browsers have to say under their toolbar.
@MainActor final class BrowserStatus: ObservableObject {
    static let shared = BrowserStatus()
    struct Failure { let url: URL?; let text: String }
    /// The page that did not load, per web view.
    @Published var failures: [ObjectIdentifier: Failure] = [:]

    /// Cancelled loads and the ones the browser stopped itself (a rule, a download, a media file) are no failure.
    nonisolated static func isFailure(_ e: Error) -> Bool {
        let e = e as NSError
        if e.domain == NSURLErrorDomain { return e.code != NSURLErrorCancelled }
        return !(e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204))
    }
}

struct BrowserStatusRows: View {
    let web: WKWebView?
    @ObservedObject private var status = BrowserStatus.shared

    var body: some View {
        if let web, let f = status.failures[ObjectIdentifier(web)] {
            row(f.text) {
                if let u = f.url { Button(L("Reload", "Neu laden")) { web.load(URLRequest(url: u)) } }
            }
        }
    }

    private func row(_ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer()
            buttons()
        }
        .controlSize(.small).padding(.horizontal, 8).padding(.vertical, 2)
    }
}

/// The delegate of a browser's web views. The browsers override what differs; the methods they override stand here too,
/// so WebKit knows them.
class WebPageDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy { .allow }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webViewDidClose(_ webView: WKWebView) {}

    // MARK: load errors

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        BrowserStatus.shared.failures[ObjectIdentifier(webView)] = nil
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }

    private func failed(_ web: WKWebView, _ error: Error) {
        guard BrowserStatus.isFailure(error) else { return }
        let url = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? web.url
        BrowserStatus.shared.failures[ObjectIdentifier(web)] = .init(url: url, text: L("The page did not load: ", "Die Seite wurde nicht geladen: ") + error.localizedDescription)
    }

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
