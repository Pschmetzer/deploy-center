// Deploy Center — test accounts (`deploys logins test`, lib/logintests.sh). The window Logins has a section with the state of
// each project's test account and two buttons: make the account of one project, make every missing one. The CLI does the work:
// it makes the random password, keeps it in the keychain only and runs the command the repo names. This file reads names,
// addresses and states, shows the repo's command and asks once before it may run (the CLI checks the same text again by its
// hash), and never sees a password. Nothing starts by itself: only a click here.

import SwiftUI
import AppKit
import Security
import LocalAuthentication

/// One line of `deploys logins test list --json`.
struct TestAccount: Decodable, Equatable, Identifiable, Sendable {
    let project: String
    let user: String?
    let url: String?
    let state: String   // ready | shared | missing | needs-approval | changed | no-description | no-login | address-refused | lost
    let created: Double?
    var id: String { project }

    static func parse(_ data: Data?) -> [TestAccount]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([TestAccount].self, from: data)
    }

    var stateText: String {
        switch state {
        case "ready": return L("ready", "bereit")
        case "shared": return L("ready (same repo or account as another project)", "bereit (Repo oder Konto eines anderen Projekts)")
        case "missing": return L("not made yet", "noch nicht angelegt")
        case "needs-approval": return L("the command needs your OK", "der Befehl braucht dein OK")
        case "changed": return L("the command changed: needs your OK", "der Befehl hat sich geändert: braucht dein OK")
        case "no-description": return L("the repo does not say how", "das Repo sagt nicht, wie")
        case "no-login": return L("no sign-in found", "keine Anmeldung gefunden")
        case "address-refused": return L("not a test address", "keine Testadresse")
        case "lost": return L("password missing in the keychain", "Passwort fehlt im Schlüsselbund")
        default: return state
        }
    }

    var needsConfirm: Bool { state == "needs-approval" || state == "changed" }
    var canCreate: Bool { state == "missing" || needsConfirm }
    /// There is an account to test with: its own, or the one of a project from the same repo.
    var usable: Bool { state == "ready" || state == "shared" }
    var exists: Bool { state == "ready" || state == "lost" }

    /// The host of the built-in browser's sign-in for this account: an https test address on the standard port that a session may
    /// use at all (SessionAccess.target), or an http or https address on localhost, 127.0.0.1, *.localhost or *.test
    /// (LocalTestSignIn). http to any other host has none.
    var browserHost: String? {
        if let h = SessionAccess.target(url)?.host { return h }
        return LocalTestSignIn.localHost(of: url)
    }

    /// Done (account exists), open (still to do) and without a sign-in (nothing to make: a plain website does not count as open).
    static func counts(_ rows: [TestAccount]) -> (ready: Int, open: Int, none: Int) {
        (rows.filter(\.usable).count, rows.filter { !$0.usable && $0.state != "no-login" }.count, rows.filter { $0.state == "no-login" }.count)
    }

    static func summary(_ rows: [TestAccount]) -> String {
        let c = counts(rows)
        return L("\(c.ready) done · \(c.open) open · \(c.none) without sign-in", "\(c.ready) fertig · \(c.open) offen · \(c.none) ohne Anmeldung")
    }

    /// The apps of `deploys logins list` whose code has no sign-in at all. Compared without case: names.json may hold both spellings.
    static func withoutLogin(_ apps: [LoginEntry], _ rows: [TestAccount]) -> Set<String> { ids(apps, rows) { $0.state == "no-login" } }

    /// The apps that have a test account: testing them needs no sign-in on the live site.
    static func withAccount(_ apps: [LoginEntry], _ rows: [TestAccount]) -> Set<String> { ids(apps, rows, \.usable) }

    private static func ids(_ apps: [LoginEntry], _ rows: [TestAccount], _ fits: (TestAccount) -> Bool) -> Set<String> {
        let names = Set(rows.filter(fits).map { "vercel:" + $0.project.lowercased() })
        return Set(apps.map(\.id).filter { names.contains($0.lowercased()) })
    }

    /// The row has no description yet and could get a suggestion from `deploys logins test suggest`.
    var canSuggest: Bool { state == "no-description" }

    /// No project has said how its account is made: the section says where to start.
    static func nothingYet(_ rows: [TestAccount]) -> Bool { rows.allSatisfy { $0.state == "no-description" } }
}

