// Deploy Center — Calling the bundled `deploys` script, the language, the error log.

import SwiftUI
import AppKit

// MARK: - Language (Settings → General → Language; by default German if the Mac prefers it)

/// The choice is the app's own `AppleLanguages` (["en"] or ["de"]), which macOS reads at launch,
/// so `Locale.preferredLanguages` and the system texts follow it. No key: the Mac's language.
let isGerman = (Locale.preferredLanguages.first ?? "en").hasPrefix("de")
/// Only the text of the chosen language is built (each one may interpolate numbers and names).
func L(_ en: @autoclosure () -> String, _ de: @autoclosure () -> String) -> String {
    isGerman ? de() : isPseudoLocale ? pseudoLocalized(en()) : en()
}

/// A start option for looking only (`open -a "Deploy Center" --args --pseudo-locale`, or DC_PSEUDO_LOCALE=1 in the environment):
/// every English text comes out accented and about 40 % longer, in brackets, so a text that would be cut off in German or Finnish
/// shows itself without changing the language. Texts that are also compared or sent to the CLI break on purpose; it is not a setting.
let isPseudoLocale = ProcessInfo.processInfo.arguments.contains("--pseudo-locale") || ProcessInfo.processInfo.environment["DC_PSEUDO_LOCALE"] == "1"

/// "Settings" becomes "[Šéţţíñĝš ····]": accents on the vowels and common consonants, dots for the added length.
func pseudoLocalized(_ text: String) -> String {
    let map: [Character: Character] = ["a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý", "c": "ç", "n": "ñ", "s": "š", "t": "ţ", "g": "ĝ",
                                       "A": "Å", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý", "C": "Ç", "N": "Ñ", "S": "Š", "T": "Ţ", "G": "Ĝ"]
    var out = ""
    var skip = false   // a format specifier such as %@ or %d stays as it is
    for ch in text {
        if ch == "%" { skip = true; out.append(ch); continue }
        if skip { skip = false; out.append(ch); continue }
        out.append(map[ch] ?? ch)
    }
    return "[" + out + " " + String(repeating: "·", count: max(2, text.count * 4 / 10)) + "]"
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, de
    var id: String { rawValue }
    /// English and Deutsch stay untranslated, so someone stuck in the wrong one still finds theirs.
    var title: String {
        switch self {
        case .system: return L("Same as the Mac", "Wie der Mac")
        case .en: return "English"
        case .de: return "Deutsch"
        }
    }
    static var chosen: AppLanguage { chosen(in: .standard, domain: Bundle.main.bundleIdentifier ?? "") }
    /// The app's own choice only (its persistent domain), not the Mac's list that `standard` also shows.
    static func chosen(in d: UserDefaults, domain: String) -> AppLanguage {
        guard let list = d.persistentDomain(forName: domain)?["AppleLanguages"] as? [String],
              let first = list.first else { return .system }
        return first.hasPrefix("de") ? .de : first.hasPrefix("en") ? .en : .system
    }
    /// Takes effect at the next launch (the texts are fixed when the views are built).
    /// "Same as the Mac" removes the key, so the Mac's list counts again.
    func save(to d: UserDefaults = .standard) {
        if self == .system { d.removeObject(forKey: "AppleLanguages") }
        else { d.set([rawValue], forKey: "AppleLanguages") }
    }
    /// The language this choice shows after a restart.
    var resolved: AppLanguage {
        resolved(mac: UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String])
    }
    /// `mac`: the Mac's own language list.
    func resolved(mac: [String]?) -> AppLanguage {
        guard self == .system else { return self }
        return (mac?.first ?? "en").hasPrefix("de") ? .de : .en
    }
    /// What the app shows now, which may differ from `chosen` until it restarts.
    static var running: AppLanguage { isGerman ? .de : .en }
}

