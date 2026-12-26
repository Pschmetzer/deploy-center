// Deploy Center — What the script answers, and one project as the window keeps it.

import SwiftUI
import AppKit
import UserNotifications

// MARK: - Data

enum Platform: String, CaseIterable, Identifiable {
    case vercel = "Vercel", render = "Render"
    var id: String { rawValue }
    var cli: String { rawValue.lowercased() }
}

struct Doctor: Decodable {
    let jq: Bool; let vercelCli: Bool; let vercelApi: Bool; let vercelLoggedIn: Bool; let githubCli: Bool; let githubLoggedIn: Bool?; let renderKey: Bool
    /// Observer mode (DEPLOYS_READONLY or ~/.config/deploys/readonly): the script refuses every deploy.
    let readonly: Bool
    /// perl masks secrets before `ai`/`autofix` send a log; curl does every API call. Nil: an older
    /// script that does not say (not "missing").
    let perl: Bool?; let curl: Bool?
    /// Without npm the Vercel CLI cannot be installed. Nil: an older script that does not say.
    let npm: Bool?
    /// The providers whose key or login works ("providers":{"netlify":{"keyOk":true}}; newer scripts).
    let keysOk: Set<String>
    /// A field the script does not send (older or newer script) counts as "no", instead of the
    /// whole answer failing and the app showing nothing.
    /// Scheduled jobs whose PATH no longer finds a tool ("autofix:gh"); newer scripts only.
    let jobsMissing: [String]
    /// GitLab's way in (glab, or a token that works): without gh, GitLab repos are still read.
    let gitlabCli: Bool; let gitlabLoggedIn: Bool
    /// The flags of a provider, under "providers":{"vercel":{…}} in newer scripts.
    private struct Flags: Decodable {
        let values: [String: Bool]
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            var v: [String: Bool] = [:]
            for k in c.allKeys { if let b = (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? nil { v[k.stringValue] = b } }
            values = v
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A provider's own field is read under "providers":{"<p>":{…}} (newer scripts send it there and,
        // for now, at the top too); at the top for older scripts.
        let nested = ((try? c.decodeIfPresent([String: Flags].self, forKey: .providers)) ?? nil) ?? [:]
        func flag(_ k: CodingKeys, of provider: String? = nil) -> Bool {
            if let provider, let v = nested[provider]?.values[k.stringValue] { return v }
            return ((try? c.decodeIfPresent(Bool.self, forKey: k)) ?? nil) ?? nested.sorted { $0.key < $1.key }.lazy.compactMap { $0.value.values[k.stringValue] }.first ?? false
        }
        jobsMissing = ((try? c.decodeIfPresent([String].self, forKey: .jobsMissing)) ?? nil) ?? []
        keysOk = Set(nested.filter { $0.value.values["keyOk"] == true }.keys)
        jq = flag(.jq)
        vercelCli = flag(.vercelCli, of: "vercel"); vercelApi = flag(.vercelApi, of: "vercel"); vercelLoggedIn = flag(.vercelLoggedIn, of: "vercel")
        gitlabCli = flag(.gitlabCli); gitlabLoggedIn = flag(.gitlabLoggedIn)
        githubCli = flag(.githubCli); renderKey = flag(.renderKey, of: "render"); readonly = flag(.readonly)
        githubLoggedIn = (try? c.decodeIfPresent(Bool.self, forKey: .githubLoggedIn)) ?? nil
        perl = (try? c.decodeIfPresent(Bool.self, forKey: .perl)) ?? nil
        curl = (try? c.decodeIfPresent(Bool.self, forKey: .curl)) ?? nil
        npm = (try? c.decodeIfPresent(Bool.self, forKey: .npm)) ?? nil
    }
    /// Tools the script needs that this Mac lacks (only what the script reported as missing).
    var missingTools: [String] { [perl == false ? "perl" : nil, curl == false ? "curl" : nil].compactMap { $0 } }
    private enum CodingKeys: String, CodingKey { case jq, vercelCli, vercelApi, vercelLoggedIn, githubCli, githubLoggedIn, gitlabCli, gitlabLoggedIn, renderKey, readonly, perl, curl, npm, jobsMissing, providers }
}

/// How many rows of the last answer per label were dropped by `decodeLossy` (read once by the Store, shown as a notice).
enum DecodeStats {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var counts: [String: Int] = [:]
    static func set(_ label: String, _ n: Int) { lock.lock(); counts[label] = n; lock.unlock() }
    static func take(_ label: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[label] ?? 0 }
}

/// What the script prints instead of a list when a command fails with `--json`.
struct ScriptFailure: Decodable { let error: String }
/// A list where a broken element is skipped and named, not the reason the whole list is gone.
/// With `maxBadShare`, a list where more than that share broke is an error, not a short list:
/// a changed format must not be taken (and cached) as "most projects are gone".
func decodeLossy<T: Decodable>(_ type: T.Type, from data: Data, label: String, maxBadShare: Double = 1) throws -> [T] {
    let all: [Lossy<T>]
    do { all = try JSONDecoder().decode([Lossy<T>].self, from: data) }
    catch {
        // `{"error": "…"}` instead of a list: the script's own words, not "the data couldn't be read".
        if let f = try? JSONDecoder().decode(ScriptFailure.self, from: data), !f.error.isEmpty { throw ToolError(message: Tool.shorten(f.error)) }
        Log.write("\(label): not a list (\(error)); it began: \(String(decoding: data.prefix(300), as: UTF8.self))")
        throw ToolError(message: L("Unexpected answer from \(label) – details in the log.", "Unerwartete Antwort von \(label) – Details im Log."))
    }
    let bad = all.enumerated().filter { $0.element.value == nil }
    DecodeStats.set(label, bad.count)
    if let first = bad.first {
        Log.write("\(label): skipped \(bad.count) of \(all.count) entries; first at \(first.offset): \(first.element.error ?? "")")
        if all.count >= 3, Double(bad.count) / Double(all.count) > maxBadShare {
            throw ToolError(message: L("Unexpected answer: \(bad.count) of \(all.count) entries unreadable – details in the log.",
                                       "Unerwartete Antwort: \(bad.count) von \(all.count) Einträgen unlesbar – Details im Log."))
        }
    }
    return all.compactMap(\.value)
}

/// A Vercel Rolling Release (the script's `rollout`): only this share of the visitors gets the new deploy.
struct Rollout: Decodable, Equatable {
    let percent: Int; let stage: Int?; let stages: Int?; let paused: Bool?
    /// "Rollout 10 %, stage 1/3".
    var text: String {
        var s = "Rollout \(percent) %"
        if let a = stage, let n = stages, n > 0 { s += L(", stage \(a)/\(n)", ", Stufe \(a)/\(n)") }
        if paused == true { s += L(", paused", ", angehalten") }
        return s
    }
}

struct VercelProject: Decodable {
    let name: String; let auto: Bool; let repo: String?; let ref: String?; let deployable: Bool
    let domain: String?; let lastAt: Double?; let lastState: String?; let headAt: Double?; let headMsg: String?
    let lastSha: String?; let headSha: String?
    let changed: Bool?; let pendingCommits: Int?; let pendingPRs: Int?; let openPRs: Int?; let pendingList: [ShippedPR]?; let pendingAuthors: [String]?
    let building: Bool?; let pendingPartial: Bool?; let oldestPendingAt: Double?; let rewritten: Bool?
    let openDrafts: Int?; let openBots: Int?
    let lastMsg: String?
    /// Who started the live deploy (Vercel user or the commit's author) and how (git, cli, hook); nil where the host does not say.
    let lastBy: String?; let lastSource: String?
    let risk: Risk?
    /// The newest attempt (any outcome); `lastState` is what production serves.
    let latestState: String?; let latestId: String?; let latestSha: String?
    /// Newer scripts: open PRs capped at 100, GitHub's budget nearly spent, the newest builds not read.
    let openPRsPartial: Bool?; let budgetLow: Bool?; let partial: Bool?
    /// A provider's note that part of the entry could not be read (Amplify: the domains).
    let fetchWarn: String?
    let nothingNewer: Bool?; let rollout: Rollout?
    /// Deploy hooks: the branch head when the hook fired, not a commit seen live; `phase` says
    /// "queued" for a while after a trigger.
    let triggeredSha: String?; let phase: String?
    /// The id of a finished production build that does not serve yet.
    let staged: String?
    /// "failed" or "pending" when Vercel's Deployment Checks hold that build back.
    let stagedChecks: String?
    let paused: Bool?
    /// Why the branch state is not known (`Lax.unknownWhy`).
    let unknownWhy: String?
    /// The folder of the repo the project builds from ("apps/web"); nil for the whole repo.
    let rootDir: String?
    /// Tolerant: only the name (and id) is a must; a field an older or newer script leaves out or sends as text is unknown, not a lost row.
    init(from d: Decoder) throws {
        let l = Lax(d)
        rootDir = l.str("rootDir")
        guard let name = l.str("name"), !name.isEmpty else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "VercelProject without name")) }
        staged = l.str("staged")
        stagedChecks = l.str("stagedChecks")
        paused = l.bool("paused")
        self.name = name
        auto = l.bool("auto") ?? false
        repo = l.str("repo")
        ref = l.str("ref")
        deployable = l.bool("deployable") ?? true
        domain = l.str("domain")
        lastAt = l.num("lastAt")
        lastState = l.str("lastState")
        headAt = l.num("headAt")
        headMsg = l.str("headMsg")
        lastSha = l.str("lastSha")
        headSha = l.str("headSha")
        unknownWhy = l.unknownWhy(repo: l.str("repo"), head: l.str("headSha") != nil || l.num("headAt") != nil)
        changed = l.bool("changed")
        pendingCommits = Item.int(l.num("pendingCommits"))
        pendingPRs = Item.int(l.num("pendingPRs")); pendingList = l.obj("pendingList"); pendingAuthors = l.obj("pendingAuthors")
        openPRs = Item.int(l.num("openPRs"))
        building = l.bool("building")
        pendingPartial = l.bool("pendingPartial")
        oldestPendingAt = l.num("oldestPendingAt")
        rewritten = l.bool("rewritten")
        openDrafts = Item.int(l.num("openDrafts"))
        openBots = Item.int(l.num("openBots"))
        lastMsg = l.str("lastMsg")
        lastBy = l.str("lastBy"); lastSource = l.str("lastSource")
        risk = l.obj("risk")
        latestState = l.str("latestState")
        latestId = l.str("latestId")
        latestSha = l.str("latestSha")
        openPRsPartial = l.bool("openPRsPartial")
        budgetLow = l.bool("budgetLow")
        partial = l.bool("partial")
        fetchWarn = l.str("fetchWarn")
        nothingNewer = l.bool("nothingNewer"); rollout = l.obj("rollout")
        triggeredSha = l.str("triggeredSha")
        phase = l.str("phase")
    }
}
struct RenderService: Decodable {
    let id: String; let name: String; let type: String; let paused: Bool; let auto: Bool; let deployable: Bool
    let url: String?; let domain: String?; let repo: String?; let ref: String?
    let lastAt: Double?; let lastState: String?; let headAt: Double?; let headMsg: String?
    let lastSha: String?; let headSha: String?
    let changed: Bool?; let pendingCommits: Int?; let pendingPRs: Int?; let openPRs: Int?; let pendingList: [ShippedPR]?; let pendingAuthors: [String]?
    let building: Bool?; let pendingPartial: Bool?; let oldestPendingAt: Double?; let rewritten: Bool?
    let openDrafts: Int?; let openBots: Int?
    let lastMsg: String?
    let risk: Risk?
    let latestId: String?; let latestSha: String?
    let openPRsPartial: Bool?; let budgetLow: Bool?; let partial: Bool?
    let fetchWarn: String?
    let nothingNewer: Bool?; let rollout: Rollout?
    let triggeredSha: String?; let phase: String?
    /// Why a deploy that built failed at start ("oom (exit 134)", "crash (exit 1)", "health-check …"); Render only.
    let failReason: String?
    let unknownWhy: String?
    /// The folder of the repo the service builds from; nil for the whole repo.
    let rootDir: String?
    /// Tolerant: only the name (and id) is a must; a field an older or newer script leaves out or sends as text is unknown, not a lost row.
    init(from d: Decoder) throws {
        let l = Lax(d)
        rootDir = l.str("rootDir")
        guard let id = l.str("id"), !id.isEmpty else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "RenderService without id")) }
        self.id = id
        guard let name = l.str("name"), !name.isEmpty else { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "RenderService without name")) }
        self.name = name
        type = l.str("type") ?? ""
        paused = l.bool("paused") ?? false
        auto = l.bool("auto") ?? false
        deployable = l.bool("deployable") ?? true
        url = l.str("url")
        domain = l.str("domain")
        repo = l.str("repo")
        ref = l.str("ref")
        lastAt = l.num("lastAt")
        lastState = l.str("lastState"); failReason = l.str("failReason")
        headAt = l.num("headAt")
        headMsg = l.str("headMsg")
        lastSha = l.str("lastSha")
        headSha = l.str("headSha")
        unknownWhy = l.unknownWhy(repo: l.str("repo"), head: l.str("headSha") != nil || l.num("headAt") != nil)
        changed = l.bool("changed")
        pendingCommits = Item.int(l.num("pendingCommits"))
        pendingPRs = Item.int(l.num("pendingPRs")); pendingList = l.obj("pendingList"); pendingAuthors = l.obj("pendingAuthors")
        openPRs = Item.int(l.num("openPRs"))
        building = l.bool("building")
        pendingPartial = l.bool("pendingPartial")
        oldestPendingAt = l.num("oldestPendingAt")
        rewritten = l.bool("rewritten")
        openDrafts = Item.int(l.num("openDrafts"))
        openBots = Item.int(l.num("openBots"))
        lastMsg = l.str("lastMsg")
        risk = l.obj("risk")
        latestId = l.str("latestId")
        latestSha = l.str("latestSha")
        openPRsPartial = l.bool("openPRsPartial")
        budgetLow = l.bool("budgetLow")
        partial = l.bool("partial")
        fetchWarn = l.str("fetchWarn")
        nothingNewer = l.bool("nothingNewer"); rollout = l.obj("rollout")
        triggeredSha = l.str("triggeredSha")
        phase = l.str("phase")
    }
}
/// What every platform's list says of a project the same way; the row is built once from it,
/// so a new column is added here and in the two field lists only.
protocol ProjectRow {
    var name: String { get }; var auto: Bool { get }; var deployable: Bool { get }
    var repo: String? { get }; var ref: String? { get }; var domain: String? { get }
    var lastAt: Double? { get }; var lastState: String? { get }; var headAt: Double? { get }; var headMsg: String? { get }
    var lastSha: String? { get }; var headSha: String? { get }
    var changed: Bool? { get }; var pendingCommits: Int? { get }; var pendingPRs: Int? { get }; var openPRs: Int? { get }; var pendingList: [ShippedPR]? { get }; var pendingAuthors: [String]? { get }
    var building: Bool? { get }; var pendingPartial: Bool? { get }; var oldestPendingAt: Double? { get }; var rewritten: Bool? { get }
    var openDrafts: Int? { get }; var openBots: Int? { get }; var lastMsg: String? { get }; var risk: Risk? { get }
    var lastBy: String? { get }; var lastSource: String? { get }
    var latestId: String? { get }; var latestSha: String? { get }
    var openPRsPartial: Bool? { get }; var budgetLow: Bool? { get }; var partial: Bool? { get }
    var fetchWarn: String? { get }
    var nothingNewer: Bool? { get }; var rollout: Rollout? { get }
    var unknownWhy: String? { get }
    var triggeredSha: String? { get }; var phase: String? { get }
}
extension VercelProject: ProjectRow {}
extension RenderService: ProjectRow {}
extension ProjectRow {
    var lastBy: String? { nil }
    var lastSource: String? { nil }
    /// The row; what differs per platform comes in as arguments.
    func item(id: String, platform: Platform, detail: String, note: String?, link: String?, latestState: String?) -> Item {
        Item(id: id, name: name, detail: detail, platform: platform, deployable: deployable, nothingNewer: nothingNewer ?? false, rollout: rollout, auto: auto, note: note, link: link,
             domain: domain, lastAt: date(lastAt), lastState: phase?.lowercased() == "queued" && triggeredSha != nil ? "queued" : lastState,
             headAt: date(headAt), headMsg: headMsg, lastSha: lastSha, headSha: headSha,
             repo: repo, ref: ref, changed: changed, pendingCommits: pendingCommits,
             pendingPRs: pendingPRs, pendingList: pendingList, pendingAuthors: pendingAuthors, openPRs: openPRs, lastMsg: lastMsg, lastBy: lastBy, lastSource: lastSource, openDrafts: openDrafts, openBots: openBots,
             building: building ?? false, pendingPartial: pendingPartial ?? false,
             oldestPendingAt: date(oldestPendingAt), rewritten: rewritten ?? false, risk: risk,
             latestState: latestState, latestId: latestId, latestSha: latestSha,
             openPRsPartial: openPRsPartial ?? false, budgetLow: budgetLow ?? false, partial: partial ?? false,
             fetchWarn: fetchWarn.flatMap { $0.isEmpty ? nil : $0 },
             triggered: triggeredSha.map { !$0.isEmpty } ?? false, unknownWhy: unknownWhy)
    }
}

