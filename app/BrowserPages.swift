// Deploy Center — what both built-in browsers (AppBrowser.swift, ClaudeBrowser.swift) do the same for a page: its
// file and question panels, its downloads and saying that it did not load.

import AppKit
import SwiftUI
import WebKit

/// What the browsers have to say under their toolbar.
@MainActor final class BrowserStatus: ObservableObject {
    static let shared = BrowserStatus()
    struct Failure { let url: URL?; let text: String }
    /// The page that did not load, per web view.
    @Published var failures: [ObjectIdentifier: Failure] = [:]
    @Published var saved: URL?
    @Published var downloadError: String?

    /// Cancelled loads and the ones the browser stopped itself (a rule, a download, a media file) are no failure.
    nonisolated static func isFailure(_ e: Error) -> Bool {
        let e = e as NSError
        if e.domain == NSURLErrorDomain { return e.code != NSURLErrorCancelled }
        return !(e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204))
    }

    /// Where a download goes: the server's name without any path or leading dot, numbered so nothing is overwritten.
    nonisolated static func destination(_ suggested: String, in folder: URL, taken: (URL) -> Bool) -> URL {
        var name = suggested.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var url = folder.appendingPathComponent(name), n = 1
        while taken(url) {
            n += 1
            url = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
        }
        return url
    }
}

struct BrowserStatusRows: View {
    let web: WKWebView?
    @ObservedObject var status = BrowserStatus.shared

    var body: some View {
        if let web, let f = status.failures[ObjectIdentifier(web)] {
            row(f.text) {
                if let u = f.url { Button(L("Reload", "Neu laden")) { web.load(URLRequest(url: u)) } }
            }
        }
        if let file = status.saved {
            row(L("Saved to Downloads: ", "In Downloads gespeichert: ") + Demo.mask(file.lastPathComponent)) {
                Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                Button(L("Done", "Fertig")) { status.saved = nil }
            }
        }
        if let e = status.downloadError {
            row(e) { Button(L("Done", "Fertig")) { status.downloadError = nil } }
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
class WebPageDelegate: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    /// The file of each running download.
    private var files: [ObjectIdentifier: URL] = [:]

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
        guard let window = webView.window else { return p.runModal() == .OK ? p.urls : nil }
        return await p.beginSheetModal(for: window) == .OK ? p.urls : nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, webView, frame, [L("OK", "OK")])
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, webView, frame, [L("OK", "OK"), L("Cancel", "Abbrechen")]) == .alertFirstButtonReturn
    }
    /// The site's name is the title, so a page's words do not pass for the app's. A page nobody sees (a background
    /// sign-in check, a tab that is not shown) gets no dialog over other work: its confirm() stays "no".
    private func ask(_ message: String, _ webView: WKWebView, _ frame: WKFrameInfo, _ buttons: [String]) async -> NSApplication.ModalResponse {
        guard let window = webView.window, window.isVisible else { return .cancel }
        let a = NSAlert()
        a.messageText = L("\(frame.securityOrigin.host) says", "\(frame.securityOrigin.host) meldet")
        a.informativeText = message
        buttons.forEach { a.addButton(withTitle: $0) }
        return await a.beginSheetModal(for: window)
    }

    // MARK: downloads

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        Self.isDownload(navigationResponse.response, showable: navigationResponse.canShowMIMEType, mainFrame: navigationResponse.isForMainFrame) ? .download : .allow
    }
    /// An answer the server marks as an attachment, or a whole page of a kind the browser cannot show.
    nonisolated static func isDownload(_ response: URLResponse, showable: Bool, mainFrame: Bool) -> Bool {
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return disposition.lowercased().hasPrefix("attachment") || (mainFrame && !showable)
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }
        let file = BrowserStatus.destination(suggestedFilename, in: folder) { u in
            FileManager.default.fileExists(atPath: u.path) || files.values.contains(u)
        }
        files[ObjectIdentifier(download)] = file
        return file
    }
    func downloadDidFinish(_ download: WKDownload) {
        guard var file = files.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Marked as from the web, as a browser does: macOS checks it before it first runs.
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try? file.setResourceValues(values)
        BrowserStatus.shared.downloadError = nil
        BrowserStatus.shared.saved = file
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        files[ObjectIdentifier(download)] = nil
        BrowserStatus.shared.downloadError = L("The download failed: ", "Der Download ist fehlgeschlagen: ") + error.localizedDescription
    }
}