/// Asks before quitting (or restarting) while deploys run; true when the app may go. No question
/// when nothing runs. The menu bar's Quit and `relaunchApp` share it.
@MainActor func confirmQuit(running: Int, rollbacks: Int = 0, restart: Bool = false) -> Bool {
    guard ExportQueue.shared.confirmQuit(restart: restart), AgentsStore.shared.confirmQuit(restart: restart) else { return false }
    guard running > 0 || rollbacks > 0 else { return true }
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    if running > 0 {
        a.messageText = L("\(running) \(running == 1 ? "deploy is" : "deploys are") still running", "\(running) \(running == 1 ? "Deploy läuft" : "Deploys laufen") noch")
        var text = L("Builds that already started go on at Vercel or Render, but Deploy Center stops following them and queued ones do not start.",
                     "Gestartete Builds laufen bei Vercel oder Render weiter, aber Deploy Center verfolgt sie nicht mehr, und wartende starten nicht.")
        if rollbacks > 0 { text += " " + L("A rollback that is counting down does not start.", "Ein Rollback im Countdown startet nicht.") }
        a.informativeText = text
    } else {
        a.messageText = L("A rollback is about to start", "Gleich startet ein Rollback")
        a.informativeText = L("If Deploy Center closes now, the rollback does not start.", "Wird Deploy Center jetzt beendet, startet das Rollback nicht.")
    }
    a.addButton(withTitle: L("Keep running", "Weiterlaufen lassen"))
    a.addButton(withTitle: restart ? L("Restart anyway", "Trotzdem neu starten") : L("Quit anyway", "Trotzdem beenden"))
    return a.runModal() == .alertSecondButtonReturn
}

/// Quits after asking when deploys run, and opens the app again. No `open -n`: if the quit is
/// cancelled, `open` only brings the running copy forward, so there are never two.
@MainActor func relaunchApp(running deploys: Int, rollbacks: Int = 0) {
    guard confirmQuit(running: deploys, rollbacks: rollbacks, restart: true) else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    // Waits until this copy is gone (at most 10 s), then opens the bundle again.
    p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null && [ $((i+=1)) -le 50 ]; do sleep 0.2; done; /usr/bin/open \"$2\"",
                   "relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
    do { try p.run() } catch {
        // The person already said yes: say why nothing happens.
        Log.write("relaunch: \(error.localizedDescription)")
        let a = NSAlert()
        a.messageText = L("Deploy Center could not restart", "Deploy Center konnte nicht neu starten")
        a.informativeText = error.localizedDescription
        a.runModal()
        return
    }
    NSApp.terminate(nil)
}

// MARK: - Calling the script

enum Tool {
    /// The script ships inside the app, so a download needs nothing but the app.
    static var path: String {
        if let t = testScript { return t }
        if let testPath { return testPath }
        if let bundled = Bundle.main.path(forResource: "deploys", ofType: nil) { return bundled }
        // An app bundle that lost its script fails with "no such file" rather than running whatever lies in ~/bin.
        if Bundle.main.bundleIdentifier != nil { return Bundle.main.bundlePath + "/Contents/Resources/deploys" }
        noteFallback()
        return NSHomeDirectory() + "/bin/deploys"
    }
    /// Tests only: a stand-in script instead of the real one, so nothing reaches an account.
    nonisolated(unsafe) static var testPath: String?
    /// A binary without a bundle (tests, a bare `swiftc`) uses ~/bin/deploys, which may be
    /// another version with other JSON. Said once in the log, with that script's version.
    private static let fallbackNoted: Void = {
        // Only the fact: asking that script for its version here could hang every call.
        let mine = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.write("no bundled deploys: using ~/bin/deploys (its JSON may differ), app \(mine) – check with `deploys --version`")
    }()
    private static func noteFallback() { _ = fallbackNoted }

    /// The PATH of the person's login shell, read once, so `vercel` installed through nvm, volta or
    /// fnm is found too. The usual places come first in case the shell says nothing in time.
    static var searchPath: String {
        pathLock.lock(); defer { pathLock.unlock() }
        if let p = pathCache { return p }
        let p = readSearchPath(); pathCache = p; return p
    }
    private static let pathLock = NSLock()
    nonisolated(unsafe) private static var pathCache: String?
    /// "Check again" after installing a CLI: it may sit in a folder that is new.
    static func forgetSearchPath() {
        pathLock.lock(); defer { pathLock.unlock() }
        pathCache = nil; UserDefaults.standard.removeObject(forKey: "searchPath")
    }
    private static func readSearchPath() -> String {
        // Reading it starts a login shell (up to 3 s); once a day is enough. A shell that did not
        // answer in time is not saved, so the next start tries again instead of a day without it.
        let d = UserDefaults.standard
        // A saved PATH with a folder that is gone (nvm, fnm or volta moved to another node) is read anew.
        if let saved = d.string(forKey: "searchPath"), Date().timeIntervalSince1970 - d.double(forKey: "searchPathAt") < 86400,
           pathFoldersExist(saved) { return deduped(saved) }
        let (found, complete) = computeSearchPath()
        let result = deduped(found)
        if complete { d.set(result, forKey: "searchPath"); d.set(Date().timeIntervalSince1970, forKey: "searchPathAt") }
        return result
    }

    /// Each folder of a PATH once, in the order of its first appearance (empty entries go).
    static func deduped(_ path: String) -> String {
        var seen = Set<Substring>()
        return path.split(separator: ":").filter { seen.insert($0).inserted }.joined(separator: ":")
    }

