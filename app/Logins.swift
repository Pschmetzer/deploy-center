// Deploy Center — Logins hub (`deploys logins`, lib/x-logins.sh): where you are signed in, per platform and app. A card in
// Settings → Platforms. "Sign in" opens the login page in the browser (you type the password there, never a session);
// "Signed in" records that you did it; "Check" asks GitHub, Vercel and Render whether their key is accepted.
// LoginsOverview is the window with every app's sign-in state in the built-in browser: at the start and when one got worse.
// Names, URLs and dates only: no secret is read or shown. Logins are saved in the keychain by the person (BrowserCredentials.swift).

import SwiftUI
import AppKit
import WebKit

struct LoginEntry: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let kind: String
    let role: String?
    let state: String   // signed-in | expiring | expired | missing
    let url: String?
    var proposed: Bool? = nil

    /// What `deploys logins list --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> [LoginEntry]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([LoginEntry].self, from: data)
    }

    /// The state in words. Pure.
    var stateText: String {
        switch state {
        case "signed-in": return L("signed in", "angemeldet")
        case "expiring": return L("expires soon", "läuft bald ab")
        case "expired": return L("expired", "abgelaufen")
        default: return L("missing", "fehlt")
        }
    }
}

struct LoginsCard: View {
    @State private var entries: [LoginEntry] = []
    @State private var busy = false
    @State private var failed: String?
    @State private var stored: Set<String> = []
    @State private var note: String?

    var body: some View {
        Section(L("Logins", "Anmeldungen")) {
            HStack {
                Text(L("Sign in once to each platform and app, so a Claude session can test them. You type the password; saved logins stay in the keychain.",
                       "Einmal bei jeder Plattform und App anmelden, damit eine Claude-Session sie testen kann. Das Passwort tippst du; hinterlegte Zugänge bleiben im Schlüsselbund."))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await load(["logins", "check", "--json"]) } }.disabled(busy)
                Button(L("Overview …", "Übersicht …")) { LoginsOverview.shared.show() }
                Button(L("Import CSV …", "CSV importieren …")) { if let said = BrowserLogins.pickCSV() { note = said; stored = LoginsOverview.storedHosts() } }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            if let why = failed {
                CardFailure(text: L("Could not read the logins. In the terminal: deploys logins list", "Die Anmeldungen ließen sich nicht lesen. Im Terminal: deploys logins list"), why: why) { await load(["logins", "list", "--json"]) }
            }
            ForEach(entries) { e in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(e.label)).font(.callout)
                        if let r = e.role { Text(r).font(.caption2).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Text(e.stateText).font(.caption).foregroundStyle(e.state == "signed-in" ? Color.secondary : Color.warningText)
                    Button(L("Sign in", "Anmelden")) { Task {
                        // A refused address or a missing browser was silent: the click did nothing.
                        let a = await Tool.answer(["logins", "open", e.id], timeout: 30)
                        note = a.data == nil ? a.why : nil
                    } }.font(.caption)
                    if e.kind == "app" {
                        if let (_, host) = SessionAccess.target(e.url), !stored.contains(host) {
                            StoreLoginButton(host: host) { note = $0; stored = LoginsOverview.storedHosts() }.font(.caption)
                        }
                        Button(L("Signed in", "Angemeldet")) { Task { await load(["logins", "mark", e.id, "--json"]) } }.font(.caption)
                    }
                }
                // .contain, not .combine: each of the row's buttons stays reachable with VoiceOver.
                .accessibilityElement(children: .contain)
            }
        }
        .task { await load(["logins", "list", "--json"]) }
    }

    private func load(_ args: [String]) async {
        busy = true; failed = nil; stored = LoginsOverview.storedHosts()
        let a = await Tool.answer(args, timeout: 60)
        if let r = LoginEntry.parse(a.data) { entries = r } else { failed = a.why }
        busy = false
    }
}

/// "Store login": the person types user name and password, they go into the keychain and nowhere else.
struct StoreLoginButton: View {
    let host: String
    let done: (String?) -> Void
    @State private var open = false
    var body: some View {
        Button(L("Store login …", "Zugang hinterlegen …")) { open = true }
            .popover(isPresented: $open) {
                LoginAddForm(host: host) { h, u, p in done(BrowserLogins.store.save(host: h, user: u, password: p)); open = false }
            }
    }
}

