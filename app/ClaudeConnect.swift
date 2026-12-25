// Deploy Center — Settings > Claude: connect Claude Desktop and Claude Code to the Deploy Center
// MCP server (integrations/mcp), show Autofix, and one dismissible line in the main window when
// Claude is found but not connected. No network: only local files and the local `claude` CLI.
//
// Paths can be overridden for tests and development (all optional, e.g. `defaults write
// app.deploycenter.mac claudeDesktopConfigPath /tmp/copy.json`, or `--args -claudeCLIPath /x`):
//   claudeDesktopConfigPath  Claude Desktop's claude_desktop_config.json
//   claudeCodeConfigPath     Claude Code's ~/.claude.json (only read)
//   claudeCLIPath            the `claude` CLI
//   claudeNodePath           node, for both
//   claudeMCPServerPath      integrations/mcp/server.mjs

import SwiftUI
import AppKit

// MARK: - Config edits (pure, tested in tests/app-tests.swift)

enum ClaudeConfig {
    static let serverName = "deploy-center"
    static let allowKey = "DEPLOYS_MCP_ALLOW_DEPLOY"

    enum Problem: Error, Equatable { case invalidJSON, notAnObject, serversNotAnObject }

    /// The file as an object. Missing or empty is an empty object; anything that is not a JSON
    /// object (or has a `mcpServers` that is not one) is refused, so nothing gets clobbered.
    static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, !String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { throw Problem.invalidJSON }
        guard let root = obj as? [String: Any] else { throw Problem.notAnObject }
        if let s = root["mcpServers"], !(s is [String: Any]) { throw Problem.serversNotAnObject }
        return root
    }

    /// Sorted keys: the same file gives the same bytes, so a hand-kept config shows real diffs only.
    static func encode(_ root: [String: Any]) throws -> Data {
        var d = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        d.append(0x0A)
        return d
    }

    /// Adds or replaces only `mcpServers[name]`; every other key and entry stays as it was.
    static func merge(_ data: Data?, name: String = serverName, entry: [String: Any]) throws -> Data {
        var root = try parse(data)
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers[name] = keepingExtras(of: servers[name] as? [String: Any], in: entry)
        root["mcpServers"] = servers
        let out = try encode(root)
        _ = try parse(out)   // what is written must read back
        return out
    }

    /// `entry` is what this app wants; what a person added to the old entry by hand (more `env`
    /// variables such as DEPLOYS_CONFIG, more `args`, other keys) stays (IDEEN-11 188). The allow
    /// switch follows `entry` alone: without it in `entry` it goes.
    static func keepingExtras(of old: [String: Any]?, in entry: [String: Any]) -> [String: Any] {
        guard let old else { return entry }
        var out = entry
        if var env = old["env"] as? [String: Any] {
            env.removeValue(forKey: allowKey)
            for (k, v) in (entry["env"] as? [String: Any] ?? [:]) { env[k] = v }
            out["env"] = env
        }
        if let a = old["args"] as? [String], a.count > 1, let mine = entry["args"] as? [String] { out["args"] = mine + a.dropFirst() }
        for (k, v) in old where out[k] == nil { out[k] = v }
        return out
    }

    /// Removes only `mcpServers[name]` (and `mcpServers` when that leaves it empty). nil: it was not there, nothing to write.
    static func unmerge(_ data: Data?, name: String = serverName) throws -> Data? {
        var root = try parse(data)
        guard var servers = root["mcpServers"] as? [String: Any], servers[name] != nil else { return nil }
        servers.removeValue(forKey: name)
        // Ours was the only one: leave no empty object behind (a file without it was valid before).
        root["mcpServers"] = servers.isEmpty ? nil : servers
        let out = try encode(root)
        _ = try parse(out)
        return out
    }

    static func entry(_ data: Data?, name: String = serverName) -> [String: Any]? {
        ((try? parse(data))?["mcpServers"] as? [String: Any])?[name] as? [String: Any]
    }

    static func allowsDeploy(_ entry: [String: Any]?) -> Bool {
        (entry?["env"] as? [String: Any])?[allowKey] as? String == "1"
    }

    /// Claude Desktop starts servers without the shell's PATH: absolute node, server and deploys.
    static func desktopEntry(node: String, server: String, deploys: String, allowDeploy: Bool) -> [String: Any] {
        var env = ["DEPLOYS_BIN": deploys]
        if allowDeploy { env[allowKey] = "1" }
        return ["command": node, "args": [server], "env": env]
    }

    /// `claude mcp add [options] <name> -- <command> [args...]` (code.claude.com/docs/en/mcp).
    /// `--env` takes several values, so a flag sits between it and the name.
    static func codeAddArgs(node: String, server: String, deploys: String, allowDeploy: Bool) -> [String] {
        var a = ["mcp", "add", "-e", "DEPLOYS_BIN=\(deploys)"]
        if allowDeploy { a += ["-e", "\(allowKey)=1"] }
        return a + ["--transport", "stdio", "--scope", "user", serverName, "--", node, server]
    }

    static func codeRemoveArgs() -> [String] { ["mcp", "remove", serverName, "--scope", "user"] }

    /// The add arguments that bring back an entry as it was (node, server, deploys, the switch); nil when it lacks one.
    static func codeAddArgs(restoring e: [String: Any]) -> [String]? {
        guard let node = e["command"] as? String, let server = (e["args"] as? [String])?.first,
              let deploys = (e["env"] as? [String: Any])?["DEPLOYS_BIN"] as? String else { return nil }
        return codeAddArgs(node: node, server: server, deploys: deploys, allowDeploy: allowsDeploy(e))
    }

    /// The entry points into the app (server.mjs, the bundled deploys) by absolute paths; after the
    /// app was moved (Downloads → Applications) one of them is gone and Claude has no tools, silently.
    static func stale(_ e: [String: Any], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        var paths: [String] = []
        if let c = e["command"] as? String { paths.append(c) }
        if let a = (e["args"] as? [String])?.first { paths.append(a) }
        if let d = (e["env"] as? [String: Any])?["DEPLOYS_BIN"] as? String { paths.append(d) }
        return paths.contains { $0.hasPrefix("/") && !exists($0) }
    }

    /// Plugins are installed inside Claude Code; the app only copies these.
    static let pluginCommands = ["/plugin marketplace add " + Updater.repo, "/plugin install deploy-center@deploy-center"]
}