struct Costs: Decodable {
    struct Day: Decodable, Identifiable { let day: String; let total: Double; let build: Double; var id: String { day } }
    struct Project: Decodable { let name: String; let build: Double; let builds: Int? }
    let days: [Day]; let projects: [Project]; let offDay: String?; let buildsComplete: Bool?
    /// Days whose charges could not be read: left out of `days`, not $0.
    var missingDays: Int? = nil
    /// Not one day could be read: nothing to show, a failed read and not $0.00.
    var unread: Bool { days.isEmpty && (missingDays ?? 0) > 0 }
    /// The cost per day before auto-deploy went off, kept on this Mac (see `Store.loadExtras`):
    /// two weeks after `offDay` the window of `costs 14` no longer holds a day before it.
    struct Baseline: Codable, Equatable { let offDay: String; let perDay: Double; let days: Int }
    var baseline: Baseline? = nil
    /// One service of one project far above its usual day (`spikes` of `deploys costs`): a warning only.
    struct Spike: Decodable, Identifiable {
        let day: String; let service: String; let project: String?; let cost: Double; let usual: Double
        var id: String { day + service + (project ?? "") }
    }
    var spikes: [Spike]? = nil
    private enum CodingKeys: String, CodingKey { case days, projects, offDay, buildsComplete, spikes, missingDays }

