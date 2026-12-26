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
    static func exists(_ project: String, before: Bool) -> Bool { FileManager.default.fileExists(atPath: file(project, before: before).path) }
    /// When the picture was taken (the file's own time: a failed picture leaves the old one with its old time).
    static func date(_ project: String, before: Bool) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file(project, before: before).path))?[.modificationDate] as? Date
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
        guard UserDefaults.standard.bool(forKey: phoneKey) else { return }
        if let png = await Shooter().png(url, width: 390, height: 844, agent: phoneAgent) { keep(png, project: phone(project)) }
    }

    /// A second picture as a phone shows the site, kept under a name of its own.
    static let phoneKey = "siteShotsPhone"
    static func phone(_ project: String) -> String { project + " phone" }
    static let phoneAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// The address check asks DNS: off the main thread.
    nonisolated static func allowed(_ url: URL?) async -> Bool { await Task.detached { PublicRedirect.allows(url) }.value }

    @MainActor final class Shooter: NSObject, WKNavigationDelegate {
        private var done: CheckedContinuation<Bool, Never>?

        func png(_ url: URL, width: CGFloat = 1280, height: CGFloat = 800, agent: String? = nil) async -> Data? {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: c)
            web.customUserAgent = agent
            web.navigationDelegate = self
            // A web view in no window often draws nothing: one far off screen, never shown.
            let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: width, height: height), styleMask: .borderless,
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
    @AppStorage(SiteShot.phoneKey) private var phone = false

    var body: some View {
        Section {
            Toggle(L("Keep a picture of the site after going live", "Nach dem Live-Gang ein Bild der Seite behalten"), isOn: $on)
            Toggle(L("Also in phone width", "Auch in Handy-Breite"), isOn: $phone).disabled(!on)
            Text(L("Stored only on this Mac: the last two per project, to compare before and after in the project's details.",
                   "Nur auf diesem Mac: die letzten zwei je Projekt, zum Vergleich vorher/nachher in den Projektdetails."))
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text(L("Pictures of the site", "Bilder der Seite")) }
    }
}

enum SiteShotDiff {
    /// Share of changed pixels and a red mask over them. Both pictures are scaled to the same small size first,
    /// so single anti-aliased pixels do not count; local only (CoreGraphics).
    static func compare(_ a: NSImage, _ b: NSImage) -> (percent: Double, mask: NSImage)? {
        let w = 320, h = 200
        func pixels(_ img: NSImage) -> [UInt8]? {
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let data = ctx.data else { return nil }
            return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        }
        guard let pa = pixels(a), let pb = pixels(b) else { return nil }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        var changed = 0
        for p in 0..<(w * h) {
            let o = p * 4
            let d = abs(Int(pa[o]) - Int(pb[o])) + abs(Int(pa[o + 1]) - Int(pb[o + 1])) + abs(Int(pa[o + 2]) - Int(pb[o + 2]))
            if d > 60 { // small colour shifts are ignored
                changed += 1
                out[o] = 255; out[o + 3] = 150
            }
        }
        let data = Data(out) as CFData
        guard let provider = CGDataProvider(data: data),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return (Double(changed) * 100 / Double(w * h), NSImage(cgImage: cg, size: NSSize(width: w, height: h)))
    }
}

/// "Before / after" in the project's details: from the first picture on, with the time of each.
struct SiteShotButton: View {
    let project: String
    @State private var open = false

    // None in the demo: the pictures show the real sites behind the made-up names.
    private var count: Int { Demo.on ? 0 : [true, false].filter { SiteShot.exists(project, before: $0) }.count }

    var body: some View {
        if count == 1 {
            Text(L("Before: from the next deploy on", "Vorher gibt es ab dem nächsten Deploy")).font(.caption).foregroundStyle(.secondary)
            Button(L("Picture of the site …", "Bild der Seite …")) { open = true }.buttonStyle(.link)
                .sheet(isPresented: $open) { SiteShotSheet(project: project, open: $open) }
        } else if count == 2 {
            Button(L("Before / after …", "Vorher / nachher …")) { open = true }.buttonStyle(.link)
                .sheet(isPresented: $open) { SiteShotSheet(project: project, open: $open) }
        }
    }
}

struct SiteShotSheet: View {
    let project: String
    @Binding var open: Bool
    @State private var mode = 0 // 0 side by side, 1 overlay, 2 changes marked
    @State private var mix = 0.5
    @State private var enlarged: Big?
    /// 0 desktop, 1 phone width, 2 both next to each other.
    @State private var width = 0
    private var phone: Bool { width == 1 }
    /// The pictures shown: the desktop ones, or those in phone width.
    private var name: String { phone ? SiteShot.phone(project) : project }