// MARK: - Files: backup, atomic write, same permissions

enum ClaudeFiles {
    static func read(_ path: String) -> Data? { FileManager.default.contents(atPath: path) }

    static func stamp(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    /// The newest `keep` backups of a file stay; older ones go. They hold the tokens of other MCP
    /// servers (their `env`), and each connect or allow click made one more.
    static func pruneBackups(of real: String, keep: Int, maxAge: TimeInterval? = nil, now: Date = Date()) {
        let fm = FileManager.default
        let dir = (real as NSString).deletingLastPathComponent, prefix = (real as NSString).lastPathComponent + ".bak-"
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
        // The stamp sorts by time; "-2" of the same second after the plain one.
        let baks = names.filter { $0.hasPrefix(prefix) }.sorted()
        for name in baks.dropLast(keep) { try? fm.removeItem(atPath: (dir as NSString).appendingPathComponent(name)) }
        guard let maxAge else { return }
        for name in baks.suffix(keep) {
            let p = (dir as NSString).appendingPathComponent(name)
            if let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, now.timeIntervalSince(m) > maxAge { try? fm.removeItem(atPath: p) }
        }
    }

    /// A temp file `.<name>.<uuid>.tmp` of a write that was cut off holds the whole configuration with
    /// other servers' tokens: those older than a minute go (IDEEN-11 210).
    static func removeStaleTemps(of real: String, now: Date = Date()) {
        let fm = FileManager.default
        let dir = (real as NSString).deletingLastPathComponent, prefix = "." + (real as NSString).lastPathComponent + "."
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasPrefix(prefix) && name.hasSuffix(".tmp") {
            let p = (dir as NSString).appendingPathComponent(name)
            if let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, now.timeIntervalSince(m) > 60 { try? fm.removeItem(atPath: p) }
        }
    }

    /// The rename puts a new file in place: the old one's extended attributes and owner are carried over.
    /// An owner that cannot be given back (another user's file) is written into the log.
    static func keepAttributes(from old: String, to new: String) {
        guard let a = try? FileManager.default.attributesOfItem(atPath: old) else { return }
        _ = copyfile(old, new, nil, copyfile_flags_t(COPYFILE_XATTR))
        guard let uid = (a[.ownerAccountID] as? NSNumber)?.uint32Value,
              let gid = (a[.groupOwnerAccountID] as? NSNumber)?.uint32Value else { return }
        if chown(new, uid, gid) != 0 && uid != getuid() {
            Log.write("config write: \((old as NSString).lastPathComponent) belonged to another user; the new file is yours")
        }
    }

    /// The file changed after it was read (Claude Desktop wrote it meanwhile): nothing is written.
    struct Changed: LocalizedError {
        var errorDescription: String? {
            L("Claude changed its config file meanwhile. Nothing was written; try again.", "Claude hat seine Konfigurationsdatei inzwischen geändert. Es wurde nichts geschrieben; nochmal versuchen.")
        }
    }
    /// `write`, but only when the file still has the bytes the new content was built from (nil: it did not exist).
    @discardableResult
    static func writeIfUnchanged(_ data: Data, to path: String, from original: Data?) throws -> String? {
        guard read(path) == original else { throw Changed() }
        return try write(data, to: path, expecting: .some(original))
    }

    /// A new file that is private from its first byte: opened as 600 (never over an existing one), filled,
    /// then given `mode`. A file that could not be filled is removed.
    static func create(_ data: Data, at path: String, mode: Int) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            guard fchmod(fd, mode_t(mode & 0o7777)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(atPath: path)
            throw error
        }
    }