    /// What one build of a project cost on average, only when every build of the week was counted.
    func perBuild(_ name: String) -> Double? {
        guard buildsComplete == true, let p = projects.first(where: { $0.name == name }), let n = p.builds, n > 0 else { return nil }
        return p.build / Double(n)
    }
}
struct Trigger: Decodable, Identifiable {
    let kind: String; let `where`: String; let detail: String
    /// Ignored ids are kept one per line, so a line break in the detail must not split one.
    var id: String { (kind + `where` + detail).components(separatedBy: .newlines).joined(separator: " ") }
}
/// One repo in detail, read when the details are opened (`deploys details`).
struct Details: Decodable {
    struct Commit: Decodable, Identifiable {
        let sha: String; let full: String?; let url: String?; let msg: String; let author: String?; let bot: Bool?; let at: Double; let pr: Int?
        var coAuthors: [CoAuthor]? = nil
        struct CoAuthor: Decodable { let name: String; let email: String? }
        var id: String { sha }
        /// A coding agent shipped this commit: a Co-Authored-By trailer names one.
        var byAgent: Bool {
            (coAuthors ?? []).contains { a in
                let t = (a.name + " " + (a.email ?? "")).lowercased()
                return ["claude", "copilot", "codex", "cursor", "aider", "devin", "gemini", "anthropic.com"].contains { t.contains($0) }
            }
        }
    }
    struct Checks: Decodable { let total: Int; let failed: Int; let running: Int }
    struct OpenPR: Decodable, Identifiable {
        let number: Int; let title: String; let author: String?; let bot: Bool?; let draft: Bool; let updatedAt: String; let url: String; let ci: String
        /// GitHub's review says approved; nil from a script or host that does not tell.
        var approved: Bool? = nil
        /// Green, approved and no draft: worth merging before the deploy.
        var mergeReady: Bool { !draft && ci == "passed" && approved == true }
        var id: Int { number }
    }
    let commits: [Commit]; let files: Int; let additions: Int; let deletions: Int; let risky: [String]
    let onlyBots: Bool; let compareUrl: String?; let checks: Checks?; let open: [OpenPR]
    /// Why the commits or the open pull requests could not be read: their empty list is then "not read", never "none".
    var compareError: String? = nil
    var openError: String? = nil
    /// Every waiting file is Markdown or under docs/ (`onlyDocs` of the script); nil from a script that does not tell.
    var onlyDocs: Bool? = nil
    /// Said only for a comparison that was read: a failed one has no files and proves nothing.
    var docsOnly: Bool { onlyDocs == true && compareError == nil && !commits.isEmpty }
    var complete: Bool { compareError == nil && openError == nil }
    static func unread(_ what: String, _ why: String) -> String { what + " " + LogTools.maskSecrets(why) }
}

