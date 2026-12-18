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

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        known = (try? c.decode([String: Double].self, forKey: .known)) ?? [:]
        profiles = (try? c.decode([String: String].self, forKey: .profiles)) ?? [:]
    }
    enum Keys: String, CodingKey { case known, profiles }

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
        let id: String          // account id or "chatgpt"
        let name: String
    }

    @Published private(set) var problems: [Problem] = []
    @Published var note: String?
    @Published private(set) var busy = false
    var file = ChromeSignInFile.load()
    private var task: Task<Void, Never>?
    private var told = Set<String>()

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
        id == Self.chatGPTID ? WKWebsiteDataStore(forIdentifier: AppBrowser.storeID) : CloudCleaner.store(id)
    }

    // MARK: the hourly check

    func checkAll() async {
        let cleaner = CloudCleaner.shared
        if cleaner.accounts.isEmpty { await DesktopSessionsMonitor.shared.refresh() }
        var found: [Problem] = []
        for a in cleaner.accounts {
            if await check(a.id) { found.append(Problem(id: a.id, name: name(a.id))) }
        }
        if await checkChatGPT() { found.append(Problem(id: Self.chatGPTID, name: "ChatGPT")) }
        problems = found
        for p in found where told.insert(p.id).inserted {
            Notify.remind(L("\(p.name): signed out", "\(p.name): abgemeldet"),
                          L("Take the sign-in over again from Chrome (button in the browser bar).", "Die Anmeldung aus Chrome neu übernehmen (Knopf in der Browser-Leiste)."))
        }
        told.formIntersection(found.map(\.id))
    }

    /// True when this Claude account was signed in before and is not any more. A network failure or a check page is not a sign-out.
    private func check(_ id: String) async -> Bool {
        guard file.known[id] != nil || CloudCleaner.shared.signedIn(id), let store = CloudCleaner.store(id) else { return false }
        let page = HiddenPage(store: store)
        defer { page.close() }
        guard await page.load(URL(string: "https://claude.ai/")!) else { return false }
        let title = ((try? await page.web.evaluateJavaScript("document.title")) as? String ?? "").lowercased()
        if title.contains("moment") || title.contains("human") || title.contains("mensch") { return false }
        let who = await HiddenPage.account(in: page.web)
        CloudCleaner.shared.markSeen(id, account: who)
        guard who != nil else { return true }
        if file.known[id] == nil { file.known[id] = 0; file.save() }
        return false
    }

    /// ChatGPT: only the cookie store is looked at (the hidden page stays on claude.ai).
    private func checkChatGPT() async -> Bool {
        guard let store = store(Self.chatGPTID) else { return false }
        let cookies = await store.httpCookieStore.allCookies()
        let live = cookies.contains { c in
            c.name.lowercased().contains("session-token") && (c.expiresDate.map { $0 > Date() } ?? true)
        }
        if live { if file.known[Self.chatGPTID] == nil { file.known[Self.chatGPTID] = 0; file.save() }; return false }
        return file.known[Self.chatGPTID] != nil
    }

    /// The result of a click: kept for the window and shown as a notification (the menu bar has no place for an alert).
    func say(_ text: String) {
        note = text
        Notify.remind("Deploy Center", text)
    }

    // MARK: take over again

    /// The Chrome profile for this account: the stored choice.
    func profile(for id: String) -> ChromeProfile? {
        guard let p = file.profiles[id] else { return nil }
        return ChromeCookieImport.profiles().first { $0.id == p }
    }

    /// One click: copies the matching Chrome sign-in into the account's store. The keychain asks the person here.
    func renew(_ id: String, with p: ChromeProfile) async {
        guard let store = store(id), !busy else { return }
        busy = true; defer { busy = false }
        let r = await ChromeCookieImport.run(profile: p, target: id == Self.chatGPTID ? .chatgpt : .claude, into: store)
        if let e = r.error { say("\(name(id)): \(e)"); return }
        file.profiles[id] = p.id
        file.known[id] = r.earliest?.timeIntervalSince1970 ?? 0
        file.save()
        say(L("\(name(id)): \(r.imported) cookies taken over.", "\(name(id)): \(r.imported) Cookies übernommen."))
        await checkAll()
    }
}

/// The notice(s) in the browser bar and the menu bar: one button per account that needs its sign-in again.
struct ChromeSignInTools: View {
    @ObservedObject var s = ChromeSignIn.shared
    var body: some View {
        ForEach(s.problems) { p in
            if let prof = s.profile(for: p.id) {
                Button { Task { await s.renew(p.id, with: prof) } } label: {
                    Label(L("\(p.name): signed out – take over again from Chrome", "\(p.name): abgemeldet – aus Chrome neu übernehmen"), systemImage: "exclamationmark.triangle.fill")
                }
                .help(L("Copies the sign-in cookies of this site from the Chrome profile \(prof.title). The keychain asks first.", "Übernimmt die Anmelde-Cookies dieser Seite aus dem Chrome-Profil \(prof.title). Der Schlüsselbund fragt zuerst."))
            } else {
                Menu {
                    ForEach(ChromeCookieImport.profiles()) { prof in
                        Button(prof.title) { Task { await s.renew(p.id, with: prof) } }
                    }
                } label: {
                    Label(L("\(p.name): signed out – take over again from Chrome", "\(p.name): abgemeldet – aus Chrome neu übernehmen"), systemImage: "exclamationmark.triangle.fill")
                }
            }
        }
    }
}
