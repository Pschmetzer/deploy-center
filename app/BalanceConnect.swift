// Deploy Center — "Connect" in the credit card: you sign in to a service's billing page once, in the app's own browser; after
// that the app opens that page hidden every hour and takes the amount from it. Every account has its own cookie store, so two
// accounts of one service do not mix. Only the amount leaves the page (`deploys balances set <id> --read`); nothing is clicked,
// typed or bought. An amount that is not beyond doubt is not taken over.
// "Get a new key": you create the key on the Anthropic page yourself; the app sees it there once, asks, and hands it to
// `deploys balances key` over stdin. It is never shown, logged or kept.

import SwiftUI
import WebKit

enum BillingPage {
    struct Money: Equatable { let value: Double; let currency: String }
    enum Problem { case signedOut, unreadable }

    private static let codes = ["$": "USD", "€": "EUR", "£": "GBP"]
    private static let money = #"(?:-?\s?(?:US)?[$€£]\s?-?[0-9][0-9.,]*|-?[0-9][0-9.,]*\s?(?:US)?[$€£])"#

    /// "177,50 $", "$1,234.56", "1.234,56 €"; nil for anything else and for "1,234", which can mean two things. Pure.
    static func parse(_ text: String) -> Money? {
        let t = clean(text)
        guard t.range(of: "^\(money)$", options: .regularExpression) != nil,
              let code = t.compactMap({ codes[String($0)] }).first else { return nil }
        var n = t.filter { $0.isNumber || $0 == "." || $0 == "," }
        if let last = n.lastIndex(where: { $0 == "." || $0 == "," }) {
            let mark = n[last], tail = n.distance(from: last, to: n.endIndex) - 1
            let several = n.filter { $0 == mark }.count > 1, mixed = n.contains(mark == "." ? "," : ".")
            if several, mixed { return nil }
            if tail == 3, !several, !mixed, !n.hasPrefix("0") { return nil }
            let whole = n[..<last].filter(\.isNumber), rest = n[n.index(after: last)...]
            n = several ? n.filter(\.isNumber) : "\(whole).\(rest)"
        }
        guard let v = Double(n) else { return nil }
        return Money(value: t.contains("-") ? 0 : v, currency: code)   // overdrawn: nothing left
    }

    /// The credit a billing page shows as text, nil when that is not beyond doubt. Pure.
    static func credit(_ text: String, service: String) -> Money? {
        let lines = text.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }
        let amounts = lines.map(parse)
        if service == "anthropic" {
            // Paid credit alone on its line, promotional credit with words right below it: both can be spent.
            for i in lines.indices.dropLast() {
                guard let paid = amounts[i], let extra = leading(lines[i + 1]), extra.currency == paid.currency else { continue }
                return Money(value: ((paid.value + extra.value) * 100).rounded() / 100, currency: paid.currency)
            }
            // Without promotional credit the total on top and the paid credit are the same number.
            let found = amounts.compactMap { $0 }
            guard found.count > 1, found[0].currency == found[1].currency, abs(found[0].value - found[1].value) < 0.02 else { return nil }
            return found[1]
        }
        var found: [Money] = []
        for i in lines.indices where isLabel(lines[i]) {
            if let r = lines[i].range(of: "\(money)$", options: .regularExpression) {
                if let m = parse(String(lines[i][r])) { found.append(m) }
            } else if i + 1 < lines.count, let m = amounts[i + 1] { found.append(m) }
        }
        guard let first = found.first, found.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    /// Where Anthropic keys are created.
    static let keys = URL(string: "https://platform.claude.com/keys/api-keys")!

