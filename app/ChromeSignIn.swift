// Deploy Center — keeps the built-in browser's sign-ins alive, with the person's own Chrome as the source.
// Once an hour it asks, per Claude account and for the ChatGPT store, whether the sign-in still holds. If not, a notice
// with a button "Take over again from Chrome" appears in the browser bar and the menu bar. Nothing here opens the
// keychain dialog by itself: Chrome's key is only asked for after a click on that button.
// Only the state (which account was signed in, which Chrome profile belongs to it) is kept, in ~/.config/deploys/
// chrome-signin.json. Never cookie values, never a password, never a code.

import Foundation
import WebKit
import AppKit
import SwiftUI

struct ChromeSignInFile: Codable, Equatable {
    /// Account id (or "chatgpt") → earliest end of its sign-in cookies (seconds since 1970; 0 = unknown). Present = was signed in.
    var known: [String: Double] = [:]
    /// Account id (or "chatgpt") → Chrome profile directory chosen for it.
    var profiles: [String: String] = [:]
    /// Claude account id → the e-mail address its page reported (to match a Chrome profile). Stays in ~/.config/deploys only.
    var emails: [String: String] = [:]

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        known = (try? c.decode([String: Double].self, forKey: .known)) ?? [:]
        profiles = (try? c.decode([String: String].self, forKey: .profiles)) ?? [:]
        emails = (try? c.decode([String: String].self, forKey: .emails)) ?? [:]
    }
    enum Keys: String, CodingKey { case known, profiles, emails }

    static var url: URL { QuitApps.configDir.appendingPathComponent("chrome-signin.json") }
    static func load() -> ChromeSignInFile {
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(ChromeSignInFile.self, from: d) else { return .init() }
        return f
    }
    func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: Self.url, options: .atomic) }
    }
}

@MainActor final class ChromeSignIn: ObservableObject {
    static let shared = ChromeSignIn()
    static let chatGPTID = "chatgpt"

    struct Problem: Identifiable, Equatable {
        enum Kind: Equatable { case signedOut, expiring(Date) }
        let id: String          // account id or "chatgpt"
        let name: String
        var kind: Kind = .signedOut
        var title: String {
            switch kind {
            case .signedOut: return L("\(name): signed out – take over again from Chrome", "\(name): abgemeldet – aus Chrome neu übernehmen")
            case .expiring(let d):
                let f = uiDate(d)
                return L("\(name): sign-in ends \(f) – renew from Chrome", "\(name): Anmeldung endet \(f) – aus Chrome erneuern")
            }
        }
    }

    /// Two days before the earliest end of the sign-in cookies the person is warned.
    nonisolated static let warnBefore: TimeInterval = 2 * 86_400
    nonisolated static func warns(_ end: Date, now: Date = Date()) -> Bool { end.timeIntervalSince(now) < warnBefore }
    /// The earliest end of the sign-in (session) cookies; nil when there is none or none has an end.
    nonisolated static func earliest(_ cookies: [HTTPCookie]) -> Date? {
        cookies.filter { $0.name.lowercased().contains("session") }.compactMap(\.expiresDate).min()
    }

