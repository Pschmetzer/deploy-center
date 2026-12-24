// Deploy Center — memory of the built-in browser: ten minutes after its window was closed (and it is not docked), the
// pages are dropped. Address, title and cookie store are kept, and the tabs load again the next time the browser is shown.

import AppKit
import WebKit

extension AppBrowser {
    struct Parked {
        let title: String
        let url: URL
        let account: String?
        let storeKey: String
        /// Held here, so cookies without an end date stay.
        let store: WKWebsiteDataStore
        let front: Bool
    }

    static let parkAfter: UInt64 = 600

    /// Whether a tab may be dropped: a web page, and no sign-in, key wait or handover uses it. Pure.
    nonisolated static func parks(_ url: URL?, keep: Bool) -> Bool {
        !keep && ["http", "https"].contains(url?.scheme?.lowercased() ?? "")
    }

    func scheduleRelease() {
        releasing?.cancel()
        releasing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.parkAfter * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.release()
        }
    }

    private func release() {
        guard !docked, window?.isVisible != true else { return }
        let gone = tabs.filter { Self.parks($0.url, keep: $0.keep) }
        guard !gone.isEmpty else { return }
        parked += gone.compactMap { t in
            t.url.map { Parked(title: t.title, url: $0, account: t.account, storeKey: t.storeKey, store: t.web.configuration.websiteDataStore, front: t.id == current) }
        }
        for t in gone { close(t.id) }
        parkedCurrent = current
        // The closed window still holds the page it showed.
        window?.contentView = nil
        window = nil
    }

    /// Loads the dropped tabs again, before the ones made since.
    func restore() {
        releasing?.cancel(); releasing = nil
        guard !parked.isEmpty else { return }
        var front: UUID?
        let back = parked.map { p -> BrowserTab in
            let c = WKWebViewConfiguration(); c.websiteDataStore = p.store
            let t = BrowserTab(web: makeWeb(c, claude: p.account != nil), account: p.account)
            t.storeKey = p.storeKey
            t.title = p.title
            t.web.load(URLRequest(url: p.url))
            if p.front { front = t.id }
            return t
        }
        parked = []
        // A tab chosen since then stays in front.
        let untouched = current == parkedCurrent
        tabs = back + tabs
        if untouched || current == nil { current = front ?? tabs.first?.id }
    }
}