/// What waits to go live, scored by the script (`deploys risk`): green, yellow or red, and why.
struct Risk: Decodable, Equatable {
    struct Reason: Decodable, Equatable {
        let kind: String; let level: String; let files: [String]?; let text: String
        var tables: [String]? = nil   // the tables a migration's added SQL touches
    }
    let level: String; let reasons: [Reason]; let files: Int?; let lines: Int?
    var docsOnly: Bool? = nil   // every waiting file is Markdown or under docs/
    var isRed: Bool { level == "red" }

    /// One reason in the app's language; the script's English text for a kind it does not know.
    func text(_ r: Reason) -> String {
        let f = (r.files ?? []).prefix(3).joined(separator: ", ") + ((r.files?.count ?? 0) > 3 ? " …" : "")
        switch r.kind {
        case "migrations":
            let t = (r.tables ?? []).joined(separator: ", ")
            return L("Database migrations: ", "Datenbank-Migrationen: ") + f + (t.isEmpty ? "" : L(" (tables: \(t))", " (Tabellen: \(t))"))
        case "lockfile": return L("Dependencies changed: ", "Abhängigkeiten geändert: ") + f
        case "runtime": return L("Runtime version changed: ", "Laufzeitversion geändert: ") + f
        case "env": return L("Environment files: ", "Umgebungsdateien: ") + f
        case "config": return L("Build or platform config: ", "Build- oder Plattform-Konfiguration: ") + f
        case "destructive": return L("Destructive database change (drops or empties data), back up first: ",
                                     "Zerstörende Datenbank-Änderung (löscht oder leert Daten), vorher sichern: ") + f
        case "selfdeploy": return L("A CI workflow that deploys by itself: ", "Ein CI-Workflow, der selbst deployt: ") + f
        case "lockonly": return L("A lockfile changed without its manifest: ", "Lockfile geändert ohne sein Manifest: ") + f
        case "api": return L("API description loses lines (clients may break): ", "API-Beschreibung verliert Zeilen (Clients könnten brechen): ") + f
        case "revert":
            // No files: the script's text ends with the reverted commits.
            let commits = r.text.range(of: ": ").map { String(r.text[$0.upperBound...]) } ?? r.text
            return L("Reverts the live commit: ", "Macht den Live-Commit rückgängig: ") + commits
        case "size":
            let n = files ?? 0, l = lines ?? 0
            let size = L("\(plural(n, "file", "files")), \(plural(l, "line", "lines"))", "\(plural(n, "Datei", "Dateien")), \(plural(l, "Zeile", "Zeilen"))")
            return r.level == "red" ? L("A very large diff: ", "Ein sehr großer Diff: ") + size : L("A large diff: ", "Ein großer Diff: ") + size
        default: return r.text
        }
    }
}
/// `deploys ci … --json`: the CI verdict of one commit.
struct CIReply: Decodable { let state: String; let reason: String }
/// `deploys window --json`: whether the deploy window is closed now, and by which rule.
struct WindowReply: Decodable { let denied: Bool; let reason: String? }

struct Started: Decodable { let id: String; let url: String?; let state: String? }
struct StatusReply: Decodable { let id: String; let url: String?; let state: String?; let error: String?; let checks: String? }

enum RunState: Equatable {
    case idle, queued, starting, running(String), done(String?), failed(String), skipped(String)
    var isActive: Bool { switch self { case .queued, .starting, .running: return true; default: return false } }
}

extension Item {
    /// Waits on the person: changes on GitHub, nothing under way, deployable. The one rule behind every
    /// "waiting" count (Store.isWaiting adds "not hidden"); `waitingProjectsText` gives its words.
    var waitsOnYou: Bool { hasNewCommits && notShipping && deployable }

    /// A build is under way, started here or elsewhere (dashboard, terminal). What "Running" shows and counts;
    /// cancelling stays with the deploys this app knows (`state.isActive`).
    var isRunning: Bool { building || state.isActive }

    /// The row's state has put nothing live: never started, skipped, or only a preview was built.
    var notShipping: Bool {
        switch state {
        case .idle, .skipped: return true
        case .done: return previewId != nil
        case .queued, .starting, .running, .failed: return false
        }
    }
}

/// "3 projects waiting" / "3 Projekte warten": the same words wherever the waiting count is shown.
func waitingProjectsText(_ n: Int) -> String {
    L("\(plural(n, "project", "projects")) waiting", n == 1 ? "\(plural(n, "Projekt", "Projekte")) wartet" : "\(plural(n, "Projekt", "Projekte")) warten")
}