    /// Every node-manager folder of a PATH (nvm, fnm, volta: they move with each node version)
    /// still exists. Fixed places such as ~/.local/bin may be missing for good and are not checked.
    static func pathFoldersExist(_ path: String) -> Bool {
        let managers = ["/.nvm/versions/", "/fnm", "/.fnm/", "/.volta/", "/.asdf/installs/"]
        return path.split(separator: ":").map(String.init).filter { p in managers.contains { p.contains($0) } }
            .allSatisfy { FileManager.default.fileExists(atPath: $0) }
    }

    /// The fixed places plus the shell's PATH. zsh is started interactive as well (`-i`), because
    /// nvm and fnm are usually set up in ~/.zshrc, which a login shell alone does not read.
    private static func computeSearchPath() -> (String, complete: Bool) {
        let fixed = "/opt/homebrew/bin:/usr/local/bin:" + NSHomeDirectory() + "/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        let shellPath = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shellPath)
        // Markers, so whatever an interactive shell prints on its own is not taken for the PATH.
        p.arguments = [shellPath.hasSuffix("zsh") ? "-ilc" : "-lc", "printf '__DC_PATH__%s__DC_END__' \"$PATH\""]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (fixed, false) }
        let lock = NSLock(); var late = false
        let killer = DispatchWorkItem {
            guard p.isRunning else { return }
            lock.lock(); late = true; lock.unlock()
            killTree(p.processIdentifier)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: killer)
        // Read on its own queue and waited for 4 s at most: something ~/.zshrc started (tmux, an
        // agent) may hold the pipe open long after the shell is gone.
        var data = Data()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let d = out.fileHandleForReading.readDataToEndOfFile()
            lock.lock(); data = d; lock.unlock(); done.signal()
        }
        let finished = done.wait(timeout: .now() + 4) == .success
        killer.cancel()
        if finished { p.waitUntilExit() } else { killTree(p.processIdentifier) }
        lock.lock(); let timedOut = late || !finished; let got = data; lock.unlock()
        let text = String(decoding: got, as: UTF8.self)
        guard let open = text.range(of: "__DC_PATH__", options: .backwards),
              let close = text.range(of: "__DC_END__", range: open.upperBound..<text.endIndex) else {
            if timedOut { Log.write("login shell gave no PATH within 3 s; using the usual places") }
            return (fixed, false)
        }
        let shell = String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (shell.isEmpty ? fixed : fixed + ":" + shell, !timedOut)
    }

    /// Tests only: answers every script call instead of the script, so the queue, following and
    /// cancelling can be run without a network or an account. Never set in the app.
    nonisolated(unsafe) static var testRunner: (@Sendable ([String]) async throws -> Data)?
    /// Tests only: a stand-in script run by bash instead of `deploys`, for the pipes, the timeout,
    /// stdin and cancelling. Never set in the app.
    nonisolated(unsafe) static var testScript: String?

    /// Runs off the main thread. A GUI app does not get the shell's PATH, and `vercel` needs node.
    /// stdout and stderr are read at the same time (reading one to the end first can deadlock
    /// once the other fills its pipe), and a command that hangs is ended after `timeout` seconds.
    static func run(_ args: [String], stdin: String? = nil, timeout: Double = 120, background: Bool = false) async throws -> Data {
        if let fake = testRunner { return try await fake(args) }
        // The same read already running: wait for it instead of starting it again.
        if ToolShare.shareable(args, stdin: stdin) {
            return try await ToolShare.shared.join("\(background) \(timeout) \(args.joined(separator: " "))") {
                try await start(args, stdin: nil, timeout: timeout, background: background)
            }
        }
        let changes = ToolShare.changes(args, stdin: stdin)
        if changes { ToolShare.shared.outdate() }
        defer { if changes { ToolShare.shared.outdate() } }
        return try await start(args, stdin: stdin, timeout: timeout, background: background)
    }

    private static func start(_ args: [String], stdin: String?, timeout: Double, background: Bool) async throws -> Data {
        // Background reads wait for one of a few slots; their timeout starts once they run.
        var held = false
        if background, let rank = ToolGate.rank(args) { held = try await ToolGate.shared.acquire(rank: rank) }
        defer { if held { ToolGate.shared.release() } }
        // A cancelled Swift task ends the process too, instead of letting it run to its timeout.
        let running = Running()
        return try await withTaskCancellationHandler {
            try await runProcess(args, stdin: stdin, timeout: timeout, running: running)
        } onCancel: { running.cancel() }
    }

    /// The process of one `run`, so a cancel from another thread can reach it.
    final class Running: @unchecked Sendable {
        private let lock = NSLock(); private var pid: pid_t = 0; private var cancelled = false
        func started(_ p: pid_t) -> Bool { lock.lock(); defer { lock.unlock() }; pid = p; return !cancelled }
        /// Ended: a late cancel must not reach a process id that was given out again.
        func finished() { lock.lock(); pid = 0; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func cancel() {
            lock.lock(); cancelled = true; let p = pid; lock.unlock()
            if p > 0 { killTree(p) }
        }
    }

    /// What one `run` collects from its process; reached from the pipe, exit and timeout handlers.
    /// The lock keeps them apart, and the answer is given exactly once.
    private final class Collect: @unchecked Sendable {
        let lock = NSLock()
        var out = Data(), err = Data(), timedOut = false, capped = false, answered = false, openPipes = 2, exited = false
        let deliver: (Result<Data, Error>) -> Void
        init(_ deliver: @escaping (Result<Data, Error>) -> Void) { self.deliver = deliver }
        /// True for the one caller that may answer.
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if answered { return false }; answered = true; timer?.cancel(); timer = nil; return true }
        /// The timeout; cancelled once the answer is given, so it does not hold the process until then.
        private var timer: DispatchSourceTimer?
        func after(_ seconds: Double, _ work: @escaping @Sendable () -> Void) {
            let t = DispatchSource.makeTimerSource(queue: .global())
            t.schedule(deadline: .now() + seconds)
            t.setEventHandler(handler: work)
            t.resume()
            lock.lock(); if answered { t.cancel() } else { timer = t }; lock.unlock()
        }
        /// One chunk of stdout or stderr (an empty one: that pipe ended), never past `maxOutput`
        /// together. True once, for the chunk that goes over.
        func take(_ d: Data, error: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if d.isEmpty { openPipes -= 1; return false }
            let room = Swift.max(0, Tool.maxOutput - out.count - err.count)
            let part = d.count > room ? d.prefix(room) : d
            if error { err.append(part) } else { out.append(part) }
            guard d.count > room, !capped else { return false }
            capped = true
            return true
        }
    }

    /// The arguments as the log keeps them: the text of a message to a session is left out, only its length stays.
    nonisolated static func loggable(_ args: [String]) -> String {
        var a = args
        if a.count > 3, a[0] == "control", a[1] == "send" { a = Array(a.prefix(3)) + ["(\(a.dropFirst(3).joined(separator: " ").count) characters)"] }
        if let i = a.firstIndex(of: "--force"), i + 1 < a.count { a[i + 1] = "(reason)" }
        return a.joined(separator: " ")
    }

    /// What one command may print before it is ended (stdout and stderr together).
    nonisolated static let maxOutput = 32_000_000

    /// Names the script and the tools under it need, and the prefixes of the hosts' own variables. Nothing else
    /// is handed down: an `ANTHROPIC_API_KEY`, `AWS_SECRET_ACCESS_KEY` or `GITHUB_TOKEN` in the app's
    /// environment must not reach every script call (the MCP server filters its environment the same way).
    nonisolated static let envNames: Set<String> = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "TERM", "LANG", "NO_COLOR", "SSH_AUTH_SOCK",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy", "ALL_PROXY", "all_proxy",
        // Company certificates (a TLS-inspecting proxy): without them vercel and curl fail in the app only.
        "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_CA_BUNDLE", "REQUESTS_CA_BUNDLE", "GIT_SSL_CAINFO", "GIT_SSL_CAPATH", "AWS_PROFILE", "DEPLOYS_AMPLIFY_REGIONS", "AWS_REGION", "AWS_DEFAULT_REGION",
        "__CF_USER_TEXT_ENCODING", "XPC_SERVICE_NAME"]
    nonisolated static let envPrefixes = ["DEPLOYS_", "VERCEL_", "RENDER_", "GH_", "LC_", "XDG_", "NETLIFY_", "FLY_", "RAILWAY_", "CLOUDFLARE_", "DIGITALOCEAN_",
        "COOLIFY_", "HEROKU_", "KOYEB_", "NORTHFLANK_", "FIREBASE_", "DENO_", "GITLAB_", "GITHUB_PAGES_", "GOOGLE_OAUTH_"]
    nonisolated static func childEnvironment(_ env: [String: String]) -> [String: String] {
        env.filter { k, _ in envNames.contains(k) || envPrefixes.contains { k.hasPrefix($0) } }
    }
    /// For `exec` without its own environment: the same filter, plus Docker's variables (which daemon to ask).
    nonisolated static func execEnvironment(_ env: [String: String]) -> [String: String] {
        childEnvironment(env).merging(env.filter { $0.key.hasPrefix("DOCKER_") }) { a, _ in a }
    }

    private static func runProcess(_ args: [String], stdin: String?, timeout: Double, running: Running) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [path] + args
            var env = childEnvironment(ProcessInfo.processInfo.environment)
            env["PATH"] = searchPath
            // The app journals what it starts itself; the script then writes no second line.
            env["DEPLOYS_CALLER"] = "app"
            // The app shows its own notification: `notify` then only reaches your other channels.
            if args.first == "notify" { env["DEPLOYS_NOTIFY"] = "0" }
            p.environment = env
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            // No thread waits on anything: the handlers below are called by the system, so many
            // calls at once (status polls, list reads) cost no blocked threads.
            let c = Collect { r in
                // Whatever still holds the pipes (a daemon that left the process tree) is not waited for.
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                if running.isCancelled { cont.resume(throwing: CancellationError()); return }
                if case .failure(let e as ToolError) = r, e.timedOut {
                    Log.write("deploys \(Tool.loggable(args)): no answer after \(Int(timeout)) s, ended")
                }
                cont.resume(with: r)
            }
            let timeoutError = ToolError(message: L("No answer after \(Int(timeout)) seconds – try again.",
                                                    "Keine Antwort nach \(Int(timeout)) Sekunden – nochmal versuchen."), timedOut: true)
            /// Once the process ended and both pipes are read (or `force`: the pipes are given up on).
            let finish: @Sendable (Bool) -> Void = { force in
                c.lock.lock()
                guard c.exited, force || c.openPipes == 0 else { c.lock.unlock(); return }
                let late = c.timedOut, data = c.out, errText = c.err, tooBig = c.capped
                c.lock.unlock()
                guard c.claim() else { return }
                if late { c.deliver(.failure(timeoutError)); return }
                if tooBig {
                    Log.write("deploys \(Tool.loggable(args)): more than \(maxOutput / 1_000_000) MB of output, ended")
                    c.deliver(.failure(ToolError(message: L("The command printed far too much and was stopped.", "Der Befehl gab viel zu viel aus und wurde gestoppt."), exitCode: nil))); return
                }
                if p.terminationStatus == 0 { c.deliver(.success(data)); return }
                let msg = String(data: errText, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // With --json a newer script also says the error on stdout ({"error":…,"exit":N}):
                // that is the message; the log keeps stderr too, where the detail usually is.
                // A process the system ended (SIGKILL under memory pressure) has no message: say so.
                let killed = p.terminationReason == .uncaughtSignal
                let plain = !msg.isEmpty ? msg
                    : killed ? L("The command was ended by the system (signal \(p.terminationStatus)), often for lack of memory.",
                                 "Der Befehl wurde vom System beendet (Signal \(p.terminationStatus)), oft wegen Speichermangel.")
                    : "Exit code \(p.terminationStatus)"
                let json = jsonError(data)
                let text = json ?? plain
                Log.write("deploys \(Tool.loggable(args)): \(json.map { $0 + (msg.isEmpty ? "" : " | " + msg) } ?? plain)")
                // The whole text is in the log; a toast or a row gets the end, where the cause usually is.
                // Masked here: the text reaches banners, row details and loadError.
                c.deliver(.failure(ToolError(message: shorten(LogTools.maskSecrets(CLIText.shown(text))), exitCode: p.terminationStatus, output: data)))
            }
            let read: @Sendable (FileHandle, Bool) -> Void = { h, isError in
                let d = h.availableData
                // A command with endless output must not fill the memory until the timeout: end it.
                if c.take(d, error: isError), p.isRunning { killTree(p.processIdentifier) }
                if d.isEmpty { h.readabilityHandler = nil; finish(false) }
            }
            out.fileHandleForReading.readabilityHandler = { read($0, false) }
            err.fileHandleForReading.readabilityHandler = { read($0, true) }
            p.terminationHandler = { _ in
                running.finished()
                c.lock.lock(); c.exited = true; c.lock.unlock()
                finish(false)
                // A child that outlives bash keeps the pipes open: three seconds later the answer
                // goes with what was read.
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(true) }
            }
            // Written after the start, from a queue of its own: more than a pipe buffer (64 KB) would
            // block here for good, and the old non-throwing write raises on a closed pipe.
            var inPipe: Pipe?
            if stdin != nil { let pipe = Pipe(); p.standardInput = pipe; inPipe = pipe }
            // Cancelled before it started: nothing is started at all.
            if running.isCancelled {
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                _ = c.claim()
                cont.resume(throwing: CancellationError()); return
            }
            do { try p.run() } catch {
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                _ = c.claim()
                cont.resume(throwing: error); return
            }
            if !running.started(p.processIdentifier) { killTree(p.processIdentifier) }
            if let stdin, let inPipe {
                let data = Data((stdin + "\n").utf8)
                DispatchQueue.global().async {
                    try? inPipe.fileHandleForWriting.write(contentsOf: data)
                    try? inPipe.fileHandleForWriting.close()
                }
            }
            // Ending bash alone is not enough: `vercel`, node or curl under it keep the pipes open.
            // Whatever still holds them three seconds later, the caller gets its answer.
            c.after(timeout) {
                c.lock.lock()
                guard !c.answered else { c.lock.unlock(); return }
                c.timedOut = true
                c.lock.unlock()
                if p.isRunning { killTree(p.processIdentifier) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if c.claim() { c.deliver(.failure(timeoutError)) } }
            }
        }
    }

    /// Any program (not the script), without a waiting thread: stdout, with stderr in it or dropped.
    /// After `timeout` the whole process tree is ended and the answer goes with what was read;
    /// a child that outlives the program and keeps the pipe open is not waited for either.
    /// `status` is nil when it could not start or ran out of time.
    /// Without `env`, the program gets the filtered environment (see `execEnvironment`), not the app's own.
    static func exec(_ exe: String, _ args: [String], env: [String: String]? = nil, cwd: URL? = nil,
                     mergeStderr: Bool = false, timeout: Double = 30, running: Running? = nil, stdin: FileHandle? = nil,
                     onOutput: (@Sendable (Data) -> Void)? = nil) async -> (status: Int32?, out: Data) {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.environment = env ?? execEnvironment(ProcessInfo.processInfo.environment)
            if let cwd { p.currentDirectoryURL = cwd }
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = mergeStderr ? pipe : FileHandle.nullDevice
            p.standardInput = stdin ?? FileHandle.nullDevice
            let c = Collect { _ in }
            let done: @Sendable (Bool) -> Void = { force in
                c.lock.lock()
                guard force || (c.exited && c.openPipes <= 1) else { c.lock.unlock(); return }
                let data = c.out, late = c.timedOut || !c.exited
                c.lock.unlock()
                guard c.claim() else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: (late ? nil : p.terminationStatus, data))
            }
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                c.lock.lock()
                // Never more in memory than `run` keeps: past the cap the program is ended.
                let room = Swift.max(0, Tool.maxOutput - c.out.count), over = !d.isEmpty && d.count > room && !c.capped
                if d.isEmpty { c.openPipes -= 1 } else { c.out.append(d.prefix(room)) }
                if over { c.capped = true }
                c.lock.unlock()
                if over && p.isRunning { killTree(p.processIdentifier) }
                if !d.isEmpty { onOutput?(d) }
                if d.isEmpty { h.readabilityHandler = nil; done(false) }
            }
            p.terminationHandler = { _ in
                running?.finished()
                c.lock.lock(); c.exited = true; c.lock.unlock()
                done(false)
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { done(true) }
            }
            do { try p.run() } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                _ = c.claim(); cont.resume(returning: (nil, Data())); return
            }
            if let running, !running.started(p.processIdentifier) { killTree(p.processIdentifier) }
            c.after(timeout) {
                c.lock.lock(); let open = !c.answered; if open { c.timedOut = true }; c.lock.unlock()
                guard open else { return }
                if p.isRunning { killTree(p.processIdentifier) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { done(true) }
            }
        }
    }

    /// A process and everything it started: the children first collected, then all asked to end,
    /// and after two seconds whatever is left is killed.
    static func killTree(_ root: pid_t) {
        let all = tree(of: root)
        // The start time of each, so the SIGKILL two seconds later cannot reach a process that
        // got the same id in between.
        let started = all.map { startTime($0) }
        for pid in all { kill(pid, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            // What a survivor started since the SIGTERM goes with it.
            for (pid, t) in zip(all, started) where kill(pid, 0) == 0 && t != nil && startTime(pid) == t {
                for each in tree(of: pid) { kill(each, SIGKILL) }
            }
        }
    }

    /// A process and its descendants (at most 4096, so a fork bomb cannot keep this busy).
    private static func tree(of root: pid_t) -> [pid_t] {
        var all: [pid_t] = [], next = [root]
        while let pid = next.popLast(), all.count < 4096 {
            all.append(pid)
            next += children(of: pid)
        }
        return all
    }

    /// When a process started (seconds and microseconds), nil when it is gone.
    static func startTime(_ pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    private static func children(of pid: pid_t) -> [pid_t] {
        // Asked first how much room the answer needs, with some to spare for processes started meanwhile.
        let need = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), nil, 0)
        guard need > 0 else { return [] }
        var buf = [pid_t](repeating: 0, count: Int(need) / MemoryLayout<pid_t>.size + 32)
        let bytes = buf.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return [] }
        return buf.prefix(Int(bytes) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
    }

    static func json<T: Decodable>(_ args: [String], as type: T.Type, timeout: Double = 120, background: Bool = false) async throws -> T {
        let started = Date()
        let data = try await run(args, timeout: timeout, background: background)
        if let line = CommandTiming.line(args, seconds: Date().timeIntervalSince(started)) { Log.write(line) }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch {
            // The start of the answer in the log says more than "the data couldn't be read".
            let head = String(decoding: data.prefix(300), as: UTF8.self)
            Log.write("deploys \(Tool.loggable(args)): unexpected answer (\(error)); it began: \(head)")
            throw ToolError(message: L("Unexpected answer from deploys \(args.first ?? "") – details in the log.",
                                       "Unerwartete Antwort von deploys \(args.first ?? "") – Details im Log."))
        }
    }

    /// The message of a `{"error": "…", "exit": N}` answer on stdout; nil for anything else.
    static func jsonError(_ data: Data) -> String? {
        guard data.count < 64_000, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let e = o["error"] as? String else { return nil }
        let t = e.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// At most about 300 characters, keeping the end.
    static func shorten(_ text: String, max: Int = 300) -> String {
        // Both ends: the cause often stands first, the summary last.
        text.count <= max ? text : String(text.prefix(max / 3)) + " …" + String(text.suffix(max - max / 3))
    }
}