// MARK: - the overview window

@MainActor final class LoginsOverview: ObservableObject {
    static let shared = LoginsOverview()
    static let startKey = "loginsOverviewAtStart"
    private static let seenKey = "loginsSeenHosts", unneededKey = "loginsNotNeeded"

    struct Row: Identifiable, Equatable {
        let ids: [String]; let label: String; let url: URL; let host: String; let state: String; let stored: Bool; let tested: Bool
        var id: String { ids[0] }
        var signedOut: Bool { state == "missing" || state == "expired" }
        /// A test account is enough for an app of your own: its live sign-in is an offer then, not something to do.
        var needsSignIn: Bool { signedOut && !tested }

        /// One row per site: several entries on one host (three shops, one sign-in) have the same cookies.
        static func merged(_ rows: [Row]) -> [Row] {
            var out: [Row] = []
            for r in rows {
                guard let i = out.firstIndex(where: { $0.host == r.host }) else { out.append(r); continue }
                let o = out[i], known = o.label.lowercased().components(separatedBy: ", ").contains(r.label.lowercased())
                out[i] = Row(ids: o.ids + r.ids, label: known ? o.label : o.label + ", " + r.label, url: o.url, host: o.host, state: o.state,
                             stored: o.stored, tested: o.tested || r.tested)
            }
            return out
        }
    }

    @Published private(set) var rows: [Row] = []
    @Published var note: String?
    @Published private(set) var copying = false
    private var entries: [LoginEntry] = []
    private var noLogin: Set<String> = []   // apps whose code has no sign-in
    private var tested: Set<String> = []    // apps with a test account
    private var window: NSWindow?
    private var closing: NSObjectProtocol?
    private var task: Task<Void, Never>?