    @Published private(set) var problems: [Problem] = []
    @Published var note: String?
    @Published private(set) var busy = false
    var file = ChromeSignInFile.load()
    /// Chrome's profiles as read last from its "Local State": the menus are built from this, never from the file.
    @Published private(set) var chromeProfiles: [ChromeProfile] = []
    private var task: Task<Void, Never>?
    private var told = Set<String>()
    private var forgotten = Set<String>()

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000_000)
            while !Task.isCancelled {
                if !PollPace.screensAsleep { await self?.checkAll() }
                try? await Task.sleep(nanoseconds: UInt64(3_600 * PollPace.now) * 1_000_000_000)
            }
        }
    }

    func name(_ id: String) -> String {
        if id == Self.chatGPTID { return "ChatGPT" }
        return CloudCleaner.shared.accounts.first { $0.id == id }.map { Demo.mask($0.label) } ?? id
    }
    func store(_ id: String) -> WKWebsiteDataStore? {
        id == Self.chatGPTID ? AppBrowser.store : CloudCleaner.store(id)
    }

    // MARK: the hourly check

    func checkAll() async {
        let cleaner = CloudCleaner.shared
        forgotten = []
        if cleaner.accounts.isEmpty { await DesktopSessionsMonitor.shared.refresh() }
        var found: [Problem] = []
        for a in cleaner.accounts {
            if let k = await check(a.id) { found.append(Problem(id: a.id, name: name(a.id), kind: k)) }
        }
        if let k = await checkChatGPT() { found.append(Problem(id: Self.chatGPTID, name: "ChatGPT", kind: k)) }
        found.removeAll { forgotten.contains($0.id) }   // signed out while this round was asking
        if !found.isEmpty { await loadProfiles() }   // the notices offer the profiles, also in the menu bar
        problems = found
        for p in found where told.insert(p.id + "\(p.kind)").inserted {
            Notify.remind(p.title, L("Button in the browser bar and the menu bar; the keychain asks first.", "Knopf in der Browser-Leiste und der Menüleiste; der Schlüsselbund fragt zuerst."))
        }
        told.formIntersection(found.map { $0.id + "\($0.kind)" })
    }

    /// True when this Claude account was signed in before and is not any more. A network failure or a check page is not a sign-out.
    private func check(_ id: String) async -> Problem.Kind? {
        guard file.known[id] != nil || CloudCleaner.shared.signedIn(id), let store = CloudCleaner.store(id) else { return nil }
        let page = HiddenPage(store: store)
        defer { page.close() }
        guard await page.load(URL(string: "https://claude.ai/")!) else { return nil }
        let title = ((try? await page.web.evaluateJavaScript("document.title")) as? String ?? "").lowercased()
        if title.contains("moment") || title.contains("human") || title.contains("mensch") { return nil }
        let who = await HiddenPage.account(in: page.web)
        CloudCleaner.shared.markSeen(id, account: who)
        guard who != nil else { return .signedOut }
        if let mail = await Self.email(in: page.web), file.emails[id] != mail { file.emails[id] = mail; file.save() }
        return noteEnd(id, Self.earliest(await store.loadedCookies().filter { c in ChromeCookieImport.Target.claude.domains.contains { c.domain.hasSuffix($0) } }))
    }

    /// Remembers the earliest end of the sign-in cookies; a near one is a warning.
    private func noteEnd(_ id: String, _ end: Date?) -> Problem.Kind? {
        let t = end?.timeIntervalSince1970 ?? 0
        if file.known[id] != t { file.known[id] = t; file.save() }
        if let end, Self.warns(end) { return .expiring(end) }
        return nil
    }

    /// ChatGPT: only the cookie store is looked at (the hidden page stays on claude.ai).
    private func checkChatGPT() async -> Problem.Kind? {
        guard let store = store(Self.chatGPTID) else { return nil }
        let cookies = await store.loadedCookies()
        let live = cookies.contains { c in
            c.name.lowercased().contains("session-token") && (c.expiresDate.map { $0 > Date() } ?? true)
        }
        if live { return noteEnd(Self.chatGPTID, Self.earliest(cookies.filter { $0.name.lowercased().contains("session-token") })) }
        return file.known[Self.chatGPTID] != nil ? .signedOut : nil
    }

    /// The person signed out on purpose, or does not want to hear of it again: not "was signed in" any more, no notice.
    func forget(_ id: String) {
        forgotten.insert(id)
        if file.known.removeValue(forKey: id) != nil { file.save() }
        problems.removeAll { $0.id == id }
    }

    /// The result of a click: kept for the window and shown as a notification (the menu bar has no place for an alert).
    func say(_ text: String) {
        note = text
        Notify.remind("Deploy Center", text)
    }

    // MARK: take over again

    /// Reads Chrome's profiles off the main thread.
    func loadProfiles(_ read: @escaping @Sendable () -> [ChromeProfile] = { ChromeCookieImport.profiles() }) async {
        let all = await Task.detached { read() }.value
        if all != chromeProfiles { chromeProfiles = all }
    }

    /// The Chrome profile for this account: the stored choice, else the one whose Chrome e-mail is the account's.
    func profile(for id: String) -> ChromeProfile? {
        let all = chromeProfiles
        if let p = file.profiles[id], let hit = all.first(where: { $0.id == p }) { return hit }
        return Self.suggest(email: file.emails[id], label: id == Self.chatGPTID ? nil : CloudCleaner.shared.accounts.first { $0.id == id }?.label, in: all)
    }

    /// Matches by e-mail address (case ignored): the one the account's page reported, or the account's label when it is one.
    nonisolated static func suggest(email: String?, label: String?, in profiles: [ChromeProfile]) -> ChromeProfile? {
        let wanted = [email, label].compactMap { $0?.trimmingCharacters(in: .whitespaces).lowercased() }.filter { $0.contains("@") }
        guard !wanted.isEmpty else { return nil }
        return profiles.first { p in !p.email.isEmpty && wanted.contains(p.email.lowercased()) }
    }

    /// The account's e-mail address from its own page (one field, nothing else is read).
    static func email(in web: WKWebView) async -> String? {
        let js = "try { const r = await fetch('/api/account', {credentials: 'include'}); if (!r.ok) return null; const j = await r.json(); return typeof j.email_address === 'string' ? j.email_address : null } catch (e) { return null }"
        return (try? await web.callAsyncJavaScript(js, contentWorld: .page)) as? String
    }

    /// The person's own choice (nil = none): stored, never guessed over.
    func assign(_ id: String, _ p: ChromeProfile?) {
        file.profiles[id] = p?.id
        file.save()
        objectWillChange.send()
    }

    /// One click for everything: every account (and ChatGPT) in turn with its Chrome profile. The keychain is asked once;
    /// the key is kept in memory for this run only. An account without a profile is skipped and named.
    func renewAll() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        await loadProfiles()
        let ids = CloudCleaner.shared.accounts.map(\.id) + [Self.chatGPTID]
        var done: [String] = [], skipped: [String] = [], failed: [String] = []
        await ChromeCookieImport.withKeyCache {
            for id in ids {
                guard let store = store(id) else { continue }
                guard let p = profile(for: id) else { skipped.append(name(id)); continue }
                let r = await ChromeCookieImport.run(profile: p, target: id == Self.chatGPTID ? .chatgpt : .claude, into: store)
                if r.error != nil { failed.append(name(id)); continue }
                file.profiles[id] = p.id
                file.known[id] = r.earliest?.timeIntervalSince1970 ?? 0
                done.append(name(id))
            }
        }
        file.save()
        var parts = [L("\(done.count) taken over", "\(done.count) übernommen")]
        if !failed.isEmpty { parts.append(L("failed: ", "fehlgeschlagen: ") + failed.joined(separator: ", ")) }
        if !skipped.isEmpty { parts.append(L("no Chrome profile chosen: ", "kein Chrome-Profil gewählt: ") + skipped.joined(separator: ", ")) }
        // Success is only said when the check is green: cookies can be copied from a Chrome that is itself signed out.
        await checkAll()
        let still = ids.filter { stillSignedOut($0) }.map(name)
        if !still.isEmpty { parts.append(Self.chromeSignedOut(still)) }
        say(parts.joined(separator: " · "))
    }

    private func stillSignedOut(_ id: String) -> Bool {
        if case .signedOut? = problems.first(where: { $0.id == id })?.kind { return true }
        return false
    }

    /// What is said when the check after a takeover still finds the account signed out. Pure.
    nonisolated static func chromeSignedOut(_ names: [String]) -> String {
        L("No valid sign-in in Chrome for \(names.joined(separator: ", ")). Sign in in Chrome first.",
          "Chrome hat dort keine gültige Anmeldung: \(names.joined(separator: ", ")). Zuerst in Chrome anmelden.")
    }

    /// One click: copies the matching Chrome sign-in into the account's store. The keychain asks the person here.
    func renew(_ id: String, with p: ChromeProfile) async {
        guard let store = store(id), !busy else { return }
        busy = true; defer { busy = false }
        let r = await ChromeCookieImport.run(profile: p, target: id == Self.chatGPTID ? .chatgpt : .claude, into: store)
        if let e = r.error { say("\(name(id)): \(e)"); return }
        // Chrome holds the same sign-in as the browser: nothing new to take over.
        if case .expiring(let d)? = problems.first(where: { $0.id == id })?.kind, let n = r.earliest, n <= d {
            say(L("\(name(id)): Chrome has no newer sign-in. Sign in again in Chrome first.", "\(name(id)): Chrome hat keine neuere Anmeldung. Zuerst in Chrome neu anmelden.")); return
        }
        file.profiles[id] = p.id
        file.known[id] = r.earliest?.timeIntervalSince1970 ?? 0
        file.save()
        await checkAll()
        if stillSignedOut(id) { say("\(name(id)): " + Self.chromeSignedOut([name(id)])); return }
        say(L("\(name(id)): \(r.imported) cookies taken over.", "\(name(id)): \(r.imported) Cookies übernommen."))
    }
}