/// `deploys logins test suggest <project> --json`: what the local checkout suggests. Nothing was run to get it.
struct TestAccountSuggestion: Decodable, Equatable, Sendable {
    let project: String?
    let kind: String          // command | hint | no-login | described | no-checkout
    let framework: String?
    let command: String?
    let url: String?
    let signals: [String]?
    let notes: [String]?

    static func parse(_ data: Data?) -> TestAccountSuggestion? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(TestAccountSuggestion.self, from: data)
    }

    /// `deploys logins test suggest --all --json`, by project.
    static func parseAll(_ data: Data?) -> [String: TestAccountSuggestion]? {
        guard let data, let all = try? JSONDecoder().decode([TestAccountSuggestion].self, from: data) else { return nil }
        return Dictionary(all.compactMap { s in s.project.map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Can be written to .deploy-center/test-login.json (`deploys logins test init`).
    var canWrite: Bool { kind == "command" && command != nil }

    var text: String {
        switch kind {
        case "no-login": return L("No sign-in found in this repo: no login page, auth package, user model or seed script. Probably a plain website, so there is nothing to make.",
                                  "Keine Anmeldung in diesem Repo gefunden: keine Login-Seite, kein Auth-Paket, kein Benutzermodell, kein Seed-Skript. Vermutlich eine reine Website, also gibt es nichts anzulegen.")
        case "no-checkout": return L("No checkout of this project was found on this Mac.", "Zu diesem Projekt wurde kein Checkout auf diesem Mac gefunden.")
        case "described": return L("The project says already how its account is made.", "Das Projekt sagt schon, wie sein Konto entsteht.")
        default:
            var lines: [String] = []
            if let f = framework { lines.append(L("Found: ", "Gefunden: ") + f) }
            if let c = command { lines.append(L("Command: ", "Befehl: ") + c) }
            if let u = url { lines.append(L("Address: ", "Adresse: ") + u) }
            lines.append(contentsOf: notes ?? [])
            return lines.joined(separator: "\n")
        }
    }
}

/// `deploys logins test show --json`: what a project wants run, and a hash of exactly that text.
struct TestAccountPlan: Decodable, Equatable, Sendable {
    let command: String?
    let url: String?
    let user: String?
    let dir: String?
    let hash: String?

    static func parse(_ data: Data?) -> TestAccountPlan? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(TestAccountPlan.self, from: data)
    }

    /// What the person reads before the command may run.
    var question: String {
        L("Command: ", "Befehl: ") + (command ?? "") + "\n\n" + L("Runs in: ", "Läuft in: ") + (dir ?? "?") + "\n"
            + L("Address: ", "Adresse: ") + (url ?? "?") + "\n" + L("User name: ", "Benutzername: ") + (user ?? "?") + "\n\n"
            + L("The new password is given to it on stdin. It runs only now, and again only if you confirm a changed text.",
                "Das neue Passwort bekommt er auf stdin. Er läuft nur jetzt und wieder nur, wenn du einen geänderten Text bestätigst.")
    }
}

/// The calls to the CLI, without any view state (tested with a fake runner).
enum TestAccountsFlow {
    static func list() async -> (rows: [TestAccount]?, why: String) {
        let a = await Tool.answer(["logins", "test", "list", "--json"], timeout: 180)
        return (TestAccount.parse(a.data), a.why)
    }

    private static func said(_ error: Error) -> String { (error as? ToolError)?.message ?? error.localizedDescription }
    private static func lastLine(_ d: Data) -> String { String(decoding: d, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? "" }

    /// Makes the account of one project. A command that is new or changed is shown first; without a yes nothing runs.
    static func create(_ a: TestAccount, confirm: @Sendable (TestAccountPlan) async -> Bool) async -> String {
        if a.needsConfirm {
            guard let plan = TestAccountPlan.parse(try? await Tool.run(["logins", "test", "show", a.project, "--json"], timeout: 30)),
                  let hash = plan.hash, plan.command != nil else {
                return L("The repo's description could not be read. In the terminal: deploys logins test show \(a.project)",
                         "Die Beschreibung des Repos ließ sich nicht lesen. Im Terminal: deploys logins test show \(a.project)")
            }
            guard await confirm(plan) else { return L("Not confirmed. Nothing was made.", "Nicht bestätigt. Nichts wurde angelegt.") }
            do { _ = try await Tool.run(["logins", "test", "approve", a.project, "--yes", "--hash", hash], timeout: 30) } catch { return said(error) }
        }
        do { return lastLine(try await Tool.run(["logins", "test", "create", a.project], timeout: 180)) } catch { return said(error) }
    }

    /// The suggestion for one project, read from its local checkout only.
    static func suggestion(_ a: TestAccount) async -> TestAccountSuggestion? {
        TestAccountSuggestion.parse(try? await Tool.run(["logins", "test", "suggest", a.project, "--json"], timeout: 60))
    }

    /// Writes the suggestion as .deploy-center/test-login.json in the checkout (never over a file, no commit, nothing run).
    /// The command still needs the confirmation of its exact text before its first run.
    static func writeSuggestion(_ a: TestAccount) async -> String {
        do { return lastLine(try await Tool.run(["logins", "test", "init", a.project], timeout: 60)) } catch { return said(error) }
    }

    /// Goes through every open project: a confirmed command runs, a new or changed one is shown first, and a project without a
    /// description gets its suggestion shown (`accept`) before that is written. Nothing runs without a yes to its exact text. The
    /// last lines name the projects that cannot be made yet and why.
    static func createMissing(_ rows: [TestAccount], accept: @Sendable (TestAccount, TestAccountSuggestion) async -> Bool,
                              confirm: @Sendable (TestAccountPlan) async -> Bool) async -> String {
        var lines: [String] = [], noScript: [String] = [], noCheckout: [String] = []
        for a in rows where a.canCreate { lines.append("\(a.project): " + (await create(a, confirm: confirm))) }
        let open = rows.filter(\.canSuggest)
        if !open.isEmpty {
            guard let found = TestAccountSuggestion.parseAll(try? await Tool.run(["logins", "test", "suggest", "--all", "--json"], timeout: 180)) else {
                return (lines + [L("Could not read the suggestions. In the terminal: deploys logins test suggest --all",
                                   "Die Vorschläge ließen sich nicht lesen. Im Terminal: deploys logins test suggest --all")]).joined(separator: "\n")
            }
            for a in open {
                guard let s = found[a.project], s.kind != "no-checkout" else { noCheckout.append(a.project); continue }
                guard s.canWrite else { noScript.append(a.project); continue }
                guard await accept(a, s) else { lines.append("\(a.project): " + L("skipped", "übersprungen")); continue }
                do { _ = try await Tool.run(["logins", "test", "init", a.project], timeout: 60) } catch { lines.append("\(a.project): " + said(error)); continue }
                let described = TestAccount(project: a.project, user: a.user, url: a.url, state: "needs-approval", created: nil)
                lines.append("\(a.project): " + (await create(described, confirm: confirm)))
            }
        }
        if !noScript.isEmpty {
            lines.append(L("The repo needs a script seed:test-user first (docs/TEST-LOGINS.md): ", "Das Repo braucht zuerst ein Skript seed:test-user (docs/TEST-LOGINS.de.md): ") + noScript.joined(separator: ", "))
        }
        if !noCheckout.isEmpty { lines.append(L("No checkout on this Mac: ", "Kein Checkout auf diesem Mac: ") + noCheckout.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    private static let adoptedKey = "adoptedTestLogins"
    private static func adopted(_ d: UserDefaults) -> Set<String> { Set(d.stringArray(forKey: adoptedKey) ?? []) }

    /// Remove also takes back the copy that `adopt` stored as an ordinary login (same host and user name, which only this account has).
    static func remove(_ a: TestAccount, store: LoginStore? = nil, defaults: UserDefaults = .standard) async -> String {
        do {
            let line = lastLine(try await Tool.run(["logins", "test", "remove", a.project], timeout: 30))
            // Only a copy that adopt itself made (it registered it then) is taken back; an ordinary login of the same host
            // and user name that the person saved stays.
            if let host = a.browserHost, let user = a.user, adopted(defaults).contains(host + "\n" + user) {
                (store ?? BrowserLogins.store).remove(SavedLogin(host: host, user: user))
                defaults.set(adopted(defaults).subtracting([host + "\n" + user]).sorted(), forKey: adoptedKey)
                LocalTestSignIn.unregister(SavedLogin(host: host, user: user), defaults: defaults)
            }
            return line
        } catch { return said(error) }
    }

    /// Stores the test account as an ordinary login of the built-in browser (the password is read from its keychain item after
    /// Touch ID and copied there), so it can be ticked under "Automatic sign-in …". That stays off until the person ticks it, with
    /// its one Touch ID: nothing here turns it on.
    static func adopt(_ a: TestAccount, store: LoginStore, defaults: UserDefaults = .standard, password: (String, String) async -> String?) async -> String {
        guard a.state == "ready", let host = a.browserHost, let user = a.user else {
            return L("The built-in browser signs in on https test addresses and on localhost, 127.0.0.1, *.localhost and *.test only.",
                     "Der eingebaute Browser meldet nur auf https-Testadressen sowie auf localhost, 127.0.0.1, *.localhost und *.test an.")
        }
        if store.list().contains(SavedLogin(host: host, user: user)) { return L("\(host) is stored as a login already.", "\(host) ist schon als Zugang hinterlegt.") }
        guard let pw = await password(host, user) else { return L("Cancelled or not found in the keychain.", "Abgebrochen oder nicht im Schlüsselbund gefunden.") }
        if let error = store.save(host: host, user: user, password: pw) { return error }
        defaults.set(adopted(defaults).union([host + "\n" + user]).sorted(), forKey: adoptedKey)   // the copy is ours: remove may take it back
        LocalTestSignIn.register(SavedLogin(host: host, user: user), defaults: defaults)   // only now may this login use http on its local address
        return L("Stored as a login for \(host). To let Deploy Center sign in there by itself, tick it under Automatic sign-in …",
                 "Als Zugang für \(host) hinterlegt. Damit Deploy Center dort selbst anmeldet, hake ihn unter Automatisch anmelden … an.")
    }

    /// Shows the suggestion; true when the person wants it written to the checkout.
    @MainActor static func show(_ s: TestAccountSuggestion) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("Suggestion for the test account", "Vorschlag für das Testkonto") + (s.project.map { ": " + Demo.mask($0) } ?? "")
        alert.informativeText = s.text
        if s.canWrite {
            alert.addButton(withTitle: L("Write .deploy-center/test-login.json", ".deploy-center/test-login.json schreiben"))
            alert.addButton(withTitle: L("Close", "Schließen"))
            return alert.runModal() == .alertFirstButtonReturn
        }
        alert.addButton(withTitle: L("Close", "Schließen"))
        _ = alert.runModal()
        return false
    }

    @MainActor static func ask(_ p: TestAccountPlan) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("Run this command to make the test account?", "Diesen Befehl ausführen, um das Testkonto anzulegen?")
        alert.informativeText = p.question
        alert.addButton(withTitle: L("Run it", "Ausführen"))
        alert.addButton(withTitle: L("Cancel", "Abbrechen"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// The keychain item `deploys logins test create` wrote. Read only after Touch ID or the Mac's password, and only to copy it into the
/// ordinary logins (TestAccountsFlow.adopt); the password goes nowhere else.
enum TestLoginKeychain {
    static let label = "Deploy Center test login"

    static func password(host: String, user: String) async -> String? {
        let reason = L("Use the test account \(user) for signing in on \(host)", "Das Testkonto \(user) zum Anmelden auf \(host) verwenden")
        let ctx = LAContext()
        ctx.localizedReason = reason
        let ok: Bool = await withCheckedContinuation { c in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { good, _ in c.resume(returning: good) }
        }
        guard ok else { return nil }
        var q: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: host, kSecAttrAccount as String: user,
                                kSecAttrLabel as String: label, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
                                kSecUseAuthenticationContext as String: ctx]
        for dataProtection in [true, false] {
            q[kSecUseDataProtectionKeychain as String] = dataProtection
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return String(data: d, encoding: .utf8) }
        }
        return nil
    }
}

@MainActor final class TestAccounts: ObservableObject {
    static let shared = TestAccounts()
    @Published private(set) var rows: [TestAccount] = []
    @Published private(set) var busy = false
    @Published var note: String?

    @Published private(set) var unread: String?   // why the last read of the list failed; a later good one takes the message away

    /// Something is left to go through: an account to make or a suggestion to look at.
    var missing: Int { rows.filter { $0.canCreate || $0.canSuggest }.count }

    func load() async {
        var r = await TestAccountsFlow.list()
        if r.rows == nil, !Task.isCancelled { r = await TestAccountsFlow.list() }   // a busy Mac or an update of the CLI right now: once more
        if Task.isCancelled { return }
        if let read = r.rows { rows = read }
        unread = r.rows == nil ? r.why : nil
    }

    private func work(_ job: () async -> String) async { busy = true; note = await job(); busy = false; await load() }

    func create(_ a: TestAccount) async { await work { await TestAccountsFlow.create(a) { p in await MainActor.run { TestAccountsFlow.ask(p) } } } }
    func createMissing() async {
        let open = rows
        await work {
            await TestAccountsFlow.createMissing(open, accept: { _, s in await MainActor.run { TestAccountsFlow.show(s) } },
                                                 confirm: { p in await MainActor.run { TestAccountsFlow.ask(p) } })
        }
    }
    func suggest(_ a: TestAccount) async {
        busy = true
        if let s = await TestAccountsFlow.suggestion(a) {
            busy = false
            if TestAccountsFlow.show(s) { await work { await TestAccountsFlow.writeSuggestion(a) } }
        } else {
            note = L("Could not read a suggestion. In the terminal: deploys logins test suggest \(a.project)", "Ein Vorschlag ließ sich nicht lesen. Im Terminal: deploys logins test suggest \(a.project)")
            busy = false
        }
    }
    func remove(_ a: TestAccount) async { await work { await TestAccountsFlow.remove(a) } }
    func adopt(_ a: TestAccount) async {
        await work { await TestAccountsFlow.adopt(a, store: BrowserLogins.store) { h, u in await TestLoginKeychain.password(host: h, user: u) } }
    }
}

/// The section in the window Logins.
struct TestAccountsSection: View {
    @ObservedObject var model = TestAccounts.shared
    /// The account whose Remove waits for the answer: the password is gone for good.
    @State private var removing: TestAccount?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Test accounts", "Testkonten")).font(.headline)
                Spacer()
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel(L("Working", "Arbeitet")) }
                Button(L("Create all missing", "Alle fehlenden anlegen")) { Task { await model.createMissing() } }
                    .disabled(model.busy || model.missing == 0)
                    .help(L("Goes through the open projects. Each new command is shown first and runs only with your OK. Projects that cannot be made yet are named with the reason.",
                            "Geht die offenen Projekte durch. Jeder neue Befehl wird erst gezeigt und läuft nur mit deinem OK. Projekte, bei denen es noch nicht geht, werden mit Grund genannt."))
            }
            Text(L("Each project can have a test account on its test address (localhost, *.test, staging …), so nobody has to sign in to test. The password is made at random and stays in the keychain.",
                   "Jedes Projekt kann ein Testkonto auf seiner Testadresse haben (localhost, *.test, staging …), damit sich zum Testen niemand anmelden muss. Das Passwort wird zufällig erzeugt und bleibt im Schlüsselbund."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.rows.isEmpty {
                Text(TestAccount.summary(model.rows)).font(.caption).foregroundStyle(.secondary).accessibilityLabel(TestAccount.summary(model.rows))
            }
            if model.rows.isEmpty || TestAccount.nothingYet(model.rows) {
                Text(L("Nothing yet. To start, a repo says how its account is made: a file .deploy-center/test-login.json with the command (for example a seed script) and the test address. Then press Create here. Details: docs/CLI.md, Test logins.",
                       "Noch nichts. Zum Anfang sagt ein Repo, wie sein Konto entsteht: eine Datei .deploy-center/test-login.json mit dem Befehl (zum Beispiel ein Seed-Skript) und der Testadresse. Dann hier auf Anlegen drücken. Einzelheiten: docs/CLI.md, Test logins."))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if model.rows.contains(where: { $0.state == "ready" && $0.browserHost == nil }) {
                Text(L("The built-in browser's sign-in works on https test addresses and on localhost, 127.0.0.1, *.localhost and *.test (also http). Other http addresses cannot use it.",
                       "Die Anmeldung des eingebauten Browsers funktioniert auf https-Testadressen und auf localhost, 127.0.0.1, *.localhost und *.test (auch http). Andere http-Adressen können sie nicht nutzen."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let why = model.unread {
                CardFailure(text: L("Could not read the test accounts. In the terminal: deploys logins test list", "Die Testkonten ließen sich nicht lesen. Im Terminal: deploys logins test list"), why: why) { await model.load() }
            }
            if let n = model.note { Text(n).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.rows) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: Demo.mask(r.project))
                                if let u = r.user, let a = r.url { Text(verbatim: Demo.mask(u) + " · " + Demo.mask(a)).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(r.stateText).font(.caption).foregroundStyle(r.usable || r.state == "no-login" ? Color.secondary : Color.warningText)
                            if r.canSuggest {
                                Button(L("Suggestion …", "Vorschlag …")) { Task { await model.suggest(r) } }.disabled(model.busy)
                                    .help(L("Looks at the local checkout only (nothing is run, no .env is read) and shows how this repo could make its test account.",
                                            "Schaut nur in den lokalen Checkout (nichts wird ausgeführt, keine .env gelesen) und zeigt, wie dieses Repo sein Testkonto anlegen könnte."))
                            }
                            if r.canCreate { Button(L("Create", "Anlegen")) { Task { await model.create(r) } }.disabled(model.busy) }
                            if r.state == "ready", r.browserHost != nil {
                                Button(L("Use for sign-in …", "Zum Anmelden verwenden …")) { Task { await model.adopt(r) } }.disabled(model.busy)
                                    .help(L("Stores it as a login of the built-in browser, so it can be ticked under Automatic sign-in. That stays off until you tick it.",
                                            "Hinterlegt es als Zugang des eingebauten Browsers, damit es unter Automatisch anmelden angehakt werden kann. Das bleibt aus, bis du es anhakst."))
                            }
                            if r.exists { Button(L("Remove", "Entfernen")) { removing = r }.disabled(model.busy) }
                        }
                        .controlSize(.small)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxHeight: 150)
        }
        .task { await model.load() }
        .alert(L("Remove the test account of \(Demo.mask(removing?.project ?? ""))?", "Testkonto von \(Demo.mask(removing?.project ?? "")) entfernen?"),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { r in
            Button(L("Remove", "Entfernen"), role: .destructive) { Task { await model.remove(r) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { _ in
            Text(L("The password in the keychain is deleted. The account in your app stays, so making it again can fail because the user exists already.",
                   "Das Passwort im Schlüsselbund wird gelöscht. Das Konto in deiner App bleibt, ein neues Anlegen kann deshalb scheitern, weil es den Nutzer schon gibt."))
        }
    }
}