    /// Hosts this browser was signed in to before: gone cookies then mean "expired", not "missing".
    static var seen: Set<String> { Set(UserDefaults.standard.stringArray(forKey: seenKey) ?? []) }
    static func storedHosts() -> Set<String> { Set(BrowserLogins.store.list().map(\.host)) }
    var unneeded: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.unneededKey) ?? []) }
    /// False until a list was read, and for an empty one: `allSatisfy` is true for no rows.
    var allConnected: Bool { !rows.isEmpty && rows.allSatisfy { $0.state == "connected" || ($0.signedOut && $0.tested) } }
    var expiringSoon: Int { rows.filter { $0.state == "expiring" }.count }
    @Published private(set) var loaded = false
    @Published private(set) var loadFailed = false
    var needSignIn: Int { rows.filter(\.needsSignIn).count }

    func setUnneeded(_ ids: Set<String>) {
        UserDefaults.standard.set(ids.sorted(), forKey: Self.unneededKey)
        Task { await update() }
    }

    /// At the start and then every hour: one window for all apps, again only when a sign-in got worse.
    func start() {
        guard task == nil else { return }
        task = Task {
            try? await Task.sleep(nanoseconds: 15_000_000_000)   // the start itself comes first
            var last: [String: String]?
            while !Task.isCancelled {
                if !Demo.on, await load() {
                    await renew()
                    let now = Dictionary(rows.filter { !$0.tested }.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
                    let atStart = last == nil && UserDefaults.standard.object(forKey: Self.startKey) as? Bool ?? true
                    if !rows.isEmpty, atStart || SessionAccess.newlyBad(old: last ?? [:], new: now) { present(brief: allConnected) }
                    last = now
                }
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
    }

    /// Signs in again where the person chose the automatic sign-in and it is missing or has run out.
    private func renew() async {
        let hosts = Set(BrowserLogins.store.automatic().map(\.host)), sessions = SessionLogins.shared
        for r in rows where hosts.contains(r.host) && r.signedOut && sessions.stuck[r.host] == nil {
            _ = await sessions.automatic(r.url, r.host, background: true)
        }
        await update()
    }

    func show() { present(brief: false); NSApp.activate(ignoringOtherApps: true); Task { await load() } }

    /// The apps from `deploys logins list`; false when the list could not be read.
    @discardableResult private func load() async -> Bool {
        guard let all = LoginEntry.parse(try? await Tool.run(["logins", "list", "--json"], timeout: 60)) else { loadFailed = true; return false }
        loadFailed = false; loaded = true
        let apps = all.filter { $0.kind == "app" }
        // Unreadable: the last answer stays.
        if let accounts = TestAccount.parse(try? await Tool.run(["logins", "test", "list", "--json"], timeout: 180)) {
            noLogin = TestAccount.withoutLogin(apps, accounts); tested = TestAccount.withAccount(apps, accounts)
        }
        entries = apps
        await update()
        return true
    }

    /// State and stored logins again, from this Mac alone.
    func update() async {
        let cookies = await SessionLogins.cookies(), stored = Self.storedHosts(), skip = unneeded
        var seen = Self.seen
        let kept = SessionLogins.checkedKept
        let new = Row.merged(entries.compactMap { e -> Row? in
            guard !skip.contains(e.id), let (url, host) = SessionAccess.target(e.url) else { return nil }
            let s = SessionAccess.state(host: host, cookies: cookies, seenBefore: seen.contains(host), inStorage: SessionLogins.shared.inStorage(host),
                                        checked: SessionAccess.checked(kept, host, cookies))
            // "missing" only: a site that was signed in once has a sign-in, whatever its code looks like
            if s == "missing", noLogin.contains(e.id) { return nil }
            if s == "connected" || s == "expiring" { seen.insert(host) }
            return Row(ids: [e.id], label: e.label, url: url, host: host, state: s, stored: stored.contains(host), tested: tested.contains(e.id))
        })
        if seen != Self.seen { UserDefaults.standard.set(seen.sorted(), forKey: Self.seenKey) }
        if new != rows { rows = new }
    }

    /// One click: every app without a sign-in gets the one Chrome has, whichever profile it is in. The keychain asks once.
    func fromChrome() async {
        guard !copying else { return }
        copying = true; defer { copying = false }
        let hosts = Array(Set(rows.filter { $0.signedOut && $0.url.scheme == "https" }.map(\.host))).sorted()
        let r = await ChromeCookieImport.takeOver(hosts: hosts, into: AppBrowser.store)
        await update()
        note = r.error ?? L("Taken over from Chrome: \(r.hosts.count) of \(hosts.count). You are not signed in to the others there.",
                            "Aus Chrome übernommen: \(r.hosts.count) von \(hosts.count). Bei den anderen bist du dort nicht angemeldet.")
    }

    /// The person's own apps, not the services they use.
    var ownHosts: Set<String> { Set(rows.filter { $0.id.hasPrefix("vercel:") }.map(\.host)) }

    func fromProtonPass() async {
        guard !copying else { return }
        copying = true; defer { copying = false }
        note = L("Sign in to Proton in the browser.", "Melde dich im Browser bei Proton an.")
        note = await ProtonPass.importLogins(hosts: ProtonPass.wanted(rows.map(\.host)))
        await update()
    }

    /// Keeps the open window current while the person signs in.
    func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let window else { return }   // after the wait: the view can start this before present() has set the window
            if window.isVisible { await update() }
        }
    }

    /// Opens the page in the built-in browser; a stored login is filled in after Touch ID. The person presses the button there.
    func signIn(_ r: Row) {
        SessionLogins.shared.unstick(r.host)
        if SessionLogins.isAutomatic(r.host) {
            Task {
                let said = await SessionLogins.shared.automatic(r.url, r.host)
                note = "\(Demo.mask(r.host)): " + (said == "signed-in" ? L("signed in", "angemeldet")
                    : AutoLogins.todo(SessionLogins.shared.stuck[r.host] ?? "") ?? L("no sign-in form there", "dort ist kein Anmeldeformular"))
                await update()
            }
            return
        }
        guard let login = BrowserLogins.store.list().first(where: { $0.host == r.host }) else { AppBrowser.shared.open(r.url); return }
        Task { note = BrowserCredentials.fillMessage(await SessionLogins.shared.fill(login, r.url, r.host)) }
    }

    private func closed() {
        if let t = closing { NotificationCenter.default.removeObserver(t); closing = nil }
        window = nil; note = nil
    }

    /// In front without taking the keyboard; `brief`: everything is connected, so it closes by itself.
    private func present(brief: Bool) {
        if window == nil {
            let w = NSWindow()
            w.setFixedHosting(NSHostingView(rootView: LoginsOverviewView()), min: NSSize(width: 760, height: 160))
            w.styleMask = [.titled, .closable, .resizable]; w.title = L("Logins", "Anmeldungen"); w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 800, height: brief ? 180 : 660)); w.center()
            window = w
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { LoginsOverview.shared.closed() }
            }
        }
        window?.orderFrontRegardless()
        if brief {
            let w = window
            Task { try? await Task.sleep(nanoseconds: 6_000_000_000); if allConnected { w?.close() } }
        }
    }
}