struct Item: Identifiable {
    let id: String          // Vercel: project name, Render: service id
    let name: String
    let detail: String
    let platform: Platform
    let deployable: Bool
    /// The host has nothing newer to put live (Firebase): deploy actions are hidden, rollback stays.
    var nothingNewer = false
    /// Set while a Vercel Rolling Release runs.
    var rollout: Rollout? = nil
    /// A deploy can be started. `deployable` alone also allows a rollback.
    var releasable: Bool { deployable && !nothingNewer }
    let auto: Bool
    let note: String?
    let link: String?
    var domain: String? = nil
    var lastAt: Date? = nil
    var lastState: String? = nil
    /// Render: why a deploy that built failed at start, in words ("Start-Crash: Heap OOM"); nil otherwise.
    var failReason: String? = nil
    var headAt: Date? = nil
    var headMsg: String? = nil
    var lastSha: String? = nil
    var headSha: String? = nil
    var repo: String? = nil
    var ref: String? = nil
    var kind: String? = nil        // Render service type, for the dashboard link
    /// Decided by the script (`changed`), so the app and `deploys changed` never disagree.
    var changed: Bool? = nil
    var pendingCommits: Int? = nil
    var pendingPRs: Int? = nil
    /// The waiting pull requests by number and title (the script's pendingList, at most 100): what the next deploy takes live.
    var pendingList: [ShippedPR]? = nil
    /// Who wrote the waiting commits, newest first (the script's pendingAuthors).
    var pendingAuthors: [String]? = nil
    var openPRs: Int? = nil
    var lastMsg: String? = nil
    var lastBy: String? = nil
    var lastSource: String? = nil
    var openDrafts: Int? = nil
    var openBots: Int? = nil
    var building = false
    var pendingPartial = false
    var oldestPendingAt: Date? = nil
    var rewritten = false
    var risk: Risk? = nil
    /// The newest deploy attempt, which may have failed while production still serves an older one
    /// (Vercel). Autofix decides by it, so the row must too.
    var latestState: String? = nil
    var latestId: String? = nil
    var latestSha: String? = nil
    /// The open PRs stop at 100 (the script reads one page): "at least".
    var openPRsPartial = false
    /// GitHub's hourly budget was nearly spent: waiting commits and PRs were not counted this time.
    var budgetLow = false
    /// The platform answered only in part (Vercel: the newest builds could not be read), so a
    /// build under way may not show. A hint on the row, not an error banner.
    var partial = false
    /// The provider's own note on what it could not read (`fetchWarn`), shown like `partial`.
    var fetchWarn: String? = nil
    /// Vercel: a finished production build that does not serve yet (its deployment id).
    var staged: String? = nil
    var stagedChecks: String? = nil
    /// The host paused (Render: suspended) the project: it serves nothing.
    var paused = false
    /// A deploy hook: `lastSha`/`lastMsg` are what was asked for when it fired, not what is live.
    var triggered = false
    /// Set when the git host did not say where the branch stands: see `headUnknown`.
    var unknownWhy: String? = nil
    var selected = false { didSet { if !selected { tickedByFix = false } } }
    /// The tick is a merged fix's, not the person's (`Store.preselectMergedFixes`): row and footer say so.
    var tickedByFix = false
    var state: RunState = .idle
    var startedAt: Date? = nil
    var deployId: String? = nil      // the deploy being followed, for cancelling
    var previewId: String? = nil     // a finished preview, for promoting it
    var rolledBack = false           // the finished run was a rollback, not a deploy
    var rolledBackNote: String? = nil   // "14:03" and the reason given, if any

    /// GitHub's page of the commits between what is live and the branch.
    var compareURL: URL? {
        guard let repo, let live = lastSha, !live.isEmpty, hasNewCommits else { return nil }
        // A branch may hold characters a URL cannot (#, %, spaces); "/" stays as GitHub expects it.
        // Neither a branch nor a head commit known: no link rather than a guess at "main".
        guard let branch = ref ?? headSha else { return nil }
        let safe = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?"))) ?? branch
        // Which host, and how it spells a compare page: the same rule as every other repo link.
        let path = GitHost(repo: repo) == .github ? "/compare/" : "/-/compare/"
        return URL(string: GitHost.web(repo) + path + "\(live)...\(safe)")
    }

    /// A count from the script. Nil for NaN, infinity or an absurd number: `Int(_:)` would trap on those.
    nonisolated static func int(_ d: Double?) -> Int? {
        guard let d, d.isFinite, abs(d) < 1e12 else { return nil }
        return Int(d)
    }

    /// A platform's deploy state that means it failed ("error", "build_failed", "update_failed" …).
    nonisolated static func isFailureState(_ raw: String?) -> Bool {
        let s = (raw ?? "").lowercased()
        // "failover" or "no_failure" are not failures; "failed", "build_failed", "update_failed" and "failure" are.
        if s.contains("failover") || s.contains("no_fail") || s.contains("nofail") || s.contains("not_fail") { return false }
        return s.contains("fail") || s == "error"
    }

    /// The service's page on Render; Vercel's address needs the team's slug, which the list does not carry.
    var dashboardURL: URL? {
        guard platform == .render else { return nil }
        let section = ["static_site": "static", "cron_job": "cron", "background_worker": "worker", "private_service": "pserv"][kind ?? ""] ?? "web"
        return URL(string: "https://dashboard.render.com/\(section)/\(id)")
    }

    /// One commit, one of the two written short (Vercel gives 7 characters, GitHub 40): a prefix either way.
    nonisolated static func sameCommit(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return !x.isEmpty && !y.isEmpty && (x.hasPrefix(y) || y.hasPrefix(x))
    }

    /// A commit on GitHub that is not live yet.
    var hasNewCommits: Bool {
        if let changed { return changed }
        // An older script without `changed`: compare commits, times only as a fallback.
        if let live = lastSha, let head = headSha, !live.isEmpty, !head.isEmpty { return !Item.sameCommit(live, head) }
        guard let h = headAt else { return false }
        guard let l = lastAt else { return true }
        return h > l.addingTimeInterval(60)
    }
}