struct ToolError: LocalizedError {
    let message: String
    /// The command was ended after its time ran out: it may have done its work anyway.
    var timedOut = false
    /// The script's exit code, when it ended by itself with one other than 0.
    var exitCode: Int32? = nil
    /// What it printed on stdout before it failed, unmasked: a command that does several things says there which
    /// ones worked. Data, so that printing the error never prints it.
    var output: Data? = nil
    var errorDescription: String? { message }
}

/// A command that does several things (delete, move to the Trash) exits 1 when one of them fails and still prints
/// its report on stdout: `failed` in it says how many. Without this only "Exit code 1" would be left.
enum PartialReport {
    /// The first JSON object in `out` that reads as `T`; anything else around it (an {"error":…}) is passed over.
    static func first<T: Decodable>(_ type: T.Type, in out: Data) -> T? {
        let bytes = [UInt8](out)
        var depth = 0, start = 0, inString = false, escaped = false
        for (i, b) in bytes.enumerated() {
            if inString {
                if escaped { escaped = false } else if b == UInt8(ascii: "\\") { escaped = true } else if b == UInt8(ascii: "\"") { inString = false }
                continue
            }
            if b == UInt8(ascii: "\"") { inString = depth > 0 }
            else if b == UInt8(ascii: "{") { if depth == 0 { start = i }; depth += 1 }
            else if b == UInt8(ascii: "}") && depth > 0 {
                depth -= 1
                if depth == 0, let report = try? JSONDecoder().decode(T.self, from: Data(bytes[start...i])) { return report }
            }
        }
        return nil
    }

