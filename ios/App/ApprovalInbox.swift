// Deploy Center for iPhone — The list "Waiting for your approval", as pure logic (Foundation only, tested by
// ios/Tests/approval-inbox-tests.swift): GitHub's answers read into pull requests, the change class of each from the files
// it touches, and the filter "only my clients and teams". It reads and writes nothing; approving stays a review on GitHub.

import Foundation

enum ApprovalInbox {
    struct Entry: Equatable, Identifiable {
        var waiting: Approvals.Waiting
        var changeClass: ChangeClass
        /// The listed projects built from this repository, as the app shows them.
        var projects: [String] = []
        /// Their clients (Tenants.client); empty when none is known.
        var clients: [String] = []
        var id: String { "\(waiting.pull.repo.lowercased())#\(waiting.pull.number)" }
    }

    // MARK: GitHub's answers

    /// GET /repos/<r>/pulls?state=open. Nil: not a list.
    static func pulls(_ any: Any, repo: String) -> [Approvals.PullRequest]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let n = o["number"] as? Int else { return nil }
            func names(_ key: String, _ field: String) -> [String] {
                (o[key] as? [[String: Any]] ?? []).compactMap { $0[field] as? String }
            }
            var p = Approvals.PullRequest(repo: repo, number: n, author: (o["user"] as? [String: Any])?["login"] as? String ?? "")
            p.title = o["title"] as? String ?? ""
            p.draft = o["draft"] as? Bool ?? false
            p.reviewers = names("requested_reviewers", "login")
            p.teams = names("requested_teams", "slug")
            p.createdAt = o["created_at"] as? String
            // Only GitHub's own page is ever opened.
            p.url = (o["html_url"] as? String).flatMap { $0.hasPrefix("https://github.com/") ? $0 : nil }
            return p
        }
    }

    /// GET /user/teams, as "<org>/<slug>". Nil: not a list.
    static func teams(_ any: Any) -> [String]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let slug = o["slug"] as? String,
                  let org = (o["organization"] as? [String: Any])?["login"] as? String else { return nil }
            return "\(org)/\(slug)"
        }
    }

    struct File: Equatable { var name: String; var lines = 0 }

    /// GET /repos/<r>/pulls/<n>/files. Nil: not a list.
    static func files(_ any: Any) -> [File]? {
        guard let list = any as? [Any] else { return nil }
        return list.compactMap { item in
            guard let o = item as? [String: Any], let name = o["filename"] as? String else { return nil }
            return File(name: name, lines: (o["additions"] as? Int ?? 0) + (o["deletions"] as? Int ?? 0))
        }
    }

    // MARK: Change class

    // The file rules of lib/risk.sh (RISK_DEF), word for word; the test holds them against that file.
    static let migration = #"(^|/)(migrations?|migrate|prisma|drizzle|alembic|flyway|liquibase)/|(^|/)db/seeds?(/|\.rb$)|(^|/)[0-9]+[_-][^/]*\.sql$|(^|/)(schema\.(prisma|rb)|atlas\.hcl|structure\.dump)$"#
    static let dependency = #"(^|/)(package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|yarn\.lock|bun\.lockb?|Pipfile\.lock|poetry\.lock|uv\.lock|Gemfile\.lock|Cargo\.lock|go\.sum|composer\.lock|pdm\.lock|mix\.lock|pubspec\.lock|Package\.resolved|deno\.lock|package\.json|requirements\.txt|go\.mod|pyproject\.toml|Pipfile|Gemfile|composer\.json|Cargo\.toml|build\.gradle(\.kts)?|pom\.xml|pnpm-workspace\.yaml|\.npmrc|bunfig\.toml)$"#
    static let runtime = #"(^|/)(\.nvmrc|\.node-version|\.python-version|\.tool-versions|runtime\.txt|\.ruby-version)$"#
    static let generated = #"(^|/)(package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|yarn\.lock|bun\.lockb?|Pipfile\.lock|poetry\.lock|uv\.lock|Gemfile\.lock|Cargo\.lock|go\.sum|composer\.lock|pdm\.lock|mix\.lock|pubspec\.lock|Package\.resolved|deno\.lock)$|\.snap$|(^|/)__generated__/|\.min\.[a-z]+$"#
    static let environment = #"(^|/)\.env($|\.(?!(example|sample|template|dist)$))"#
    static let config = #"^(?!(?:.*/)?[0-9]+[_-][^/]*\.sql$)(?!.*(?:migrations?|migrate|prisma|drizzle|alembic|flyway|liquibase)/).*\.sql$|(^|/)(vercel\.json|render\.yaml|Dockerfile|docker-compose\.ya?ml|Procfile|(next|vite|nuxt|astro|svelte|remix)\.config\.[a-z]+|netlify\.toml|_redirects|_headers|wrangler\.(toml|jsonc?)|amplify\.yml|nixpacks\.toml|fly\.toml|railway\.(json|toml)|firebase\.json|app\.yaml|serverless\.yml|Makefile|\.gitlab-ci\.yml)$|^\.do/app\.yaml$|^\.github/(workflows|actions)/"#

    /// The kinds of risk in <files>, named as lib/risk.sh names them.
    static func kinds(_ files: [File]) -> [String] {
        func hit(_ f: File, _ pattern: String) -> Bool { f.name.range(of: pattern, options: .regularExpression) != nil }
        var out: [String] = []
        if files.contains(where: { hit($0, migration) }) { out.append("migrations") }
        let deps = files.filter { hit($0, dependency) }
        if !deps.isEmpty { out.append("lockfile") }
        if files.contains(where: { hit($0, runtime) }) { out.append("runtime") }
        if files.contains(where: { hit($0, environment) }) { out.append("env") }
        if files.contains(where: { hit($0, config) }) { out.append("config") }
        // A lockfile that changed while no manifest did.
        if !deps.isEmpty && deps.allSatisfy({ hit($0, generated) }) { out.append("lockonly") }
        if files.count > 30 || files.filter({ !hit($0, generated) }).reduce(0, { $0 + $1.lines }) > 500 { out.append("size") }
        return out
    }

    /// Files not read (nil): the risk is not known, so never "standard".
    static func changeClass(title: String, files: [File]?, thresholds: ChangeClass.Thresholds? = nil) -> ChangeClass {
        let k = kinds(files ?? [])
        let level = files == nil ? nil : k.contains("migrations") ? "red" : k.isEmpty ? "green" : "yellow"
        let lines = (files ?? []).filter { f in f.name.range(of: generated, options: .regularExpression) == nil }.reduce(0) { $0 + $1.lines }
        return ChangeClass.classify(level: level, kinds: k, files: files?.count ?? 0, lines: lines, titles: [title],
                                    thresholds: thresholds).changeClass
    }

    // MARK: Only my clients and teams

    /// Mine: asked through one of my teams, or a project of one of the clients I picked (<mine>, case ignored).
    static func isMine(_ e: Entry, clients mine: [String]) -> Bool {
        if case .team = e.waiting.why { return true }
        return e.clients.contains { c in mine.contains { Tenants.matches(c, $0) } }
    }

    static func filtered(_ list: [Entry], onlyMine: Bool, clients: [String]) -> [Entry] {
        onlyMine ? list.filter { isMine($0, clients: clients) } : list
    }

    // MARK: A row's words ("Hide names": the screen can be shown to others, so no repository, person, team or client)

    /// The line under the title.
    static func byline(_ p: Approvals.PullRequest, hideNames: Bool) -> String {
        hideNames ? L("Author hidden", "Autor verborgen") : "\(p.repo) #\(p.number) · \(p.author)"
    }

    static func asks(_ why: Approvals.Why, hideNames: Bool) -> String {
        switch why {
        case .named: L("Asks you", "Fragt dich")
        case .team(let t): hideNames ? L("Asks your team", "Fragt dein Team") : L("Asks your team \(t)", "Fragt dein Team \(t)")
        }
    }

    /// The clients in a row's detail line: one stand-in for all of them while hidden, nothing when none is known.
    static func clientParts(_ clients: [String], hideNames: Bool) -> [String] {
        hideNames ? (clients.isEmpty ? [] : [L("Client hidden", "Kunde verborgen")]) : clients
    }

    /// One entry of the menu "Pick my clients"; the stand-in is its place in the list, so the entries stay apart.
    static func clientChoice(_ client: String, at index: Int, hideNames: Bool) -> String {
        hideNames ? L("Client \(index + 1)", "Kunde \(index + 1)") : client
    }

    /// The menu's label once clients are picked.
    static func myClientsLabel(_ mine: [String], hideNames: Bool) -> String {
        let list = hideNames ? "\(mine.count)" : mine.joined(separator: ", ")
        return L("My clients: \(list)", "Meine Kunden: \(list)")
    }

    // MARK: As text

    /// For the shortcut "My approvals": one line per request. With names hidden only the number is said. <partial>: the
    /// read missed something, so there can be more.
    static func text(_ list: [Entry], hideNames: Bool, partial: Bool) -> String {
        var head = list.isEmpty ? L("No pull request waits for your approval.", "Kein Pull Request wartet auf deine Freigabe.")
                                : L("Waiting for your approval: \(list.count).", "Warten auf deine Freigabe: \(list.count).")
        if partial { head += " " + L("Not everything could be read.", "Nicht alles konnte gelesen werden.") }
        if hideNames { return head }
        return ([head] + list.map { "\($0.waiting.pull.repo) #\($0.waiting.pull.number): \($0.waiting.pull.title)" }).joined(separator: "\n")
    }

    // MARK: Order

    /// Age times risk (TeamDaily.sorted): an old or risky request comes first.
    static func sorted(_ list: [Entry], now: Date) -> [Entry] {
        let iso = ISO8601DateFormatter()
        let order = TeamDaily.sorted(list.map {
            TeamDaily.Asking(id: $0.id, waitingSince: $0.waiting.pull.createdAt.flatMap { iso.date(from: $0) },
                             risk: $0.changeClass == .emergency ? 2 : $0.changeClass == .normal ? 1 : 0)
        }, now: now).map(\.id)
        let byId = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { byId[$0] }
    }
}