    /// Writes through a temp file in the same folder and a rename, so the file is never half
    /// written. A symlink is followed (the link stays), the mode is kept (600 for a new file), and
    /// an existing file is first copied to `<file>.bak-<time>`. Returns the backup's path.
    @discardableResult
    static func write(_ data: Data, to path: String, expecting: Data?? = nil) throws -> String? {
        let fm = FileManager.default
        let real = (path as NSString).resolvingSymlinksInPath
        let dir = (real as NSString).deletingLastPathComponent
        removeStaleTemps(of: real)
        var mode = 0o600
        var backup: String?
        if fm.fileExists(atPath: real) {
            if let m = (try? fm.attributesOfItem(atPath: real))?[.posixPermissions] as? NSNumber { mode = m.intValue }
            var bak = real + ".bak-" + stamp()
            var n = 1
            while fm.fileExists(atPath: bak) { n += 1; bak = real + ".bak-" + stamp() + "-\(n)" }
            // The backups hold other servers' tokens: created as 600, never wider (a copy would carry the
            // config's mode for a moment), dated now and gone after a week (at the next write).
            guard let old = read(real) else { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: real]) }
            try create(old, at: bak, mode: 0o600)
            backup = bak
            pruneBackups(of: real, keep: 3, maxAge: 7 * 86_400)
        } else {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let tmp = (dir as NSString).appendingPathComponent(".\((real as NSString).lastPathComponent).\(UUID().uuidString).tmp")
        try create(data, at: tmp, mode: mode)
        keepAttributes(from: real, to: tmp)
        // Looked at once more right before the swap: the backup and temp file took a moment.
        if let expected = expecting, read(path) != expected {
            try? fm.removeItem(atPath: tmp)
            throw Changed()
        }
        if rename(tmp, real) != 0 {
            let err = errno
            try? fm.removeItem(atPath: tmp)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }
        return backup
    }
}

// MARK: - Where things are on this Mac

enum ClaudeEnv {
    static let desktopBundleId = "com.anthropic.claudefordesktop"

    static func override(_ key: String) -> String? {
        guard let v = UserDefaults.standard.string(forKey: key), !v.isEmpty else { return nil }
        return (v as NSString).expandingTildeInPath
    }