    /// `Tool.run`, decoded; exit 1 with a readable report is an answer too.
    static func run<T: Decodable>(_ type: T.Type, _ args: [String], stdin: String? = nil, timeout: Double) async throws -> T {
        do { return try JSONDecoder().decode(T.self, from: try await Tool.run(args, stdin: stdin, timeout: timeout)) }
        catch let failure as ToolError where failure.exitCode == 1 {
            if let out = failure.output, let report = first(T.self, in: out) { return report }
            throw failure
        }
    }
}

/// Where the app keeps its files. `DEPLOYCENTER_DATA_DIR` moves all of them to one folder; a binary
/// that is no app bundle (the test runner) gets a temporary folder, so a test never writes into
/// the person's journal, caches or log.
enum AppDirs {
    static let override: URL? = {
        if let p = ProcessInfo.processInfo.environment["DEPLOYCENTER_DATA_DIR"], !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        guard Bundle.main.bundleIdentifier == nil else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("dc-data-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }()
    /// Application Support: kept (macOS may empty the Caches folder at any time).
    static var support: URL {
        override?.appendingPathComponent("support", isDirectory: true)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("app.deploycenter.mac", isDirectory: true)
    }
    static var caches: URL {
        override?.appendingPathComponent("caches", isDirectory: true)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("app.deploycenter.mac", isDirectory: true)
    }
    static var log: URL {
        override?.appendingPathComponent("DeployCenter.log")
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DeployCenter.log")
    }
}

/// An uncaught Objective-C exception ends the app; this writes one line about it to the log first.
/// It runs while the app is dying, so it writes straight to the file (the log's queue would never get to run) and masks keys.
enum CrashLog {
    /// The line that goes into the log: name, reason (masked) and the first frames of the call stack.
    static func line(name: String, reason: String?, stack: [String]) -> String {
        let top = stack.prefix(12).joined(separator: "\n")
        return "\(Date().formatted(.iso8601))  CRASH uncaught exception \(name): \(LogTools.maskSecrets(reason ?? "no reason"))\n    "
            + LogTools.maskSecrets(top).replacingOccurrences(of: "\n", with: "\n    ") + "\n"
    }
    /// Appends to the log file, created private if it is not there yet.
    static func writeNow(_ text: String) {
        // The lock the log's own rotation takes, so a crash line cannot fall between its read and its replace.
        // Recursive: the exception may have been raised on a thread that holds it. Not the log's queue, which does not run now.
        Log.fileLock.lock(); defer { Log.fileLock.unlock() }
        let url = Log.url
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(text.utf8)); try? h.close() }
        else {
            // The same guard as Log.append: a data folder named by DEPLOYCENTER_DATA_DIR may not exist yet.
            if AppDirs.override != nil { try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
            FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        }
    }
    /// Once, at launch. Keeps an earlier handler (a framework's) and calls it afterwards.
    static func install() {
        NSSetUncaughtExceptionHandler { e in
            CrashLog.writeNow(CrashLog.line(name: e.name.rawValue, reason: e.reason, stack: e.callStackSymbols))
        }
    }
}

/// Errors go to ~/Library/Logs/DeployCenter.log, so one can be attached to an issue.
/// What the script said and when, with keys and tokens masked: a CLI's error can quote one.
enum Log {
    /// Opens the log file (creating it with a first line, so there is something to open).
    @MainActor static func reveal() {
        if !FileManager.default.fileExists(atPath: url.path) { write("log started") }
        NSWorkspace.shared.open(url)
    }