/// The notice(s) in the browser bar and the menu bar: one button per account that needs its sign-in again.
struct ChromeSignInTools: View {
    @ObservedObject var s = ChromeSignIn.shared
    var body: some View {
        if s.problems.count > 1 {
            Button { Task { await s.renewAll() } } label: { Label(L("All accounts from Chrome", "Alle Konten aus Chrome übernehmen"), systemImage: "person.crop.circle.badge.checkmark") }
        }
        ForEach(s.problems) { p in
            if let prof = s.profile(for: p.id) {
                Button { Task { await s.renew(p.id, with: prof) } } label: {
                    Label(p.title, systemImage: "exclamationmark.triangle.fill")
                }
                .help(L("Copies the sign-in cookies of this site from the Chrome profile \(prof.title). The keychain asks first.", "Übernimmt die Anmelde-Cookies dieser Seite aus dem Chrome-Profil \(prof.title). Der Schlüsselbund fragt zuerst."))
            } else {
                Menu {
                    ForEach(s.chromeProfiles) { prof in
                        Button(prof.title) { Task { await s.renew(p.id, with: prof) } }
                    }
                } label: {
                    Label(p.title, systemImage: "exclamationmark.triangle.fill")
                }
            }
        }
        // Only for a lost sign-in: an ending one is still there and would be noted again within the hour.
        let gone = s.problems.filter { $0.kind == .signedOut }
        if !gone.isEmpty {
            Menu(L("Stop reminding", "Nicht mehr erinnern")) {
                ForEach(gone) { p in Button(p.name) { s.forget(p.id) } }
            }
        }
    }
}

