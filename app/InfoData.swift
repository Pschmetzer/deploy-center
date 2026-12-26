// Deploy Center — Info Center: what the window works with. `InfoWatch` keeps the number of open Codex findings for the
// menu bar, the "Code checks" badge, the widget and the note about a new high one; `InfoActions` runs what a button starts
// (`deploys codex …`, `deploys leaks …`) and holds its answer. Everything that decides is in the scripts.

import SwiftUI

/// `deploys codex open --json`: every open finding over all scans.
struct CodexOpen: Decodable, Sendable {
    struct Repo: Decodable, Sendable { let repo: String?; let path: String?; let findings: [CodexScanResult.Finding]? }
    let findings: Int?; let high: Int?; let repos: [Repo]?
}

@MainActor final class InfoWatch: ObservableObject {
    static let shared = InfoWatch()
    @Published private(set) var open: Int?
    @Published private(set) var high: Int?
    /// High findings per GitHub repo (owner/name in small letters), for the project list.
    @Published private(set) var highOf: [String: Int] = [:]
    /// Set by a link or a notification: the window selects it and forgets it.
    @Published var target: DeepLink.Info?
    private var started = false
    private static let knownKey = "infoKnownHigh"

    func start() {
        guard !started else { return }
        started = true
        Task {
            while true {
                await refresh()
                try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
            }
        }
    }

    func refresh() async {
        guard let o = try? await Tool.json(["codex", "open", "--json"], as: CodexOpen.self, timeout: 30, background: true) else { return }
        open = o.findings; high = o.high
        let now = (o.repos ?? []).flatMap { r in (r.findings ?? []).filter { $0.severity == "high" && $0.confirmed != false }.map { (repo: r.repo ?? "?", finding: $0) } }
        // The folder's repo on GitHub is in the last look of the Info Center; it may have another name.
        if let look = try? await Tool.json(["overview", "--cached"], as: Overview.self, timeout: 10, background: true) {
            let name = Dictionary((look.repos ?? []).compactMap { r in r.path.flatMap { p in r.repo.map { (p, $0.lowercased()) } } }, uniquingKeysWith: { a, _ in a })
            highOf = Dictionary((o.repos ?? []).compactMap { r in
                let n = (r.findings ?? []).filter { $0.severity == "high" && $0.confirmed != false }.count
                return r.path.flatMap { name[$0] }.flatMap { n > 0 ? ($0, n) : nil }
            }, uniquingKeysWith: +)
        }
        let ids = Set(now.compactMap(\.finding.id))
        let d = UserDefaults.standard
        // The first look only learns what is there: no wave of notes after an update.
        if let known = d.stringArray(forKey: Self.knownKey) {
            let fresh = now.filter { f in f.finding.id.map { !known.contains($0) } ?? false }
            if let f = fresh.first {
                let title = fresh.count == 1 ? L("New high Codex finding", "Neuer hoher Codex-Fund") : L("\(fresh.count) new high Codex findings", "\(fresh.count) neue hohe Codex-Funde")
                Notify.postFinding(title, "\(Demo.mask(f.repo)): " + (Demo.on ? "" : LogTools.maskSecrets(f.finding.title ?? "")), id: f.finding.id ?? "")
            }
        }
        d.set(Array(ids), forKey: Self.knownKey)
    }
}

/// Runs the commands of the window's buttons side by side, each with its own entry: a scan of hours must not grey
/// out marking and settings. The same command does not start twice. Texts or errors are shown at the bottom or in a sheet.
@MainActor final class InfoActions: ObservableObject {
    struct Page: Identifiable { let id = UUID(); let title: String; let text: String }
    struct Job: Identifiable {
        let id = UUID(); let what: String; let args: [String]
        /// A run with a long time limit (a scan, a read by Claude) can be stopped by hand.
        let cancellable: Bool
    }
    @Published private(set) var jobs: [Job] = []
    @Published var message: String?
    @Published var failed = false
    @Published var page: Page?
    private var tasks: [UUID: Task<Void, Never>] = [:]