    static var url: URL { testURL ?? AppDirs.log }
    /// Tests only: a log of their own, so they never write into the person's log. Never set in the app. Behind a lock:
    /// a late line on `queue` read it while a test put it back, and the test run crashed.
    static var testURL: URL? { get { urlLock.withLock { ownURL } } set { urlLock.withLock { ownURL = newValue } } }
    nonisolated(unsafe) private static var ownURL: URL?
    private static let urlLock = NSLock()
    /// Written in order on its own queue, never on the main thread.
    private static let queue = DispatchQueue(label: "app.deploycenter.log", qos: .utility)
    /// A log from an older version may be readable by others; once per run it is made private.
    private static let privateOnce: Void = { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }()
    /// From any thread; the file is readable by this user only. Past 1 MB the older half goes,
    /// cut at a line, so no character is split.
    static func write(_ line: String) {
        // The time of the call; formatting and masking happen on the log's queue, not on the caller's thread.
        let at = Date()
        queue.async {
            // Further lines of a message are indented, so each entry still starts with its time.
            append("\(at.formatted(.iso8601))  \(LogTools.maskSecrets(line).replacingOccurrences(of: "\n", with: "\n    "))\n")
        }
    }
    /// Waits until everything written so far is in the file (tests, before reading it).
    static func flush() { queue.sync {} }
    nonisolated(unsafe) private static var written = 0, sized = false   // only touched on `queue`
    /// Taken by every write to the file and by the crash handler (CrashLog.writeNow).
    static let fileLock = NSRecursiveLock()
    private static func append(_ text: String) {
        fileLock.lock(); defer { fileLock.unlock() }
        _ = privateOnce
        let fm = FileManager.default
        // The throwing calls: the old ones raise an Objective-C exception on a full disk, and the app ends.
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(text.utf8)); try? h.close() }
        else { if AppDirs.override != nil { try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
               fm.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]) }
        // The size is looked at once, then after every 64 KB written: not a stat call per line.
        written += text.utf8.count
        guard !sized || written >= 65_536 else { return }
        sized = true; written = 0
        if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000,
           let data = try? Data(contentsOf: url) {
            var tail = data.suffix(500_000)
            if let nl = tail.firstIndex(of: 10) { tail = tail[(nl + 1)...] }
            try? Data(tail).write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