/// "Which Chrome profile belongs to which account": the match by e-mail address is shown, a different choice can be made.
struct ChromeAccountMapMenu: View {
    @ObservedObject var s = ChromeSignIn.shared
    @ObservedObject var cleaner = CloudCleaner.shared
    var body: some View {
        Menu {
            ForEach(cleaner.accounts.map(\.id) + [ChromeSignIn.chatGPTID], id: \.self) { id in
                Menu(s.name(id) + (s.profile(for: id).map { " → " + $0.title } ?? "")) {
                    ForEach(s.chromeProfiles) { p in
                        Button((s.profile(for: id)?.id == p.id ? "✓ " : "") + p.title) { s.assign(id, p) }
                    }
                    Divider()
                    Button(L("No profile", "Kein Profil")) { s.assign(id, nil) }
                }
            }
            Divider()
            Button(L("Take over all accounts from Chrome", "Alle Konten aus Chrome übernehmen")) { Task { await s.renewAll() } }
        } label: { Label(L("Chrome profiles", "Chrome-Profile"), systemImage: "person.2") }
            .task { await s.loadProfiles() }
            .help(L("Which Chrome profile belongs to which account (matched by e-mail address, kept only on this Mac).", "Welches Chrome-Profil zu welchem Konto gehört (nach E-Mail-Adresse zugeordnet, nur auf diesem Mac gespeichert)."))
    }
}