/// The calendar day on this Mac ("2026-11-10"), for "once a day" and the daily history.
/// Not UTC: a day must not end at 1 or 2 a.m. local time.
/// Always the Gregorian calendar, so a Mac set to another calendar keeps the same keys.
func localDay(_ d: Date = Date(), timeZone: TimeZone = .current) -> String {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// Seconds since 1970; a value past 1e12 is milliseconds (some platforms answer in those).
func date(_ secs: Double?) -> Date? { secs.flatMap { $0 > 0 && $0 < 1e15 ? Date(timeIntervalSince1970: $0 > 1e12 ? $0 / 1000 : $0) : nil } }

// MARK: - Autofix and auto-deploy allowances, as the rows show them

extension Item {
    /// Any failure the platform reports for the newest deploy: a build failure (`lastFailed`) or any
    /// other failure state. For explaining, not for autofix.
    var anyFailure: Bool {
        lastFailed || Item.isFailureState(lastState)
    }

    /// The newest build failed: what autofix would hand to Claude. The same rule as the script's
    /// AUTOFIX_FAILED: Vercel's newest attempt is ERROR (production may still be READY), Render's
    /// newest deploy is build_failed, pre_deploy_failed or update_failed.
    var lastFailed: Bool {
        switch platform {
        case .vercel: return DeployWord(latestState ?? lastState) == .error
        case .render: return DeployWord(lastState).map(DeployWord.renderFailures.contains) ?? false
        }
    }
    /// Failed, by either source: a deploy started here that failed, or the platform's last build.
    /// The one rule for the widget, the menu bar and Claude's "why did it fail".
    var failed: Bool {
        if case .failed = state { return true }
        return anyFailure
    }
}

/// `deploys scan status --json`: is the Claude Code CLI there and logged in, and the newest bug scans.
struct ScanReport: Decodable, Sendable {
    struct Run: Decodable, Sendable, Identifiable {
        let id: String
        let repo: String
        let at: Double
        let status: String          // running | clean | pr | failed
        let step: String?
        let prUrl: String?
        let fixes: Int?
        let error: String?
        var running: Bool { status == "running" }
    }
    /// A security check (`deploys check`): counts of vulnerable packages, secrets, code findings.
    struct Check: Decodable, Sendable, Identifiable {
        let id: String
        let repo: String
        let at: Double
        let status: String          // running | done | failed
        let osv: Int?
        let gitleaks: Int?
        let semgrep: Int?
        let tools: [String: String]?   // osv|gitleaks|semgrep -> clean|found|error|missing
        let error: String?
        var running: Bool { status == "running" }
        /// What a bug scan can work on: vulnerable packages and code findings, never secrets.
        var fixable: Int { (osv ?? 0) + (semgrep ?? 0) }
    }
    struct Tools: Decodable, Sendable { let osv: Bool; let gitleaks: Bool; let semgrep: Bool
        var any: Bool { osv || gitleaks || semgrep } }
    let installed: Bool
    let loggedIn: Bool
    let runs: [Run]
    let checks: [Check]?
    let tools: Tools?
    func newestCheck(repo: String?) -> Check? {
        guard let repo else { return nil }
        return (checks ?? []).filter { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }.max { $0.at < $1.at }
    }
    /// The newest scan of a repo (owner/name).
    func newest(repo: String?) -> Run? {
        guard let repo else { return nil }
        return runs.filter { $0.repo.caseInsensitiveCompare(repo) == .orderedSame }.max { $0.at < $1.at }
    }
    var anyRunning: Bool { runs.contains(where: \.running) || (checks ?? []).contains(where: \.running) }
}

/// `deploys check show <id>`: the secrets part, for "rotate this key" (no values are ever in it).
struct CheckDetails: Decodable, Sendable {
    struct Leak: Decodable, Sendable, Hashable { let rule: String; let file: String; let line: Int?; let commit: String? }
    struct Part: Decodable, Sendable { let items: [Leak]? }
    struct Code: Decodable, Sendable { let secrets: [Leak]? }
    let gitleaks: Part?
    let semgrep: Code?
    /// gitleaks and Semgrep's secret rules, together.
    var leaks: [Leak] { (gitleaks?.items ?? []) + (semgrep?.secrets ?? []) }
}

/// `deploys autofix status --json`. Older scripts send `pr` and no PR state; newer ones
/// `prNumber`, `prState`, `prUrl`. A missing field is nil, a broken fire is skipped.
/// The one reader of this command: the rows, Settings > Autofix and the Claude connection.
struct AutofixReport: Decodable {
    struct Fire: Decodable, Identifiable {
        var id: String { "\(platform ?? "")/\(project)-\(at)" }
        /// Why a start failed or was skipped.
        var error: String? = nil
        let at: Double
        let project: String
        let platform: String?
        let status: String
        let session: String?
        let prNumber: Int?
        let prState: String?
        let prUrl: String?
        let mergedSha: String?
        let redeployedSha: String?
        /// The commit of the failed build that was handed over.
        let sha: String?
        /// Green again: the script stopped watching it.
        var done = false
        init(at: Double, project: String, platform: String?, status: String, session: String? = nil, prNumber: Int? = nil,
             prState: String? = nil, prUrl: String? = nil, mergedSha: String? = nil, redeployedSha: String? = nil, sha: String? = nil) {
            self.at = at; self.project = project; self.platform = platform; self.status = status; self.session = session
            self.prNumber = prNumber; self.prState = prState; self.prUrl = prUrl; self.mergedSha = mergedSha; self.redeployedSha = redeployedSha
            self.sha = sha
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            func s(_ k: K) -> String? { ((try? c.decodeIfPresent(String.self, forKey: k)) ?? nil).flatMap { $0.isEmpty ? nil : $0 } }
            func n(_ k: K) -> Int? { (try? c.decodeIfPresent(Int.self, forKey: k)) ?? nil }
            at = try c.decode(Double.self, forKey: .at)
            project = try c.decode(String.self, forKey: .project)
            status = try c.decode(String.self, forKey: .status)
            platform = s(.platform); session = s(.session); prState = s(.prState)?.lowercased(); prUrl = s(.prUrl)
            prNumber = n(.prNumber) ?? n(.pr); mergedSha = s(.mergedSha); redeployedSha = s(.redeployedSha)
            // "unsupported" fires say why in `reason` (a GitLab repo, say).
            sha = s(.sha); error = s(.error) ?? s(.reason)
            done = ((try? c.decodeIfPresent(Bool.self, forKey: .done)) ?? nil) ?? false
            tries = n(.tries) ?? 1
            engine = s(.engine) ?? "cloud"; step = s(.step)
            stepAt = (try? c.decodeIfPresent(Double.self, forKey: .stepAt)) ?? nil
            localEnd = (try? c.decodeIfPresent(Double.self, forKey: .localEnd)) ?? nil
            alive = (try? c.decodeIfPresent(Bool.self, forKey: .alive)) ?? nil
        }
        /// "local": Claude runs on this Mac (its process can be watched); "cloud": the routine (newer scripts).
        var engine = "cloud"
        /// Local runs: clone, claude, pr, done, and when the step began.
        var step: String? = nil
        var stepAt: Double? = nil
        /// Local runs: when the run ended (with or without a PR), and whether its process still lives.
        var localEnd: Double? = nil
        var alive: Bool? = nil
        var isLocal: Bool { engine == "local" }
        /// A local run whose process is gone: nothing works on it any more.
        var localEnded: Bool { isLocal && (localEnd != nil || alive != true) }
        /// How often this build was handed over (persist and --again count up; newer scripts).
        var tries = 1
        /// Not decoded: set by the store from the report's health. The routine's newest sessions opened no PR at all,
        /// so this one is not shown as "working"; `routineLastPRAt` is when one last did.
        var routineBroken = false
        var routineLastPRAt: Double? = nil
        private enum K: String, CodingKey { case at, project, platform, status, session, prNumber, pr, prState, prUrl, mergedSha, redeployedSha, sha, error, reason, done, tries, engine, step, stepAt, localEnd, alive }
    }
    let routine: String?
    let token: Bool
    let fires: [Fire]
    /// The scheduled job is on (Settings > Autofix).
    let scheduled: Bool
    /// Tools the scheduled job no longer finds on its PATH (newer scripts).
    let pathMissing: [String]
    /// Totals since autofix was set up (newer scripts).
    struct Summary: Decodable { let handedOver: Int; let opened: Int; let merged: Int }
    var summary: Summary? = nil
    /// How often the job runs, in minutes (newer scripts; 10 before).
    var everyMinutes: Int? = nil
    /// The caps per 24 h (0 = no cap) and whether an environment variable sets one (newer scripts).
    struct Limits: Decodable { let perProject: Int?; let perDay: Int?; let perProjectFromEnv: Bool?; let perDayFromEnv: Bool? }
    var limits: Limits? = nil
    /// Persist: a build without a fix PR after 90 minutes is handed over again by itself (newer scripts; off by default).
    var persist = false
    /// Whether hand-overs lead to PRs: the newest sessions that had 90 minutes, and how many opened one (newer scripts).
    struct Health: Decodable { let recent: Int?; let withPR: Int?; let lastPRAt: Double?; let broken: Bool? }
    var health: Health? = nil
    /// "local" (Claude on this Mac, the default) or "cloud" (the routine; newer scripts).
    var engine: String? = nil
    /// Projects whose main fails its preview build (`autofix main on`): name → first red commit.
    var mainRed: [String: String] = [:]
    /// The routine starts sessions that open no PR (none of the newest 5+): "working" would be a lie.
    var routineBroken: Bool { health?.broken == true }
    /// A routine and its token are set: `deploys autofix --only` can hand a build over.
    var ready: Bool { engine == "local" || (routine != nil && token) }
    init(routine: String?, token: Bool, fires: [Fire], scheduled: Bool = false, pathMissing: [String] = []) {
        self.routine = routine; self.token = token; self.fires = fires; self.scheduled = scheduled; self.pathMissing = pathMissing
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        routine = ((try? c.decodeIfPresent(String.self, forKey: .routine)) ?? nil).flatMap { $0.isEmpty ? nil : $0 }
        token = ((try? c.decodeIfPresent(Bool.self, forKey: .token)) ?? nil) ?? false
        fires = (((try? c.decodeIfPresent([Lossy<Fire>].self, forKey: .fires)) ?? nil) ?? []).compactMap(\.value)
        scheduled = ((try? c.decodeIfPresent(Bool.self, forKey: .scheduled)) ?? nil) ?? false
        pathMissing = ((try? c.decodeIfPresent([String].self, forKey: .pathMissing)) ?? nil) ?? []
        summary = (try? c.decodeIfPresent(Summary.self, forKey: .summary)) ?? nil
        everyMinutes = (try? c.decodeIfPresent(Int.self, forKey: .everyMinutes)) ?? nil
        limits = (try? c.decodeIfPresent(Limits.self, forKey: .limits)) ?? nil
        persist = ((try? c.decodeIfPresent(Bool.self, forKey: .persist)) ?? nil) ?? false
        health = (try? c.decodeIfPresent(Health.self, forKey: .health)) ?? nil
        engine = (try? c.decodeIfPresent(String.self, forKey: .engine)) ?? nil
        mainRed = ((try? c.decodeIfPresent([String: String].self, forKey: .mainRed)) ?? nil) ?? [:]
    }
    private enum K: String, CodingKey { case routine, token, fires, scheduled, pathMissing, summary, everyMinutes, limits, persist, health, engine, mainRed }

    /// The newest hand-over of this row. Fires name the project (a Render service by its name, not its id).
    func newest(for i: Item) -> Fire? {
        fires.filter { $0.project == i.name && ($0.platform?.lowercased() ?? i.platform.cli) == i.platform.cli }
            .max { $0.at < $1.at }
    }
}

/// What a row says about autofix. The status has no "done" flag, so each case ends by itself
/// when the row moves on (the build is green again, the merged fix is live).
enum RowAutofix: Equatable {
    case fixing(session: URL?)
    case prOpen(number: Int, url: URL?)
    case merged(sha: String, pr: Int?, url: URL?)
    /// A hand-over that is not running: waiting for a rate limit, or a start not confirmed yet.
    case waiting(Wait)
    case handedBack(HandBack)
    /// Autofix cannot work on this project (GitHub repos only); the reason comes from the script.
    case unsupported(reason: String?)
    /// Handed over long ago and still no PR: the session most likely ended without one (a cause
    /// outside the code, say). Its report is in the session, so the chip links there.
    case noPR(session: URL?)

    enum Wait: Equatable {
        case rateLimit
        /// "pending": the start is under way.
        case starting
        /// "pending" for longer than `unclearAfter`: the run most likely died; `autofix --only` tries again.
        case unclear
    }
    enum HandBack: Equatable {
        /// The session could not start (token, API): worth another try.
        case startFailed
        /// The fix itself did not build, or the PR was closed: over to the person.
        case fixFailed
    }

    /// A "pending" fire older than this most likely lost its run (the script retries it then).
    static let unclearAfter: TimeInterval = 15 * 60

    /// After this long without a PR a hand-over no longer counts as "fixing".
    static let stalledAfter: TimeInterval = 90 * 60

    /// A cloud session cannot be watched: after this long without a PR the row no longer says "working"
    /// but "no PR yet · see the session" (the script still waits the full 90 minutes before handing it over again).
    static let quietAfter: TimeInterval = 30 * 60

    /// A `done` fire (green again) with a PR still open shows that PR this long, then nothing:
    /// the script no longer syncs it, so "open" may be stale.
    static let doneOpenFor: TimeInterval = 24 * 3600

    static func of(_ i: Item, _ f: AutofixReport.Fire?, now: Date = Date()) -> RowAutofix? {
        guard let f else { return nil }
        let pr = f.prUrl.flatMap(URL.init(string:))
        if let m = f.mergedSha {
            if f.redeployedSha != nil { return nil }
            // The newest build failed again. On the fix's own commit: the fix did not work. On a
            // commit that is neither the fix nor the failure handed over: the branch broke anew
            // after the merge, so "deploy the fix" would only repeat that failure; say nothing
            // and let the new failure be handed over in its own right.
            if i.lastFailed, let cur = i.latestSha, !cur.isEmpty {
                func same(_ a: String, _ b: String) -> Bool { a.hasPrefix(b) || b.hasPrefix(a) }
                if same(cur, m) { return .handedBack(.fixFailed) }
                if let fs = f.sha, !fs.isEmpty, !same(cur, fs) { return nil }
            }
            // Live already, or nothing on the branch left to deploy.
            if !i.triggered, let live = i.lastSha, !live.isEmpty, live.hasPrefix(m) || m.hasPrefix(live) { return nil }
            return i.hasNewCommits ? .merged(sha: m, pr: f.prNumber, url: pr) : nil
        }
        if f.prState == "open", let n = f.prNumber {
            if f.done && now.timeIntervalSince1970 - f.at > doneOpenFor { return nil }
            return .prOpen(number: n, url: pr)
        }
        guard i.lastFailed else { return nil }   // green again: nothing to say
        // A failure now that is not the one handed over: an old fire (green since, or another
        // build) says nothing about it, and must not block handing this one over.
        if f.done { return nil }
        if let fs = f.sha, !fs.isEmpty, let cur = i.latestSha, !cur.isEmpty, !(fs.hasPrefix(cur) || cur.hasPrefix(fs)) { return nil }
        if f.prState == "closed" || f.prState == "merged" { return .handedBack(.fixFailed) }
        switch f.status {
        case "fired":
            // On this Mac the process is watched: working while it lives, else ended without a PR.
            if f.isLocal { return f.localEnded ? .noPR(session: nil) : .fixing(session: nil) }
            let session = f.session.flatMap(URL.init(string:))
            if f.prState == nil, now.timeIntervalSince1970 - f.at > quietAfter { return .noPR(session: session) }
            return .fixing(session: session)
        case "ratelimited": return .waiting(.rateLimit)
        case "pending": return .waiting(now.timeIntervalSince1970 - f.at > unclearAfter ? .unclear : .starting)
        case "failed": return .handedBack(.startFailed)
        case "skipped": return .handedBack(.fixFailed)
        case "unsupported": return .unsupported(reason: f.error)
        default: return nil
        }
    }

    /// Worth an `autofix sync`: a hand-over whose PR can still appear, be merged or be closed.
    /// A stalled one (no PR long after) is left to the 10-minute job, so the app does not ask every few minutes forever.
    static func needsSync(_ f: AutofixReport.Fire, now: Date = Date()) -> Bool {
        guard f.status == "fired", !f.done, f.mergedSha == nil, f.prState != "closed" else { return false }
        return f.prState == "open" || now.timeIntervalSince1970 - f.at <= stalledAfter
    }

    /// Key for "preselected once": a person who unticks the row is not overruled by the next load.
    static func preselectKey(_ i: Item, sha: String) -> String { "\(i.platform.cli)/\(i.id)@\(sha)" }
}

/// A temporary auto-deploy allowance (`deploys guard status --json`). `expiresAt` is epoch
/// seconds or an ISO 8601 date, whichever the script sends.
struct AutoDeployAllowance: Decodable, Equatable {
    let platform: String
    let project: String
    let expiresAt: Date
    init(platform: String, project: String, expiresAt: Date) { self.platform = platform; self.project = project; self.expiresAt = expiresAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        platform = try c.decode(String.self, forKey: .platform).lowercased()
        project = try c.decode(String.self, forKey: .project)
        expiresAt = try Self.expiry(c, .expiresAt)
    }
    private enum K: String, CodingKey { case platform, project, expiresAt }

    /// Epoch seconds, milliseconds or an ISO 8601 date: whichever the script sends. Shared with
    /// Settings > Guard, so both read the same.
    /// Made once: a formatter per decoded allowance was a cost on every refresh.
    private static let isoPlain = ISO8601DateFormatter()
    private static let isoFraction: ISO8601DateFormatter = { let g = ISO8601DateFormatter(); g.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return g }()
    static func expiry<Key: CodingKey>(_ c: KeyedDecodingContainer<Key>, _ key: Key) throws -> Date {
        if let n = try? c.decode(Double.self, forKey: key) { return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
        let s = try c.decode(String.self, forKey: key)
        // A number written as text ("1767225600" or "1767225600000") is a number.
        if let n = Double(s.trimmingCharacters(in: .whitespaces)) { return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
        guard let d = isoPlain.date(from: s) ?? isoFraction.date(from: s) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a date: \(s)")
        }
        return d
    }

    /// A Render allowance may name the service by id or by name; "all" and "*" are the script's wildcards.
    func covers(_ i: Item) -> Bool {
        (platform == "all" || platform == i.platform.cli) && (project == "*" || project == i.name || project == i.id)
    }
}
struct AllowanceReport: Decodable {
    let allowances: [AutoDeployAllowance]
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        allowances = (((try? c.decodeIfPresent([Lossy<AutoDeployAllowance>].self, forKey: .allowances)) ?? nil) ?? []).compactMap(\.value)
    }
    private enum K: String, CodingKey { case allowances }
}

// MARK: - Tolerant reading of the Settings parts: an older or newer script may leave a field out.

extension KeyedDecodingContainer where K == AnyKey {
    func opt<T: Decodable>(_ key: String, _ type: T.Type = T.self) -> T? { (try? decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil }
}

// GuardStatus reads itself tolerantly in Guard.swift.
extension TeamConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        me = c.opt("me")
        readonly = c.opt("readonly") ?? Flag(value: false, from: "")
        sources = (c.opt("sources", [Lossy<Source>].self) ?? []).compactMap(\.value)
        projects = c.opt("projects"); groups = c.opt("groups"); observers = c.opt("observers")
    }
}