    private func image(_ before: Bool, of key: String? = nil) -> NSImage? { NSImage(contentsOf: SiteShot.file(key ?? name, before: before)) }
    private func stamp(_ before: Bool, of key: String? = nil) -> String {
        let side = before ? L("Before", "Vorher") : L("After", "Nachher")
        guard let d = SiteShot.date(key ?? name, before: before) else { return side }
        return side + " · " + uiDate(d, time: .shortened)
    }
    private func picture(_ before: Bool, of key: String? = nil) -> some View {
        VStack {
            Text(stamp(before, of: key)).font(.headline)
            if let i = image(before, of: key) {
                Image(nsImage: i).resizable().scaledToFit()
                    .onTapGesture { enlarged = Big(before: before, key: key ?? name) }
                    .accessibilityLabel(before ? L("The site before", "Die Seite vorher") : L("The site after", "Die Seite nachher"))
                    .accessibilityAddTraits(.isButton)
            } else {
                Text(L("No picture yet", "Noch kein Bild")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    var body: some View {
        let both = image(true) != nil && image(false) != nil
        VStack(spacing: 12) {
            if width != 0 || SiteShot.exists(SiteShot.phone(project), before: false) {
                Picker(L("Width", "Breite"), selection: $width) {
                    Text(L("Desktop", "Desktop")).tag(0)
                    Text(L("Phone", "Handy")).tag(1)
                    Text(L("Both", "Beide")).tag(2)
                }.pickerStyle(.segmented).fixedSize()
            }
            if both, width != 2 {
                Picker("", selection: $mode) {
                    Text(L("Side by side", "Nebeneinander")).tag(0)
                    Text(L("Overlay", "Überlagert")).tag(1)
                    Text(L("Changes", "Änderungen")).tag(2)
                }.pickerStyle(.segmented).labelsHidden()
            }
            Group {
                if width == 2 {
                    // Desktop and phone next to each other, before above after.
                    VStack(spacing: 8) {
                        ForEach([true, false], id: \.self) { before in
                            HStack(alignment: .top, spacing: 12) {
                                picture(before, of: project)
                                picture(before, of: SiteShot.phone(project)).frame(maxWidth: 240)
                            }
                        }
                    }
                } else if mode == 1, let b = image(true), let a = image(false) {
                    VStack {
                        Text(stamp(true) + "  →  " + stamp(false)).font(.headline)
                        ZStack {
                            Image(nsImage: b).resizable().scaledToFit()
                            Image(nsImage: a).resizable().scaledToFit().opacity(mix)
                        }
                        Slider(value: $mix, in: 0...1) { Text(L("Before to after", "Vorher zu nachher")) }
                    }
                } else if mode == 2, let b = image(true), let a = image(false) {
                    if let diff = SiteShotDiff.compare(b, a) {
                        VStack {
                            Text(L("\(String(format: "%.1f", diff.percent)) % changed", "\(String(format: "%.1f", diff.percent)) % geändert")).font(.headline)
                            ZStack {
                                Image(nsImage: a).resizable().scaledToFit()
                                Image(nsImage: diff.mask).resizable().scaledToFit()
                            }
                            Text(L("Red: areas that differ (small colour shifts are ignored). Computed on this Mac.",
                                   "Rot: Bereiche, die sich unterscheiden (kleine Farbabweichungen zählen nicht). Auf diesem Mac gerechnet."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(L("The pictures could not be compared.", "Die Bilder ließen sich nicht vergleichen."))
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) { picture(true); picture(false) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button(L("Show in Finder", "Im Finder zeigen")) {
                    let urls = [true, false].map { SiteShot.file(name, before: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
                if let a = image(false) {
                    ShareLink(item: SiteShot.file(name, before: false), preview: SharePreview(L("The site after", "Die Seite nachher"), image: Image(nsImage: a)))
                }
                Spacer()
                Button(L("Close", "Schließen")) { open = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16).frame(minWidth: 700, idealWidth: 1200, maxWidth: .infinity, minHeight: 420, idealHeight: 760, maxHeight: .infinity)
        .sheet(item: $enlarged) { big in
            VStack {
                Text(stamp(big.before, of: big.key)).font(.headline)
                if let i = image(big.before, of: big.key) {
                    ScrollView([.horizontal, .vertical]) { Image(nsImage: i) }
                }
                Button(L("Close", "Schließen")) { enlarged = nil }.keyboardShortcut(.cancelAction)
            }.padding(16).frame(minWidth: 700, minHeight: 500)
        }
    }

    private struct Big: Identifiable { let before: Bool; let key: String; var id: String { "\(before) \(key)" } }
}
