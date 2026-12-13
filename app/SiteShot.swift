// Deploy Center — a picture of the site after going live, kept on this Mac next to the one from the deploy before,
// so both can be looked at side by side. Off until switched on; only the project's own https address is loaded.

import SwiftUI
import WebKit

enum SiteShot {
    static let key = "siteShots"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }

    static func fileName(_ project: String) -> String {
        String(project.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" })
    }
    static var dir: URL { AppDirs.support.appendingPathComponent("siteshots") }
    static func file(_ project: String, before: Bool) -> URL {
        dir.appendingPathComponent(fileName(project) + (before ? "-before.png" : "-after.png"))
    }
    static func has(_ project: String) -> Bool {
        [true, false].allSatisfy { FileManager.default.fileExists(atPath: file(project, before: $0).path) }
    }

    /// The last picture becomes "before", this one "after".
    static func keep(_ png: Data, project: String) {
        let fm = FileManager.default, after = file(project, before: false), before = file(project, before: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: after.path) {
            try? fm.removeItem(at: before)
            try? fm.moveItem(at: after, to: before)
        }
        try? png.write(to: after, options: .atomic)
    }

    @MainActor static func take(_ url: URL, project: String) async {
        guard on, !Demo.on, url.scheme == "https", await allowed(url) else { return }
        let shooter = Shooter()
        if let png = await shooter.png(url) { keep(png, project: project) }
    }

    /// The address check asks DNS: off the main thread.
    nonisolated static func allowed(_ url: URL?) async -> Bool { await Task.detached { PublicRedirect.allows(url) }.value }

    @MainActor final class Shooter: NSObject, WKNavigationDelegate {
        private var done: CheckedContinuation<Bool, Never>?

        func png(_ url: URL) async -> Data? {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: c)
            web.navigationDelegate = self
            // A web view in no window often draws nothing: one far off screen, never shown.
            let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1280, height: 800), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isExcludedFromWindowsMenu = true
            window.contentView = web
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            let loaded = await withCheckedContinuation { cont in
                done = cont
                web.load(URLRequest(url: url, timeoutInterval: 20))
                Task { try? await Task.sleep(nanoseconds: 25_000_000_000); finish(false) }
            }
            guard loaded else { web.stopLoading(); return nil }
            // Fonts and scripts draw after the load ends.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let image = try? await web.takeSnapshot(configuration: nil), let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        }

        private func finish(_ ok: Bool) { done?.resume(returning: ok); done = nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame ?? true else { return .allow }
            return await SiteShot.allowed(action.request.url) ? .allow : .cancel
        }
    }
}

struct SiteShotSettings: View {
    @AppStorage(SiteShot.key) private var on = false

    var body: some View {
        Section {
            Toggle(L("Keep a picture of the site after going live", "Nach dem Live-Gang ein Bild der Seite behalten"), isOn: $on)
            Text(L("Stored only on this Mac: the last two per project, to compare before and after in the project's details.",
                   "Nur auf diesem Mac: die letzten zwei je Projekt, zum Vergleich vorher/nachher in den Projektdetails."))
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text(L("Pictures of the site", "Bilder der Seite")) }
    }
}

/// "Before / after" in the project's details, once there are two pictures.
struct SiteShotButton: View {
    let project: String
    @State private var open = false

    var body: some View {
        if SiteShot.has(project) {
            Button(L("Before / after …", "Vorher / nachher …")) { open = true }.buttonStyle(.link)
                .sheet(isPresented: $open) {
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach([true, false], id: \.self) { before in
                                VStack {
                                    Text(before ? L("Before", "Vorher") : L("After", "Nachher")).font(.headline)
                                    if let i = NSImage(contentsOf: SiteShot.file(project, before: before)) {
                                        Image(nsImage: i).resizable().scaledToFit()
                                            .accessibilityLabel(before ? L("The site before", "Die Seite vorher") : L("The site after", "Die Seite nachher"))
                                    }
                                }
                            }
                        }
                        Button(L("Close", "Schließen")) { open = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding(16).frame(width: 900, height: 420)
                }
        }
    }
}
