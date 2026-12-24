// Deploy Center — "From Proton Pass" in the Logins overview: takes the logins of the person's own apps out of Proton Pass with
// Proton's own command line tool (pass-cli) and puts them into the keychain, without a CSV file in between. The person signs in to
// Proton in the browser. As long as pass-cli is signed in, any program of this user can read the whole vault with it, so a
// sign-in made here ends with the import. The tool can only hand over all logins of a vault at once; what does not belong to
// one of the apps stays in this process and is dropped.

import AppKit

enum ProtonPass {
    // MARK: pure helpers (tested)

    /// `www.` or not is the same site here: Proton keeps the address the person saved, the app list the one that answers.
    static func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }

    /// `pass-cli vault list --output json`: the share ids; nil when it is something else.
    static func shares(_ data: Data) -> [String]? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { $0["vaults"] as? [[String: Any]] }?.compactMap { $0["share_id"] as? String }
    }

    /// `pass-cli item list --show-secrets --output json`: the logins for one of `hosts`, under the host of the app list. nil when it
    /// is something else.
    static func rows(_ data: Data, hosts: Set<String>) -> [BrowserCredentials.Row]? {
        guard let items = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["items"] as? [[String: Any]] else { return nil }
        let wanted = Dictionary(hosts.map { (bare($0), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [BrowserCredentials.Row] = []
        for i in items {
            guard let login = ((i["content"] as? [String: Any])?["content"] as? [String: Any])?["Login"] as? [String: Any],
                  let password = login["password"] as? String, !password.isEmpty else { continue }
            let user = [login["username"], login["email"]].compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) ?? SavedLogin.passwordOnly
            let found = Set((login["urls"] as? [String] ?? []).compactMap { BrowserCredentials.host($0).flatMap { wanted[bare($0)] } })
            out += found.sorted().map { .init(host: $0, user: user, password: password) }
        }
        return out
    }

    /// The sign-in address pass-cli prints; only one of Proton is opened.
    static func signInURL(_ output: String) -> URL? {
        output.split(whereSeparator: \.isWhitespace).lazy.compactMap { URL(string: String($0)) }
            .first { u in u.scheme == "https" && (u.host == "proton.me" || u.host?.hasSuffix(".proton.me") == true) }
    }

    // MARK: the import

    /// Returns the sentence to show.
    @MainActor static func importLogins(hosts: Set<String>) async -> String {
        guard let cli = await ClaudeEnv.find("pass-cli", overrideKey: "protonPassCLIPath", candidates: ["/opt/homebrew/bin/pass-cli", "/usr/local/bin/pass-cli"]) else {
            return L("Proton's command line tool is missing. In the terminal: brew install protonpass/tap/pass-cli",
                     "Protons Kommandozeilen-Programm fehlt. Im Terminal: brew install protonpass/tap/pass-cli")
        }
        // Signed in already: that session is the person's own and stays.
        let own = await run(cli, ["info"]).status == 0
        if !own {
            guard await signIn(cli) else {
                await signOut(cli)
                return L("The Proton sign-in did not finish. Nothing was taken over.", "Die Proton-Anmeldung wurde nicht abgeschlossen. Nichts wurde übernommen.")
            }
        }
        let found = await logins(cli, hosts)
        let left = own ? true : await signOut(cli)
        let warning = left ? "" : " " + L("Signing out of Proton failed. In the terminal: pass-cli logout --force", "Das Abmelden bei Proton ist gescheitert. Im Terminal: pass-cli logout --force")
        guard let found else { return L("Proton Pass could not be read. Nothing was taken over.", "Proton Pass ließ sich nicht lesen. Nichts wurde übernommen.") + warning }
        var saved = 0
        var failed: [(host: String, why: String)] = []
        for row in found {
            if let why = BrowserLogins.store.save(host: row.host, user: row.user, password: row.password) {
                failed.append((row.host, why))
            } else {
                saved += 1
            }
        }
        return report(hosts: hosts, found: found.map(\.host), saved: saved, failed: failed) + warning
    }

    /// What was taken over: a login Proton had but the keychain refused is not "none there".
    static func report(hosts: Set<String>, found: [String], saved: Int, failed: [(host: String, why: String)]) -> String {
        var text = L("Taken over from Proton Pass: \(saved) logins.", "Aus Proton Pass übernommen: \(saved) Zugänge.")
        let none = hosts.subtracting(found).sorted().map { Demo.mask($0) }.joined(separator: ", ")
        if !none.isEmpty { text += " " + L("None there for: ", "Dort keiner für: ") + none }
        if let why = failed.first?.why {
            let names = Set(failed.map(\.host)).sorted().map { Demo.mask($0) }.joined(separator: ", ")
            text += " " + L("Found but not saved: ", "Gefunden, aber nicht gespeichert: ") + names + " (\(why))"
        }
        return text
    }

    private static func logins(_ cli: String, _ hosts: Set<String>) async -> [BrowserCredentials.Row]? {
        let v = await run(cli, ["vault", "list", "--output", "json"])
        guard v.status == 0, let ids = shares(v.out) else { return nil }
        var all: [BrowserCredentials.Row] = []
        for id in ids {
            let r = await run(cli, ["item", "list", "--share-id", id, "--filter-type", "login", "--filter-state", "active", "--show-secrets", "--output", "json"])
            guard r.status == 0, let some = rows(r.out, hosts: hosts) else { return nil }
            all += some
        }
        return all
    }

    @discardableResult private static func signOut(_ cli: String) async -> Bool {
        if await run(cli, ["logout"]).status == 0 { return true }
        return await run(cli, ["info"]).status != 0
    }

    private static var env: [String: String] {
        ProcessInfo.processInfo.environment.merging(["PROTON_PASS_DISABLE_TELEMETRY": "1"]) { $1 }
    }

    private static func run(_ cli: String, _ args: [String]) async -> (status: Int32?, out: Data) {
        let r = await Tool.exec(cli, args, env: env, cwd: URL(fileURLWithPath: NSHomeDirectory()), mergeStderr: false, timeout: 120)
        return (r.status, r.out)
    }

    /// Runs `pass-cli login` and opens the address it prints. pass-cli itself gives up after 10 minutes.
    @MainActor private static func signIn(_ cli: String) async -> Bool {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: cli); p.arguments = ["login"]; p.environment = env
        p.standardInput = FileHandle.nullDevice; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        let ended = AsyncStream<Int32> { c in p.terminationHandler = { c.yield($0.terminationStatus); c.finish() } }
        guard (try? p.run()) != nil else { return false }
        var text = "", opened = false
        do {
            for try await line in pipe.fileHandleForReading.bytes.lines where !opened {
                text += line + "\n"
                if let u = signInURL(text) { NSWorkspace.shared.open(u); opened = true }
            }
        } catch {}
        for await status in ended { return status == 0 }
        return false
    }
}