/// In the main window next to "AI windows": opens the overview, with the number of apps that need a sign-in.
struct LoginsButton: View {
    @ObservedObject private var overview = LoginsOverview.shared
    var body: some View {
        let n = overview.needSignIn
        Button { overview.show() } label: {
            HStack(spacing: 5) {
                Image(systemName: "key")
                Text(n == 0 ? L("Logins", "Anmeldungen") : L("Logins: \(n) missing", "Anmeldungen: \(n) fehlen")).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill((n == 0 ? Color.accentColor : .orange).opacity(0.18)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .help(L("The sign-in state of all your apps. The number: apps that need a sign-in.", "Der Anmeldestand aller deiner Apps. Die Zahl: Apps, die eine Anmeldung brauchen."))
        .accessibilityLabel(n == 0 ? L("Logins", "Anmeldungen") : L("Logins, \(n) apps need a sign-in", "Anmeldungen, \(n) Apps brauchen eine Anmeldung"))
    }
}

struct LoginsOverviewView: View {
    @ObservedObject var overview = LoginsOverview.shared
    @ObservedObject var sessions = SessionLogins.shared
    @AppStorage(LoginsOverview.startKey) private var atStart = true
    @State private var setup = false

    private static func look(_ r: LoginsOverview.Row) -> (text: String, icon: String, color: Color) {
        if r.signedOut, r.tested { return (L("test account ready", "Testkonto bereit"), "checkmark.circle", .secondary) }
        switch r.state {
        case "connected": return (L("connected", "verbunden"), "checkmark.circle.fill", .secondary)
        case "expiring": return (L("expires soon", "läuft bald ab"), "clock.badge.exclamationmark", .warningText)
        case "expired": return (L("expired", "abgelaufen"), "exclamationmark.circle.fill", .warningText)
        default: return (L("missing", "fehlt"), "circle.dashed", .warningText)
        }
    }

    /// Loading, unreadable and empty are told apart from "all connected"; "expires soon" has its own number.
    private var headline: String {
        let rows = overview.rows, n = overview.needSignIn, soon = overview.expiringSoon
        if rows.isEmpty {
            if overview.loadFailed { return L("The apps could not be read.", "Die Apps ließen sich nicht lesen.") }
            return overview.loaded ? L("No apps with a sign-in.", "Keine Apps mit Anmeldung.") : L("Reading the apps …", "Apps werden gelesen …")
        }
        if n > 0 {
            let base = L("\(n) of \(rows.count) apps need a sign-in", "\(n) von \(rows.count) Apps brauchen eine Anmeldung")
            return soon > 0 ? base + L(", \(soon) expire soon", ", \(soon) laufen bald ab") : base
        }
        if soon > 0 { return L("\(soon) of \(rows.count) sign-ins expire soon", "\(soon) von \(rows.count) Anmeldungen laufen bald ab") }
        return rows.contains(where: \.signedOut) ? L("Nothing to sign in to: every app is connected or has a test account.", "Nichts anzumelden: Jede App ist verbunden oder hat ein Testkonto.")
            : L("All apps are connected.", "Alle Apps sind verbunden.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline).font(.headline)
            Text(L("Sign-ins of the built-in browser, read from the presence and expiry of its cookies. A site may have ended one earlier. Apps without a sign-in in their code are not listed; an app with a test account does not count as open.",
                   "Anmeldungen im eingebauten Browser, abgelesen an Vorhandensein und Ablauf seiner Cookies. Eine Seite kann sie schon früher beendet haben. Apps ohne Anmeldung im Code stehen nicht in der Liste; eine App mit Testkonto zählt nicht als offen."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let n = overview.note { Text(n).font(.callout) }
            List(overview.rows) { r in
                let look = Self.look(r)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Demo.mask(r.label))
                        Text(verbatim: Demo.mask(r.host)).font(.caption).foregroundStyle(.secondary)
                        if let todo = sessions.stuck[r.host].flatMap(AutoLogins.todo) { Text(todo).font(.caption).foregroundStyle(Color.warningText) }
                    }
                    Spacer()
                    Label(look.text, systemImage: look.icon).font(.caption).foregroundStyle(look.color)
                    if r.state != "connected" { Button(L("Sign in", "Anmelden")) { overview.signIn(r) } }
                    if !r.stored { StoreLoginButton(host: r.host) { overview.note = $0; Task { await overview.update() } } }
                    if r.state != "connected" {
                        Button(L("Needs no sign-in", "Braucht keine Anmeldung")) { overview.setUnneeded(overview.unneeded.union(r.ids)) }
                    }
                }
                .controlSize(.small)
            }
            HStack {
                Toggle(L("Show at start", "Beim Start zeigen"), isOn: $atStart)
                WaitingLogins()
                Button(L("Sign in everywhere from Chrome", "Überall aus Chrome anmelden")) { Task { await overview.fromChrome() } }
                    .disabled(overview.copying || !overview.rows.contains(where: \.signedOut))
                    .help(L("Copies the sign-ins of these apps from all your Chrome profiles. The keychain asks first.",
                            "Übernimmt die Anmeldungen dieser Apps aus allen deinen Chrome-Profilen. Der Schlüsselbund fragt vorher."))
                Button(L("From Proton Pass …", "Aus Proton Pass …")) { Task { await overview.fromProtonPass() } }
                    .disabled(overview.copying || overview.rows.isEmpty)
                    .help(L("Takes the logins of the sites listed here from Proton Pass into the keychain. You sign in to Proton in the browser; Deploy Center signs out again afterwards.",
                            "Übernimmt die Zugänge der hier gelisteten Seiten aus Proton Pass in den Schlüsselbund. Du meldest dich im Browser bei Proton an; Deploy Center meldet sich danach wieder ab."))
                Button(L("Automatic sign-in …", "Automatisch anmelden …")) { setup = true }
                if FileManager.default.fileExists(atPath: AutoLogins.logFile.path) {
                    Button(L("Log", "Protokoll")) { NSWorkspace.shared.open(AutoLogins.logFile) }
                }
                Spacer()
                if !sessions.grants.isEmpty || !sessions.always.isEmpty { Button(L("End session access", "Session-Zugriff beenden")) { sessions.revoke() } }
                if !overview.unneeded.isEmpty { Button(L("Show hidden apps", "Ausgeblendete Apps zeigen")) { overview.setUnneeded([]) } }
                Button(L("Import CSV …", "CSV importieren …")) { if let said = BrowserLogins.pickCSV() { overview.note = said; Task { await overview.update() } } }
            }
            .controlSize(.small)
            Toggle(L("Always allow everything", "Immer alles erlauben"), isOn: Binding(get: { sessions.allowsAll }, set: { on in
                if on { Task { overview.note = await sessions.allowEverything() } } else { sessions.revoke() }
            }))
            Text(L("Sessions are never asked about again, on any site, banks and mailboxes included, and also for delete, pay, send and publish. Touch ID still comes when a stored password is filled in or a key is handed over. Off ends all session access, except on sites with automatic sign-in.",
                   "Für Sessions kommt keine Rückfrage mehr, auf keiner Seite, auch nicht bei Banken und Postfächern und nicht bei Löschen, Bezahlen, Senden und Veröffentlichen. Touch ID kommt weiter, wenn ein gespeichertes Passwort ausgefüllt oder ein Schlüssel übergeben wird. Aus beendet jeden Session-Zugriff, außer auf Seiten mit automatischer Anmeldung."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            TestAccountsSection()
        }
        .padding(14).frame(minWidth: 760, minHeight: 160)
        .sheet(isPresented: $setup) { AutoLoginSetup { if let said = $0 { overview.note = said }; setup = false } }
        .task { await overview.follow() }
    }
}