    static var home: String { NSHomeDirectory() }
    static var desktopConfig: String {
        override("claudeDesktopConfigPath") ?? home + "/Library/Application Support/Claude/claude_desktop_config.json"
    }
    static var codeConfig: String { override("claudeCodeConfigPath") ?? home + "/.claude.json" }
    static var desktopApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: desktopBundleId) }

    static func isExec(_ p: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &dir) && !dir.boolValue && FileManager.default.isExecutableFile(atPath: p)
    }

    /// Apps started from the Dock do not get the shell's PATH: known places first, then a login
    /// shell (3 s at most). Never Claude Desktop's own internal copy of Claude Code.
    static func find(_ name: String, overrideKey: String, candidates: [String]) async -> String? {
        if let o = override(overrideKey) { return isExec(o) ? o : nil }
        if let hit = candidates.first(where: isExec) { return hit }
        // The login shell's PATH the app already read once (Tool.searchPath), before starting another shell.
        if let hit = Tool.searchPath.split(separator: ":").map({ "\($0)/\(name)" })
            .first(where: { isExec($0) && !$0.contains("/Application Support/Claude/") }) { return hit }
        // The login shell's answer is kept while it still runs: asking again costs up to 3 s each time.
        let key = "shellFound." + name
        if let p = UserDefaults.standard.string(forKey: key), isExec(p) { return p }
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { isExec($0) ? $0 : nil } ?? "/bin/zsh"
        let r = await ClaudeRun.run(shell, ["-lc", "command -v \(name)"], timeout: 3)
        let p = r.out.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        guard r.ok && p.hasPrefix("/") && isExec(p) && !p.contains("/Application Support/Claude/") else { return nil }
        UserDefaults.standard.set(p, forKey: key)
        return p
    }

    static func node() async -> String? {
        if let p = await find("node", overrideKey: "claudeNodePath",
                              candidates: ["/opt/homebrew/bin/node", "/usr/local/bin/node", home + "/.volta/bin/node", home + "/.local/bin/node"]) { return p }
        // A version manager the login shell did not show in time (nvm, fnm, asdf, mise): its newest installed node.
        guard override("claudeNodePath") == nil else { return nil }
        return versionedNodes(home: home).first(where: isExec)
    }

    /// The `node` of every version a version manager installed below `home`, newest version first.
    static func versionedNodes(home: String) -> [String] {
        let places = [("/.nvm/versions/node", "bin/node"), ("/.local/share/fnm/node-versions", "installation/bin/node"),
                      ("/Library/Application Support/fnm/node-versions", "installation/bin/node"),
                      ("/.asdf/installs/nodejs", "bin/node"), ("/.local/share/mise/installs/node", "bin/node")]
        var found: [(version: [Int], path: String)] = []
        for (folder, tail) in places {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: home + folder)) ?? [] {
                let version = name.drop { $0 == "v" }.split(separator: ".").map { Int($0) ?? 0 }
                found.append((version, "\(home)\(folder)/\(name)/\(tail)"))
            }
        }
        return found.sorted { $1.version.lexicographicallyPrecedes($0.version) }.map(\.path)
    }

    static func cli() async -> String? {
        await find("claude", overrideKey: "claudeCLIPath",
                   candidates: [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude",
                                "/usr/local/bin/claude", home + "/.npm-global/bin/claude"])
    }

    /// Folders the app may sit in during development: next to it, and up to four levels up, but
    /// only a checkout of this repo (.git and VERSION). A stray integrations/ folder in Downloads
    /// must not end up in Claude's config or be installed as an extension.
    private static var nearBundle: [String] {
        var out: [String] = []
        var dir = (Bundle.main.bundlePath as NSString).deletingLastPathComponent
        let fm = FileManager.default
        for _ in 0..<4 where dir.count > 1 {
            if fm.fileExists(atPath: dir + "/.git"), fm.fileExists(atPath: dir + "/VERSION") { out.append(dir) }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return out
    }

    /// The MCP server: inside the app (build.sh copies it when its packages are installed), else
    /// the repo the app was built from (development).
    static func server() -> (path: String?, problem: String?) {
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {
            return (nil, L("Move Deploy Center to the Applications folder first; macOS runs it from a temporary place.",
                           "Verschiebe Deploy Center zuerst in den Programme-Ordner; macOS startet es von einem temporären Ort."))
        }
        var candidates: [String] = []
        if let o = override("claudeMCPServerPath") { candidates.append(o) }
        if let r = Bundle.main.resourcePath { candidates.append(r + "/mcp/server.mjs") }
        candidates += nearBundle.map { $0 + "/integrations/mcp/server.mjs" }
        guard let server = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return (nil, L("This build has no MCP server (integrations/mcp).", "Dieser Build hat keinen MCP-Server (integrations/mcp)."))
        }
        // The app's copy is one bundled file (`.bundled` beside it); the repo's needs its packages.
        let folder = (server as NSString).deletingLastPathComponent
        guard FileManager.default.fileExists(atPath: folder + "/.bundled") || FileManager.default.fileExists(atPath: folder + "/node_modules/@modelcontextprotocol") else {
            return (nil, L("The MCP server's packages are missing: run npm ci in integrations/mcp.",
                           "Die Pakete des MCP-Servers fehlen: npm ci in integrations/mcp ausführen."))
        }
        return (server, nil)
    }

    /// The one-click Claude Desktop extension, only when a build ships one.
    static func extensionBundle() -> URL? {
        var paths: [String] = []
        if let r = Bundle.main.resourcePath { paths.append(r + "/deploy-center.mcpb") }
        for d in nearBundle { paths += [d + "/integrations/mcp/deploy-center.mcpb", d + "/integrations/claude-desktop/deploy-center.mcpb"] }
        return paths.first(where: { FileManager.default.fileExists(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }
}

enum ClaudeRun {
    /// Runs a program with a plain PATH (plus `pathDirs`), stdout and stderr together.
    static func run(_ exe: String, _ args: [String], pathDirs: [String] = [], timeout: Double = 30) async -> (ok: Bool, out: String) {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (pathDirs + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        // The whole tree ends at the timeout: `claude` runs node, which kept the pipe (and Settings) hanging.
        let r = await Tool.exec(exe, args, env: env, cwd: URL(fileURLWithPath: NSHomeDirectory()), mergeStderr: true, timeout: timeout)
        return (r.status == 0, String(decoding: r.out, as: UTF8.self))
    }
}

// MARK: - State

@MainActor
final class ClaudeLink: ObservableObject {
    enum Status: Equatable { case checking, connected, notConnected, notFound, problem(String) }

    @Published var desktop: Status = .checking
    @Published var desktopAllows = false
    @Published var code: Status = .checking
    @Published var codeAllows = false
    /// Connected, but the entry points to a place the app is no longer in.
    @Published var desktopStale = false
    @Published var codeStale = false
    @Published var cli: String?
    @Published var node: String?
    @Published var server: String?
    @Published var serverProblem: String?
    @Published var autofix: AutofixReport?
    /// Nil until read; false: `autofix status` could not be read.
    @Published var autofixRead: Bool?
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false
    @Published var restartHint = false
    @Published var extensionURL: URL?

    /// The major version of `node`, when it could be read.
    @Published var nodeMajor: Int?
    /// What the MCP server declares (integrations/mcp/package.json, engines.node).
    static let minNode = 22
    var canConnect: Bool { node != nil && server != nil && (nodeMajor ?? Self.minNode) >= Self.minNode }
    var missing: String? {
        if let serverProblem { return serverProblem }
        if node == nil { return L("Node.js \(Self.minNode) or newer is needed (brew install node).", "Node.js \(Self.minNode) oder neuer wird gebraucht (brew install node).") }
        if let m = nodeMajor, m < Self.minNode {
            return L("Node.js \(m) is too old: \(Self.minNode) or newer is needed (brew upgrade node).", "Node.js \(m) ist zu alt: \(Self.minNode) oder neuer wird gebraucht (brew upgrade node).")
        }
        return nil
    }
    /// "v20.11.1" → 20.
    nonisolated static func majorVersion(_ version: String) -> Int? {
        Int(version.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "v" }.split(separator: ".").first ?? "")
    }

    /// Always from the files: Claude Desktop may rewrite its config while it runs.
    func refresh() async {
        let s = ClaudeEnv.server()
        server = s.path; serverProblem = s.problem
        extensionURL = ClaudeEnv.extensionBundle()
        async let n = ClaudeEnv.node()
        async let c = ClaudeEnv.cli()
        node = await n; cli = await c
        if let node { nodeMajor = Self.majorVersion(await ClaudeRun.run(node, ["--version"], timeout: 5).out) } else { nodeMajor = nil }

        let dData = await Task.detached { ClaudeFiles.read(ClaudeEnv.desktopConfig) }.value
        let dFound = ClaudeEnv.desktopApp != nil || dData != nil
        let dEntry = ClaudeConfig.entry(dData)   // parsed once
        if !dFound { desktop = .notFound }
        else if (try? ClaudeConfig.parse(dData)) == nil {
            desktop = .problem(L("Its config file is not valid JSON. Nothing is changed.", "Seine Konfigurationsdatei ist kein gültiges JSON. Es wird nichts geändert."))
        }
        else if let e = dEntry { desktop = .connected; desktopAllows = ClaudeConfig.allowsDeploy(e) }
        else { desktop = .notConnected; desktopAllows = false }
        var stale: [String] = []
        desktopStale = desktop == .connected && dEntry.map { ClaudeConfig.stale($0) } ?? false
        if desktopStale { stale.append("Claude Desktop") }

        let cData = await Task.detached { ClaudeFiles.read(ClaudeEnv.codeConfig) }.value
        let cEntry = ClaudeConfig.entry(cData)   // parsed once
        if let e = cEntry { code = .connected; codeAllows = ClaudeConfig.allowsDeploy(e) }
        else { code = cli == nil ? .notFound : .notConnected; codeAllows = false }
        codeStale = code == .connected && cEntry.map { ClaudeConfig.stale($0) } ?? false
        if codeStale { stale.append("Claude Code") }
        if !stale.isEmpty {
            say(L("Out of date: \(stale.joined(separator: ", ")) points to a place the app is no longer in. Press “Update path”.",
                  "Veraltet: \(stale.joined(separator: ", ")) zeigt auf einen Ort, an dem die App nicht mehr liegt. „Pfad aktualisieren“ drücken."), failed: true)
        }
        // The switch shows what Claude's files say, not a preference that may be older (a reset,
        // or a connection made by the plugin or the CLI).
        if let allows = allowsNow { UserDefaults.standard.set(allows, forKey: "claudeAllowDeploy") }

        autofix = try? await Tool.json(["autofix", "status"], as: AutofixReport.self, timeout: 20)
        autofixRead = autofix != nil
        ClaudeNudge.store(wanted: desktop == .notConnected || code == .notConnected)
    }

    private func say(_ text: String, failed: Bool = false) { message = text; self.failed = failed }

    // Claude Desktop

    func connectDesktop(allowDeploy: Bool) async {
        guard let node, let server else { say(missing ?? "", failed: true); return }
        busy = true; defer { busy = false }
        let path = ClaudeEnv.desktopConfig
        do {
            let entry = ClaudeConfig.desktopEntry(node: node, server: server, deploys: Tool.path, allowDeploy: allowDeploy)
            let old = ClaudeFiles.read(path)
            let out = try ClaudeConfig.merge(old, entry: entry)
            let bak = try ClaudeFiles.writeIfUnchanged(out, to: path, from: old)
            restartHint = true
            say(L("Connected. Restart Claude Desktop to load it.", "Verbunden. Starte Claude Desktop neu, damit es geladen wird.")
                + (bak.map { L(" Backup: ", " Sicherung: ") + ($0 as NSString).lastPathComponent } ?? ""))
        } catch { say(describe(error), failed: true) }
        await refresh()
    }

    func disconnectDesktop() async {
        busy = true; defer { busy = false }
        let path = ClaudeEnv.desktopConfig
        do {
            let old = ClaudeFiles.read(path)
            if let out = try ClaudeConfig.unmerge(old) {
                try ClaudeFiles.writeIfUnchanged(out, to: path, from: old)
                restartHint = true
                say(L("Disconnected. Restart Claude Desktop to apply it.", "Getrennt. Starte Claude Desktop neu, damit es wirkt."))
            }
        } catch { say(describe(error), failed: true) }
        await refresh()
    }

    func installExtension() {
        guard let url = extensionURL else { return }
        if let app = ClaudeEnv.desktopApp {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(url) }
    }

    /// Quits Claude Desktop, waits for it to end (10 s at most) and opens it again.
    func restartDesktop() async {
        guard let app = ClaudeEnv.desktopApp else { return }
        let running = { NSRunningApplication.runningApplications(withBundleIdentifier: ClaudeEnv.desktopBundleId) }
        for r in running() { r.terminate() }
        for _ in 0..<40 where !running().isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
        // Still running (a quit dialog left open, say): the hint stays, nothing is opened twice.
        guard running().isEmpty else {
            say(L("Claude Desktop did not quit. Quit it yourself, then open it again.", "Claude Desktop wurde nicht beendet. Selbst beenden und wieder öffnen."), failed: true)
            return
        }
        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: cfg)
        restartHint = false
    }

    // Claude Code

    func connectCode(allowDeploy: Bool) async {
        guard let cli else { return }
        guard let node, let server else { say(missing ?? "", failed: true); return }
        busy = true; defer { busy = false }
        let dirs = [(node as NSString).deletingLastPathComponent, (cli as NSString).deletingLastPathComponent]
        // The entry as it was, so a failed add does not leave Claude Code without Deploy Center.
        let before = code == .connected ? ClaudeConfig.entry(await Task.detached { ClaudeFiles.read(ClaudeEnv.codeConfig) }.value) : nil
        if code == .connected { _ = await ClaudeRun.run(cli, ClaudeConfig.codeRemoveArgs(), pathDirs: dirs) }
        let r = await ClaudeRun.run(cli, ClaudeConfig.codeAddArgs(node: node, server: server, deploys: Tool.path, allowDeploy: allowDeploy), pathDirs: dirs)
        if r.ok { say(L("Connected. New Claude Code sessions see Deploy Center.", "Verbunden. Neue Claude-Code-Sitzungen sehen Deploy Center.")) }
        else {
            var text = Tool.shorten(r.out.trimmingCharacters(in: .whitespacesAndNewlines))
            if let old = before.flatMap(ClaudeConfig.codeAddArgs(restoring:)), await ClaudeRun.run(cli, old, pathDirs: dirs).ok {
                text += L(" The previous connection was put back.", " Die vorherige Verbindung wurde wiederhergestellt.")
            }
            say(text, failed: true)
        }
        await refresh()
    }

    func disconnectCode() async {
        guard let cli else { say(L("The claude CLI was not found.", "Die claude-CLI wurde nicht gefunden."), failed: true); return }
        busy = true; defer { busy = false }
        let r = await ClaudeRun.run(cli, ClaudeConfig.codeRemoveArgs(), pathDirs: [(cli as NSString).deletingLastPathComponent])
        if r.ok { say(L("Disconnected from Claude Code.", "Von Claude Code getrennt.")) }
        else { say(Tool.shorten(r.out.trimmingCharacters(in: .whitespacesAndNewlines)), failed: true) }
        await refresh()
    }

    /// Whether the "Let Claude deploy" switch must stay on after an attempt to turn it off.
    static func stillAllows(failed: Bool, desktopConnected: Bool, desktopAllows: Bool, codeConnected: Bool, codeAllows: Bool) -> Bool {
        failed || (desktopConnected && desktopAllows) || (codeConnected && codeAllows)
    }

    /// The connections that may deploy, by name.
    var allowedIn: [String] {
        (desktop == .connected && desktopAllows ? ["Claude Desktop"] : []) + (code == .connected && codeAllows ? ["Claude Code"] : [])
    }
    /// What the switch must show: on while any connection may deploy. nil: nothing is connected, the choice stays.
    var allowsNow: Bool? { desktop == .connected || code == .connected ? !allowedIn.isEmpty : nil }

    /// The switch, written into whatever is connected. `failed` then means this attempt only: an older error
    /// (a connect that failed, a stale path) must not keep the switch on, and the second write must not hide the first one's.
    func applyAllowDeploy(_ on: Bool) async {
        message = nil; failed = false
        if desktop == .connected && desktopAllows != on { await connectDesktop(allowDeploy: on) }
        let first = failed ? message : nil
        defer { if let first { say(first, failed: true) } }
        if code == .connected && codeAllows != on {
            if cli != nil { await connectCode(allowDeploy: on) }
            else { say(L("Claude Code was not changed: the claude CLI was not found.", "Claude Code wurde nicht geändert: Die claude-CLI wurde nicht gefunden."), failed: true) }
        }
    }

    private func describe(_ error: Error) -> String {
        switch error as? ClaudeConfig.Problem {
        case .invalidJSON?: return L("The config file is not valid JSON. Nothing was changed.", "Die Konfigurationsdatei ist kein gültiges JSON. Es wurde nichts geändert.")
        case .notAnObject?: return L("The config file is not a JSON object. Nothing was changed.", "Die Konfigurationsdatei ist kein JSON-Objekt. Es wurde nichts geändert.")
        case .serversNotAnObject?: return L("\"mcpServers\" in the config file is not an object. Nothing was changed.", "\"mcpServers\" in der Konfigurationsdatei ist kein Objekt. Es wurde nichts geändert.")
        case nil: return error.localizedDescription
        }
    }
}

// MARK: - Settings > Claude

struct ClaudeSettings: View {
    @AppStorage(ClaudeNudge.dismissedKey) private var nudgeDismissed = false
    /// Scrolls the Settings form to the Autofix section.
    var showAutofix: () -> Void = {}
    @StateObject private var link = ClaudeLink()
    @AppStorage("claudeAllowDeploy") private var allowDeploy = false
    @State private var askAllow = false
    @State private var askRestart = false

    var body: some View {
        Section {
            Text(L("Lets Claude see what is waiting to go live and read release notes and build logs. Read only, unless you turn on deploying below.",
                   "Damit sieht Claude, was auf den Livegang wartet, und liest Release Notes und Build-Logs. Nur lesend, außer du schaltest unten das Deployen ein."))
                .font(.caption).foregroundStyle(.secondary)
            Link(L("Which tools Claude gets", "Welche Werkzeuge Claude bekommt"),
                 destination: URL(string: ErrorHelp.base.replacingOccurrences(of: "/docs/", with: "/integrations/mcp/") + (isGerman ? "README.de.md" : "README.md"))!)
                .font(.caption)

            desktopRow
            codeRow
            autofixRow
            ClaudeProbeButton()

            Toggle(L("Let Claude deploy (asks you first)", "Claude deployen lassen (fragt vorher)"), isOn: Binding(
                get: { allowDeploy },
                set: { on in
                    if on { askAllow = true; return }
                    // Off: the switch follows the configuration, not the click. If writing it failed (invalid JSON,
                    // CLI missing) `DEPLOYS_MCP_ALLOW_DEPLOY=1` is still there and the switch must still say so.
                    Task {
                        await link.applyAllowDeploy(false)
                        allowDeploy = ClaudeLink.stillAllows(failed: link.failed, desktopConnected: link.desktop == .connected, desktopAllows: link.desktopAllows,
                                                             codeConnected: link.code == .connected, codeAllows: link.codeAllows)
                    }
                }))
                .disabled(link.busy)
            if allowDeploy {
                Label(L("Claude can start a production deploy or a rollback of one project. It asks you before each one; a deploy uses build minutes and changes what is live.",
                        "Claude kann ein Produktions-Deploy oder einen Rollback eines Projekts starten. Es fragt vor jedem; ein Deploy kostet Build-Minuten und ändert, was live ist."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Color.warningText)
                McpWriteLevelPicker()
                if !link.allowedIn.isEmpty {
                    Text(L("Allowed now in: \(link.allowedIn.joined(separator: ", "))", "Gerade erlaubt in: \(link.allowedIn.joined(separator: ", "))"))
                        .font(.caption).foregroundStyle(Color.warningText)
                }
            }

            ClaudeBackupButton { await link.refresh() }
            if let m = link.message {
                if link.failed { ErrorText(m) }
                else { Text(m).font(.caption).textSelection(.enabled).foregroundStyle(.secondary) }
            }
            // "Don't show again" on the hint in the window can be undone here.
            if nudgeDismissed {
                Button(L("Show the Claude hint in the window again", "Claude-Hinweis im Fenster wieder zeigen")) { nudgeDismissed = false }
                    .buttonStyle(.link).font(.caption)
            }
        } header: {
            HStack {
                Text("Claude")
                if link.busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
        }
        .task { await link.refresh() }
        .alert(L("Let Claude deploy?", "Claude deployen lassen?"), isPresented: $askAllow) {
            Button(L("Allow", "Erlauben"), role: .destructive) {
                // Production rights for Claude: the owner check like every other step of this kind (IDEEN-11 208),
                // and the switch then shows what was written: on while either of the two allows.
                Task {
                    guard await OwnerCheck.confirm(L("let Claude deploy", "Claude deployen lassen")) else { return }
                    allowDeploy = true
                    await link.applyAllowDeploy(true)
                    allowDeploy = link.allowsNow ?? !link.failed
                }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Claude Desktop and Claude Code get two more tools: deploy one project and roll one back. Claude asks you before it uses them. Auto-deploy stays off.",
                   "Claude Desktop und Claude Code bekommen zwei Werkzeuge mehr: ein Projekt deployen und eines zurückrollen. Claude fragt dich, bevor es sie nutzt. Auto-Deploy bleibt aus."))
        }
        .alert(L("Restart Claude Desktop?", "Claude Desktop neu starten?"), isPresented: $askRestart) {
            Button(L("Restart", "Neu starten")) { Task { await link.restartDesktop() } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Claude quits and opens again. Answers in progress and Claude Code sessions running in the Claude app are interrupted.",
                   "Claude wird beendet und neu geöffnet. Laufende Antworten und Claude-Code-Sitzungen in der Claude-App werden unterbrochen."))
        }
    }

    private func status(_ s: ClaudeLink.Status) -> some View {
        let (text, color): (String, Color) = {
            switch s {
            case .checking: return (L("checking …", "wird geprüft …"), .secondary)
            case .connected: return (L("connected", "verbunden"), Color.successText)
            case .notConnected: return (L("not connected", "nicht verbunden"), .secondary)
            case .notFound: return (L("not found", "nicht gefunden"), .secondary)
            case .problem: return (L("problem", "Problem"), Color.warningText)
            }
        }()
        return HStack(spacing: 4) {
            Image(systemName: s == .connected ? "checkmark.circle.fill" : (s == .notFound || s == .checking ? "circle.dashed" : "circle")).accessibilityHidden(true)
            Text(text)
        }
        .font(.caption).foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var desktopRow: some View {
        LabeledContent {
            HStack {
                status(link.desktop)
                switch link.desktop {
                case .connected:
                    if link.desktopStale {
                        // The same allow state as before, only the paths are new.
                        Button(L("Update path", "Pfad aktualisieren")) { Task { await link.connectDesktop(allowDeploy: link.desktopAllows) } }
                            .disabled(link.busy || !link.canConnect)
                    }
                    Button(L("Disconnect", "Trennen")) { Task { await link.disconnectDesktop() } }.disabled(link.busy)
                case .notConnected:
                    Button(L("Connect", "Verbinden")) { Task { await link.connectDesktop(allowDeploy: allowDeploy) } }
                        .disabled(link.busy || !link.canConnect)
                case .problem:
                    Button(L("Show the file", "Datei zeigen")) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: ClaudeEnv.desktopConfig)])
                    }
                default: EmptyView()
                }
            }
        } label: {
            Text("Claude Desktop")
            if case .problem(let p) = link.desktop { Text(p) }
            else if link.desktop == .notConnected, let m = link.missing { Text(m) }
        }
        if link.restartHint && ClaudeEnv.desktopApp != nil {
            HStack {
                Text(L("Claude Desktop loads it after a restart.", "Claude Desktop lädt es nach einem Neustart."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Restart Claude …", "Claude neu starten …")) { askRestart = true }
            }
        }
        if link.extensionURL != nil && link.desktop == .notConnected {
            HStack {
                Text(L("Or install it as a Claude Desktop extension.", "Oder als Erweiterung in Claude Desktop installieren."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Install extension", "Erweiterung installieren")) { link.installExtension() }
            }
        }
    }

    @ViewBuilder private var codeRow: some View {
        LabeledContent {
            HStack {
                status(link.code)
                switch link.code {
                case .connected:
                    if link.codeStale {
                        Button(L("Update path", "Pfad aktualisieren")) { Task { await link.connectCode(allowDeploy: link.codeAllows) } }
                            .disabled(link.busy || link.cli == nil || !link.canConnect)
                    }
                    Button(L("Disconnect", "Trennen")) { Task { await link.disconnectCode() } }.disabled(link.busy || link.cli == nil)
                case .notConnected:
                    Button(L("Connect", "Verbinden")) { Task { await link.connectCode(allowDeploy: allowDeploy) } }
                        .disabled(link.busy || !link.canConnect)
                default: EmptyView()
                }
            }
        } label: {
            Text("Claude Code")
            if link.code == .notFound { Text(L("The claude CLI was not found.", "Die claude-CLI wurde nicht gefunden.")) }
            else if link.code == .notConnected, let m = link.missing { Text(m) }
        }
        if link.code != .notFound && link.code != .checking {
            HStack {
                Text(L("Plugin (skill and commands): paste both into Claude Code.", "Plugin (Skill und Befehle): beides in Claude Code einfügen."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                CopyButton(title: L("Copy commands", "Befehle kopieren")) { ClaudeConfig.pluginCommands.joined(separator: "\n") }
            }
        }
    }

    @ViewBuilder private var autofixRow: some View {
        let a = link.autofix
        let ready = a?.routine != nil && a?.token == true
        LabeledContent {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: ready ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                    Text(ready ? (a?.scheduled == true ? L("on", "an") : L("set up, not scheduled", "eingerichtet, nicht geplant"))
                         : link.autofixRead == nil ? L("checking …", "wird geprüft …")
                         : link.autofixRead == false ? L("not readable", "nicht lesbar") : L("not set up", "nicht eingerichtet"))
                }
                .font(.caption).foregroundStyle(ready ? Color.successText : .secondary)
                Button(ready ? L("Show", "Zeigen") : L("Set up …", "Einrichten …"), action: showAutofix)
            }
        } label: {
            Text(L("Autofix (Claude routine)", "Autofix (Claude-Routine)"))
            Text(L("A failed build goes to Claude, which opens a fix PR.", "Ein fehlgeschlagener Build geht an Claude, das einen Fix-PR öffnet."))
        }
    }
}

// MARK: - The one line in the main window

enum ClaudeNudge {
    static let wantedKey = "claudeNudgeWanted"
    static let dismissedKey = "claudeNudgeDismissed"

    /// What connecting gives, in one line: said before the person is asked to click.
    static var message: String {
        L("Claude is on this Mac. Connect it and Claude can read what's waiting, the release notes and build logs (read only).",
          "Claude ist auf diesem Mac. Verbinde es, dann kann Claude lesen, was wartet, dazu Release Notes und Build-Logs (nur lesend).")
    }
    /// Shown while Claude is found and not connected, and only until the X was clicked: never again after that.
    static func visible(wanted: Bool, dismissed: Bool) -> Bool { wanted && !dismissed }

    static func store(wanted: Bool) {
        if UserDefaults.standard.bool(forKey: wantedKey) != wanted { UserDefaults.standard.set(wanted, forKey: wantedKey) }
    }

    /// Once per run, off the main thread: Claude found but not connected? The window calls this
    /// each time it is built; a login shell (up to 3 s) once is enough.
    private static let ran = OnceFlag()
    final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        /// True the first time only.
        func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
    static func refresh() async {
        if UserDefaults.standard.bool(forKey: dismissedKey) { return }
        guard ran.first() else { return }
        let desktopData = await Task.detached { ClaudeFiles.read(ClaudeEnv.desktopConfig) }.value
        let codeData = await Task.detached { ClaudeFiles.read(ClaudeEnv.codeConfig) }.value
        // The CLI is looked for (a login shell) only when Claude Code is not connected yet.
        let cli = ClaudeConfig.entry(codeData) == nil ? (await ClaudeEnv.cli()) != nil : false
        let want = wanted(desktopInstalled: ClaudeEnv.desktopApp != nil, desktopData: desktopData, codeData: codeData, cliFound: cli)
        await MainActor.run { store(wanted: want) }
    }
    /// Whether to offer the connection: Claude Desktop is installed with a config that can be read
    /// and has no Deploy Center entry, or the Claude Code CLI is there and not connected.
    /// A config that cannot be read is never offered for writing.
    static func wanted(desktopInstalled: Bool, desktopData: Data?, codeData: Data?, cliFound: Bool) -> Bool {
        let desktop = desktopInstalled && (try? ClaudeConfig.parse(desktopData)) != nil && ClaudeConfig.entry(desktopData) == nil
        let code = cliFound && ClaudeConfig.entry(codeData) == nil
        return desktop || code
    }
}

struct ClaudeNudgeLine: View {
    @AppStorage(ClaudeNudge.dismissedKey) private var dismissed = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack {
            Image(systemName: "sparkles").foregroundStyle(.purple).accessibilityHidden(true)
            Text(ClaudeNudge.message)
                .font(.callout)
            // Straight to the Claude tab, not to whichever tab was open last.
            Button(L("Connect …", "Verbinden …")) { SettingsNav.prepare(.claude); openSettings() }.buttonStyle(.link)
            Spacer()
            Button { dismissed = true } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                .help(L("Don't show again", "Nicht mehr zeigen")).accessibilityLabel(L("Don't show again", "Nicht mehr zeigen"))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}