    /// The complete API key a page shows right after it was created; nil for shortened ones, admin keys and more than one. Pure.
    static func newKey(_ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_-])sk-ant-(?:api[0-9]{2}|usr|svc)-[A-Za-z0-9_-]{40,200}(?![A-Za-z0-9_.…*•-])"#) else { return nil }
        let found = Set(re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } })
        return found.count == 1 ? found.first : nil
    }

    /// Whether an address is a sign-in page, not the service itself. Pure.
    static func isSignIn(_ path: String) -> Bool {
        path.range(of: #"/(log-?in|sign-?in|sign-?up|auth|oauth|sso|verify|magic-link|onboarding)([/_-]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether `url` is where the credit may be read: the account's host, for Anthropic the billing page itself. Pure.
    static func matches(_ url: URL?, _ billing: URL, service: String) -> Bool {
        guard let url, url.scheme == "https", url.host == billing.host, !isSignIn(url.path) else { return false }
        return service != "anthropic" || url.path == billing.path
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "[\\u{00a0}\\u{202f}\\u{2009}]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespaces)
    }
    /// "177,50 $ promotional credit available": the amount in front of words, not "177,50 $ of 200,00 $".
    private static func leading(_ line: String) -> Money? {
        guard let r = line.range(of: "^\(money)(?=\\s+\\p{L})", options: .regularExpression),
              !line[r.upperBound...].contains(where: \.isNumber) else { return nil }
        return parse(String(line[r]))
    }
    private static func isLabel(_ line: String) -> Bool {
        line.count <= 60 && line.range(of: "credit|balance|guthaben|kontostand", options: [.regularExpression, .caseInsensitive]) != nil
            && line.range(of: "used|spent|usage|limit|auto|minimum|threshold|purchase|buy|add |verbrauch|genutzt|kauf|auflad|schwelle",
                          options: [.regularExpression, .caseInsensitive]) == nil
    }
}

@MainActor final class BalanceConnect: ObservableObject {
    static let shared = BalanceConnect()
    private static let key = "balanceStores"
    /// The connected accounts and their cookie stores.
    @Published private(set) var stores = UserDefaults.standard.dictionary(forKey: BalanceConnect.key) as? [String: String] ?? [:]
    @Published private(set) var problems: [String: BillingPage.Problem] = [:]
    /// Accounts whose sign-in is open right now.
    @Published private(set) var waiting: Set<String> = []
    /// Goes up with every amount taken over, so the card reloads.
    @Published private(set) var saved = 0
    private var pending: [String: String] = [:]
    private var hourly: Task<Void, Never>?

    func start() {
        guard hourly == nil else { return }
        hourly = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 240_000_000_000)
            while !Task.isCancelled {
                if !PollPace.screensAsleep { await self?.refresh() }
                try? await Task.sleep(nanoseconds: UInt64(3_600 * PollPace.now) * 1_000_000_000)
            }
        }
    }

    private func store(_ id: String) -> WKWebsiteDataStore? {
        (stores[id] ?? pending[id]).flatMap(UUID.init(uuidString:)).map { WKWebsiteDataStore(forIdentifier: $0) }
    }

    /// Opens the billing page with the account's own cookies and waits until it shows the credit; you sign in yourself.
    func connect(_ e: BalanceEntry) async {
        guard let url = e.billing, !waiting.contains(e.id) else { return }
        guard let tab = open(url, e.id) else { return }
        waiting.insert(e.id); tab.keep = true
        defer { waiting.remove(e.id); tab.keep = false }
        let browser = AppBrowser.shared
        var last: BillingPage.Money?, same = 0, elsewhere = 0
        for _ in 0..<600 {   // 20 minutes; closing the tab ends it
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard browser.tabs.contains(where: { $0.id == tab.id }) else { return }
            guard BillingPage.matches(tab.web.url, url, service: e.service) else {
                Self.lead(tab.web, to: url, &elsewhere)
                continue
            }
            let m = await Self.read(tab.web, e.service)
            same = m != nil && m == last ? same + 1 : 0
            last = m
            if same == 2, let m {
                guard await save(e.id, m) else { return }
                if let p = pending.removeValue(forKey: e.id) { stores[e.id] = p; UserDefaults.standard.set(stores, forKey: Self.key) }
                problems[e.id] = nil
                return
            }
        }
        problems[e.id] = .unreadable
    }

    /// A tab with the account's own cookies.
    private func open(_ url: URL, _ id: String) -> BrowserTab? {
        if stores[id] == nil, pending[id] == nil { pending[id] = UUID().uuidString }
        guard let store = store(id) else { return nil }
        let tab = AppBrowser.shared.newTab(url, store: store, key: AppBrowser.balanceKey + id)
        AppBrowser.shared.open()
        return tab
    }

    /// Signed in, but the service opened its start page: go to the wanted page once.
    private static func lead(_ web: WKWebView, to url: URL, _ elsewhere: inout Int) {
        let home = web.url?.host == url.host && !BillingPage.isSignIn(web.url?.path ?? "") && !web.isLoading
        elsewhere = home ? elsewhere + 1 : min(elsewhere, 4)
        if elsewhere == 5 { web.load(URLRequest(url: url)) }
    }

    /// Opens the page for keys, waits until you created one there, asks, and saves it for the project at Vercel. What to tell; nil: called off.
    func takeKey(_ e: BalanceEntry, project: String) async -> (text: String, bad: Bool)? {
        guard e.service == "anthropic", !waiting.contains(e.id), let tab = open(BillingPage.keys, e.id) else { return nil }
        waiting.insert(e.id); tab.keep = true
        defer { waiting.remove(e.id); tab.keep = false }
        let js = "return [document.body ? document.body.innerText : '', ...Array.from(document.querySelectorAll('input, textarea'), x => x.value)].join('\\n').slice(0, 60000)"
        var elsewhere = 0
        for _ in 0..<600 {   // 20 minutes; closing the tab ends it
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard AppBrowser.shared.tabs.contains(where: { $0.id == tab.id }) else { return nil }
            guard let at = tab.web.url, at.scheme == "https", at.host == BillingPage.keys.host, !BillingPage.isSignIn(at.path) else { continue }
            if at.path != BillingPage.keys.path { Self.lead(tab.web, to: BillingPage.keys, &elsewhere) }
            guard let text = (try? await tab.web.callAsyncJavaScript(js, contentWorld: .defaultClient)) as? String,
                  let key = BillingPage.newKey(text) else { continue }
            let a = NSAlert()
            a.messageText = L("Save the new key for \(Demo.mask(project)) at Vercel?", "Den neuen Key für \(Demo.mask(project)) bei Vercel sichern?")
            a.informativeText = L("It replaces the key the project uses now, from its next deploy on. You start the deploy. If the key is from another account, the old ANTHROPIC_WORKSPACE_ID is removed as well.",
                                  "Er ersetzt den Key, den das Projekt jetzt nutzt, ab dem nächsten Deploy. Den startest du. Kommt der Key aus einem anderen Konto, wird auch die alte ANTHROPIC_WORKSPACE_ID entfernt.")
            a.addButton(withTitle: L("Save", "Sichern")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            do {
                _ = try await Tool.run(["balances", "key", e.id, project, "--json"], stdin: key, timeout: 120)
            } catch {
                return (LogTools.maskSecrets(error.localizedDescription) + L(" The key is still on the page: copy it before you close it.", " Der Key steht noch auf der Seite: Kopiere ihn, bevor du sie schließt."), true)
            }
            saved += 1
            AppBrowser.shared.close(tab.id)
            if stores[e.id] == nil { Task { await connect(e) } }   // signed in already: the amount comes with it
            return (Self.keySaved(project), false)
        }
        return (L("No new key was seen on the page. Copy it there and enter it here.", "Auf der Seite war kein neuer Key zu sehen. Kopiere ihn dort und trage ihn hier ein."), true)
    }

    static func keySaved(_ project: String) -> String {
        L("The key is saved for \(Demo.mask(project)). It counts from the next deploy on, which you start.", "Der Key ist für \(Demo.mask(project)) gespeichert. Er gilt ab dem nächsten Deploy, den du startest.")
    }

    /// Forgets the sign-in: the account's cookies are deleted, the last amount stays.
    func disconnect(_ id: String) async {
        AppBrowser.shared.closeTabs(storeKey: AppBrowser.balanceKey + id)
        await store(id)?.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        stores[id] = nil; pending[id] = nil; problems[id] = nil
        UserDefaults.standard.set(stores, forKey: Self.key)
    }

    /// Reads every connected account again, one after the other.
    func refresh() async {
        guard !stores.isEmpty, let entries = BalanceEntry.parse(try? await Tool.run(["balances", "list", "--json"], timeout: 60)) else { return }
        for e in entries where stores[e.id] != nil && !waiting.contains(e.id) {
            guard let url = e.billing, let store = store(e.id) else { continue }
            let page = HiddenPage(store: store, host: nil, agent: AppBrowser.agent)
            let loaded = await page.load(url)
            var last: BillingPage.Money?, same = 0
            for _ in 0..<15 where loaded && same < 2 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let m = BillingPage.matches(page.web.url, url, service: e.service) ? await Self.read(page.web, e.service) : nil
                same = m != nil && m == last ? same + 1 : 0
                last = m
            }
            let at = page.web.url
            page.close()
            guard loaded, stores[e.id] != nil else { continue }   // offline, or disconnected meanwhile
            if same == 2, let last { if await save(e.id, last) { problems[e.id] = nil }; continue }
            let problem: BillingPage.Problem = at?.host != url.host || BillingPage.isSignIn(at?.path ?? "") ? .signedOut : .unreadable
            if problems[e.id] == nil {
                Notify.remind(L("Credit is no longer read", "Guthaben wird nicht mehr gelesen"),
                              L("\(e.label): connect it again in \(SettingsTab.costs.path).", "\(e.label): in \(SettingsTab.costs.path) neu verbinden."), id: "balance-\(e.id)", failed: true)
            }
            problems[e.id] = problem
        }
    }

    private static func read(_ web: WKWebView, _ service: String) async -> BillingPage.Money? {
        let js = "return document.body ? document.body.innerText.slice(0, 30000) : ''"
        guard let text = (try? await web.callAsyncJavaScript(js, contentWorld: .defaultClient)) as? String else { return nil }
        return BillingPage.credit(text, service: service)
    }

    private func save(_ id: String, _ m: BillingPage.Money) async -> Bool {
        let v = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), m.value)
        guard (try? await Tool.run(["balances", "set", id, "--read", v, "--currency", m.currency, "--json"], timeout: 60)) != nil else { return false }
        saved += 1
        return true
    }
}