    /// This very command runs.
    func busy(_ args: [String]) -> Bool { jobs.contains { $0.args == args } }
    /// A verdict for this finding is being saved (`codex mark <id,id> …`): no second one meanwhile.
    func marking(_ id: String) -> Bool {
        jobs.contains { $0.args.starts(with: ["codex", "mark"]) && $0.args.count > 2 && $0.args[2].split(separator: ",").contains(Substring(id)) }
    }
    /// A setting of the scan is being saved.
    var saving: Bool { jobs.contains { $0.args.first == "codex" && ["set", "schedule", "night"].contains($0.args.dropFirst().first ?? "") } }
    func cancel(_ id: UUID) { tasks[id]?.cancel() }

    /// `then` runs after a success. `page`: the output opens in a sheet with this title, else its last line is the message.
    func run(_ what: String, _ args: [String], page title: String? = nil, timeout: Double = 60, then: @escaping () async -> Void = {}) {
        guard !busy(args) else { return }
        let job = Job(what: what, args: args, cancellable: timeout >= 600)
        jobs.append(job); message = nil; failed = false
        tasks[job.id] = Task {
            defer { jobs.removeAll { $0.id == job.id }; tasks[job.id] = nil }
            do {
                let text = LogTools.maskSecrets(String(decoding: try await Tool.run(args, timeout: timeout), as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let title { page = Page(title: title, text: text) }
                else { message = text.split(separator: "\n").last.map(String.init); failed = false }
                await then()
            } catch {
                if Task.isCancelled {
                    message = L("Cancelled: \(what)", "Abgebrochen: \(what)"); failed = false
                    // A stopped scan keeps what it had read so far.
                    await then()
                } else {
                    failed = true
                    message = (error as? ToolError)?.message ?? error.localizedDescription
                }
            }
        }
    }
}

/// Pure: words and sorting of the window.
enum InfoText {
    /// The picked findings the list shows (what a bulk action applies to) and how many its search or severity hides.
    /// Ids that are no longer findings count in neither.
    static func selection(_ picked: Set<String>, shown: [String?], all: [String?]) -> (shown: Set<String>, hidden: Int) {
        let visible = picked.intersection(shown.compactMap { $0 })
        return (visible, picked.intersection(all.compactMap { $0 }).subtracting(visible).count)
    }

    enum Sort: String, CaseIterable {
        case urgency, name, findings, scanned
        var title: String {
            switch self {
            case .urgency: return L("Urgency", "Dringlichkeit")
            case .name: return L("Name", "Name")
            case .findings: return L("Findings", "Funde")
            case .scanned: return L("Longest unscanned", "Am längsten ungeprüft")
            }
        }
    }
    enum Filter: String, CaseIterable {
        case all, urgent, findings, leaks, openPRs, failed, never, foreign
        var title: String {
            switch self {
            case .all: return L("All repos", "Alle Repos")
            case .urgent: return L("Urgent only", "Nur Dringendes")
            case .findings: return L("With Codex findings", "Mit Codex-Funden")
            case .leaks: return L("With secrets", "Mit Secrets")
            case .openPRs: return L("Fix PR open", "Fix-PR offen")
            case .failed: return L("Codex scan failed", "Codex-Prüfung gescheitert")
            case .never: return L("Never scanned", "Nie geprüft")
            case .foreign: return L("No push access", "Ohne Schreibrecht")
            }
        }
        func fits(_ r: Overview.Repo) -> Bool {
            switch self {
            case .all: return true
            case .urgent: return r.urgent
            case .findings: return !(r.codex?.findings ?? []).isEmpty
            case .leaks: return r.openLeaks > 0
            case .openPRs: return (r.prs ?? []).contains { $0.state == "OPEN" }
            case .failed: return r.codex?.error != nil
            case .never: return r.codex?.at == nil
            case .foreign: return r.push == false
            }
        }
    }

    static func sorted(_ repos: [Overview.Repo], by s: Sort) -> [Overview.Repo] {
        switch s {
        // The script's order is urgency; repos nobody here can push to go last.
        case .urgency: return repos.filter { $0.push != false } + repos.filter { $0.push == false }
        case .name: return repos.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .findings: return repos.sorted { ($0.codex?.findings?.count ?? 0) > ($1.codex?.findings?.count ?? 0) }
        case .scanned: return repos.sorted { ($0.codex?.at ?? "") < ($1.codex?.at ?? "") }
        }
    }

    static func date(_ iso: String?) -> Date? { iso.flatMap { ISO8601DateFormatter().date(from: $0) } }

    static func age(_ iso: String?, now: Date = Date()) -> String? {
        guard let d = date(iso) else { return nil }
        let days = Int(now.timeIntervalSince(d) / 86400)
        return days < 1 ? L("since today", "seit heute") : days == 1 ? L("for 1 day", "seit 1 Tag") : L("for \(days) days", "seit \(days) Tagen")
    }

    /// A to F from what is open: a high finding or a secret still in the code weighs most. Never read: no grade.
    static func grade(_ r: Overview.Repo) -> String? {
        guard r.codex?.at != nil else { return nil }
        let points = r.codexCount("high") * 5 + r.codexCount("medium") * 2 + r.codexCount("low") + (r.leaks?.inHead ?? 0) * 5
        switch points { case 0: return "A"; case 1...4: return "B"; case 5...12: return "C"; case 13...29: return "D"; default: return "F" }
    }

    static func category(_ c: String?) -> String? {
        switch c {
        case "crash": return L("Crash", "Absturz")
        case "wrong-result": return L("Wrong result", "Falsches Ergebnis")
        case "data-loss": return L("Data loss", "Datenverlust")
        case "security": return L("Security", "Sicherheit")
        case "race": return L("Race", "Wettlauf")
        case "build": return L("Build", "Build")
        default: return nil
        }
    }

    static func matches(_ f: CodexScanResult.Finding, _ search: String) -> Bool {
        search.isEmpty || [f.title, f.file, f.detail].contains { $0?.localizedCaseInsensitiveContains(search) ?? false }
    }

    /// The finding as a task for a Claude session.
    static func prompt(_ f: CodexScanResult.Finding, repo: String) -> String {
        LogTools.maskSecrets("""
        \(L("Fix this bug in", "Behebe diesen Fehler in")) \(repo). \(L("Check first that it is real; if it is not, change nothing and say why. Otherwise the smallest fix and a test that shows it.", "Prüfe zuerst, ob er echt ist; wenn nicht, ändere nichts und sage warum. Sonst die kleinste Korrektur und ein Test, der ihn zeigt."))

        \(f.file ?? "?"):\(f.line ?? 0)
        \(f.title ?? "")
        \(f.detail ?? "")
        """) + (f.note.map { "\n" + L("Note: ", "Hinweis: ") + $0 } ?? "")
    }

    /// When Codex goes on after its limit: "try again at 7:00 PM" as the next such moment.
    static func resumeAt(_ error: String?, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let e = error, let r = e.range(of: #"try again at (\d{1,2}):(\d{2}) ?([AP]M)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let n = e[r].components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
        guard n.count == 2, (1...12).contains(n[0]), n[1] < 60 else { return nil }
        let hour = n[0] % 12 + (e[r].uppercased().hasSuffix("PM") ? 12 : 0)
        return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: n[1]), matchingPolicy: .nextTime)
    }

    /// Where a leaked key is replaced, by the rule that found it.
    static func replaceAt(_ rule: String?) -> (name: String, url: URL)? {
        let r = (rule ?? "").lowercased()
        let places: [(String, String, String)] = [
            ("aws", "AWS IAM", "https://console.aws.amazon.com/iam/home#/security_credentials"), ("stripe", "Stripe", "https://dashboard.stripe.com/apikeys"),
            ("github", "GitHub", "https://github.com/settings/tokens"), ("openai", "OpenAI", "https://platform.openai.com/api-keys"),
            ("anthropic", "Anthropic", "https://platform.claude.com/settings/keys"), ("slack", "Slack", "https://api.slack.com/apps"),
            ("gcp", "Google Cloud", "https://console.cloud.google.com/apis/credentials"), ("google", "Google Cloud", "https://console.cloud.google.com/apis/credentials"),
            ("sendgrid", "SendGrid", "https://app.sendgrid.com/settings/api_keys"), ("twilio", "Twilio", "https://console.twilio.com/"),
            ("npm", "npm", "https://www.npmjs.com/settings/~/tokens"), ("vercel", "Vercel", "https://vercel.com/account/settings/tokens"),
            ("telegram", "Telegram BotFather", "https://t.me/BotFather"),
        ]
        return places.first { r.contains($0.0) }.flatMap { p in URL(string: p.2).map { (p.1, $0) } }
    }
}
