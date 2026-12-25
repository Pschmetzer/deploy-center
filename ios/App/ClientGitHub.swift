// Deploy Center for iPhone — The GitHub API client (split from Clients.swift).

import Foundation

// MARK: - GitHub

struct GitHub {
    let http: HTTP
    init(token: String?, session: URLSession = HTTP.defaultSession) {
        // Without a token public repos still work (60 requests an hour); ETags save most of them.
        http = HTTP(base: "https://api.github.com", token: token ?? "",
                    extraHeaders: ["X-GitHub-Api-Version": "2022-11-28"], conditional: true, session: session)
    }

    /// For "Test connection": the login of the token's account.
    func whoami() async throws -> String {
        let u = try await http.get("/user") as? JSON
        return L("Signed in as \(u?.str("login") ?? "?")", "Angemeldet als \(u?.str("login") ?? "?")")
    }

    /// The organizations the token sees (ideas 74 A10); with AccountScope.missingOrgs they explain missing repositories.
    func orgs() async throws -> [String] {
        Self.orgLogins(try await http.get("/user/orgs?per_page=100") as? [JSON])
    }
    static func orgLogins(_ list: [JSON]?) -> [String] { (list ?? []).compactMap { $0.str("login") } }

    /// Whether the token may push to a repository (ideas 74 A36), from `permissions` of /repos/<r>; nil when not sent.
    static func mayPush(_ repo: JSON?) -> Bool? {
        guard let p = repo?["permissions"] as? [String: Any] else { return nil }
        return ProviderRole.githubMayPush(p.compactMapValues { $0 as? Bool })
    }

    /// The scopes of a classic token (`X-OAuth-Scopes`); nil for fine-grained tokens, which send none.
    /// `/rate_limit` does not count against the limit.
    func scopes() async -> [String]? {
        guard let r = try? await http.send("GET", "/rate_limit").response,
              let v = r.value(forHTTPHeaderField: "x-oauth-scopes") else { return nil }
        return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The newest commit of a branch; nil when it cannot be read.
    func head(repo: String, ref: String) async -> String? {
        let ref = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
        return ((try? await http.get("/repos/\(repo)/commits/\(ref)")) as? JSON)?.str("sha")
    }

    /// Head of the branch, and what waits between the live commit and it. `openPRs`: the count for this
    /// repo when it is already known (projects of one repo share it).
    func fill(_ p: inout PhoneProject, openPRs known: (Int, Bool)? = nil) async {
        guard let repo = p.repo, let branch = p.branch else { return }
        // A spent limit is remembered across launches and background runs: no calls until it is free (IDEEN-12 C17).
        if let until = RateGate.until {
            p.fetchError = L("GitHub's rate limit is reached, free again at \(until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))). A GitHub token in Settings raises it.",
                             "Das Abruflimit von GitHub ist erreicht, wieder frei um \(until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))). Ein GitHub-Token in den Einstellungen erhöht es.")
            return
        }
        let ref = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
        do {
            let head = try await http.get("/repos/\(repo)/commits/\(ref)") as? JSON
            p.headSha = head?.str("sha")
            p.headAt = isoDate(head?.str("commit.committer.date"))
            p.headMsg = firstLine(head?.str("commit.message"))
        } catch let e as APIError where e.status == 404 && http.token.isEmpty {
            // GitHub answers a private repo without a token with 404.
            p.fetchError = L("Repository not found. If it is private, add a GitHub token in Settings.",
                             "Repository nicht gefunden. Ist es privat, ein GitHub-Token in den Einstellungen eintragen.")
            return
        } catch let e as APIError where e.status == 404 && !e.rateLimited {
            // The project names this repository, so it exists: a fine-grained token without access answers 404.
            p.fetchError = L("GitHub does not show this repository to your token. Give the token access to \(repo).",
                             "GitHub zeigt deinem Token dieses Repository nicht. Gib dem Token Zugriff auf \(repo).")
            return
        } catch { RateGate.note(error); Self.failed(&p, error); return }
        if let known { p.openPRs = known.0; p.openPRsCapped = known.1 }
        // Only the ones against this branch: pull requests into other branches do not wait for this deploy.
        else if let open = try? await http.get("/repos/\(repo)/pulls?state=open&per_page=100&base=\(Self.queryValue(branch))") as? [JSON] {
            p.openPRs = open.count; p.openPRsCapped = open.count == 100
        }
        guard let live = p.liveSha, let head = p.headSha else { return }
        if live == head { p.pendingCommits = 0; p.pendingPRs = 0; p.pendingPRsAtLeast = false; p.pendingTitles = []; return }
        do {
            let c = try await http.get("/repos/\(repo)/compare/\(live)...\(ref)") as? JSON
            p.pendingCommits = c?.int("ahead_by")
            p.compareStatus = c?.str("status")
            let commits = (c?["commits"] as? [JSON]) ?? []
            // The compare lists at most 250 commits: PRs among older ones are not seen.
            p.pendingCapped = commits.count >= 250
            p.oldestPendingAt = isoDate(commits.first?.str("commit.committer.date"))
            // The oldest come first and one answer holds 250 at most: the newest are on the last page then.
            var newest = commits
            if let total = c?.int("total_commits"), total > commits.count, !commits.isEmpty {
                let last = (total + 99) / 100
                func page(_ n: Int) async -> [JSON] {
                    ((try? await http.get("/repos/\(repo)/compare/\(live)...\(ref)?per_page=100&page=\(n)")) as? JSON)?["commits"] as? [JSON] ?? []
                }
                var tail = await page(last)
                if !tail.isEmpty {
                    if tail.count < 20 && last > 1 { tail = await page(last - 1) + tail }
                    newest = tail
                }
            }
            p.pendingTitles = newest.suffix(20).reversed().compactMap { firstLine($0.str("commit.message")) }
            p.pendingInfo = PendingInfo.parse(c, newest: newest)
            var numbers = Set<Int>(), without: [String] = []
            for m in commits {
                if let n = Self.prNumber(m.str("commit.message") ?? "") { numbers.insert(n) } else if let s = m.str("sha") { without.append(s) }
            }
            var extra = Set<Int>()
            // More than ten commits without a PR number are not looked up one by one: the count is a minimum.
            var atLeast = without.count > 10
            if !without.isEmpty && without.count <= 10 {
                // At most four at a time.
                let http = self.http
                // nil: the lookup failed (rate limit, outage), so that commit's PRs are unknown.
                await withTaskGroup(of: [Int]?.self) { g in
                    var n = 0
                    for s in without {
                        if n >= 4, let found = await g.next() { if let f = found { f.forEach { extra.insert($0) } } else { atLeast = true }; n -= 1 }
                        g.addTask {
                            ((try? await http.get("/repos/\(repo)/commits/\(s)/pulls")) as? [JSON])?.compactMap { $0.int("number") }
                        }
                        n += 1
                    }
                    for await found in g { if let f = found { f.forEach { extra.insert($0) } } else { atLeast = true } }
                }
            }
            p.pendingPRs = numbers.union(extra).count   // a merge commit's branch commits lead back to its own PR
            p.pendingPRsAtLeast = atLeast
        } catch let e as APIError where e.status == 404 || e.message.contains("No common ancestor") {
            p.rewritten = true
        } catch {
            // A rate limit or an outage: say "state unknown", never "0 commits waiting".
            RateGate.note(error)
            Self.failed(&p, error)
        }
    }

    /// The row stands under a Vercel or Render project: the message says that it is GitHub's answer.
    private static func failed(_ p: inout PhoneProject, _ error: Error) {
        p.fetchError = "GitHub: " + explain(error)
        p.githubKeyRejected = (error as? APIError)?.status == 401
    }

    /// A file path inside a URL: a folder name with a space, "?" or "#" must not end the path.
    static func pathValue(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s }

    static func queryValue(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// deploy-center.json (or .deploy-center.json) of a repo's default branch: its bytes, or nil when there is none.
    /// Only read: links and words for SEV1–4 (TeamLinks.swift); the file is never written from here.
    /// A failed read (offline, a limit, a refused token) throws: it is not "there is no file".
    func teamFile(repo: String, rootDirectory: String? = nil) async throws -> Data? {
        for name in TeamFileText.searchPaths(rootDirectory: rootDirectory) {
            let answer: Any?
            do { answer = try await http.get("/repos/\(repo)/contents/\(Self.pathValue(name))") }
            catch let e as APIError where e.status == 404 && !e.rateLimited { continue }
            guard let d = answer as? JSON, d.str("encoding") == "base64", let b64 = d.str("content") else { continue }
            if let data = Data(base64Encoded: b64.replacingOccurrences(of: "\n", with: ""), options: .ignoreUnknownCharacters) { return data }
        }
        return nil
    }

    /// The open critical and high Dependabot alerts and the open secret and code scanning alerts, counted (never their
    /// content). One page of Dependabot's is enough to know whether there are any. nil: not known (no token, no right
    /// to read them, alerts off, no answer), unless an open secret was found: that counts without Dependabot too.
    func alerts(repo: String) async -> SupplyChain.Alerts? {
        guard !http.token.isEmpty, RateGate.until == nil else { return nil }
        let list = try? await http.get("/repos/\(repo)/dependabot/alerts?state=open&severity=critical,high&per_page=100") as? [JSON]
        let secrets = await secretCount(repo: repo)
        guard list != nil || (secrets ?? 0) > 0 else { return nil }
        var alerts = SupplyChain.count(dependabot: list ?? [])
        alerts.secrets = secrets
        alerts.code = await counted { try await http.get("/repos/\(repo)/code-scanning/alerts?state=open&per_page=100&page=\($0)") }
        return alerts
    }

    /// Only the number: GitHub is asked to leave the secrets out (`hide_secret`), and the answer is not kept for ETags.
    private func secretCount(repo: String) async -> Int? {
        var http = self.http
        http.conditional = false
        return await counted { try await http.get("/repos/\(repo)/secret-scanning/alerts?state=open&hide_secret=true&per_page=100&page=\($0)") }
    }

    /// How many entries a list has over its pages of 100, at most ten of them. nil: a page could not be read
    /// (scanning not set up, no right to read it, no answer), so the number is not known.
    private func counted(_ page: (Int) async throws -> Any) async -> Int? {
        var total = 0
        for n in 1...10 {
            guard RateGate.until == nil else { return nil }
            do {
                guard let list = try await page(n) as? [Any] else { return nil }
                total += list.count
                if list.count < 100 { break }
            } catch {
                RateGate.note(error)
                return nil
            }
        }
        return total
    }

    /// Whether the release files built from a commit are attested (`SupplyChain.attested`). GitHub looks attestations up
    /// by a file's digest, and the hosts name none for their builds: so the files of the releases tagged at that commit
    /// are asked. nil: no token, or no such file, so there is nothing to say.
    func attested(repo: String, sha: String) async -> SupplyChain.Attested? {
        guard !http.token.isEmpty, RateGate.until == nil,
              let tags = try? await http.get("/repos/\(repo)/tags?per_page=100") as? [JSON] else { return nil }
        var digests: [String] = []
        for tag in tags.filter({ $0.str("commit.sha") == sha }).compactMap({ $0.str("name") }).prefix(3) {
            let name = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
            let release = try? await http.get("/repos/\(repo)/releases/tags/\(name)") as? JSON
            digests += SupplyChain.buildDigests(release?["assets"] as? [JSON] ?? [])
        }
        guard !digests.isEmpty else { return nil }
        var found: [SupplyChain.Attested] = []
        for digest in digests.prefix(10) {
            do {
                let json = try await http.send("GET", "/repos/\(repo)/attestations/\(digest)").json
                found.append(SupplyChain.attested(status: 200, body: try? JSONSerialization.data(withJSONObject: json)))
            } catch {
                RateGate.note(error)
                found.append(SupplyChain.attested(status: (error as? APIError)?.status, body: nil))
            }
        }
        // More files than are asked: the ones left out are not known.
        if digests.count > 10 { found.append(.unknown) }
        return SupplyChain.combined(found)
    }

    /// The tags on a commit and whether each is signed (at most three). nil: not known (no token, no answer).
    func tags(repo: String, sha: String) async -> SupplyChain.TagCheck? {
        guard !http.token.isEmpty, RateGate.until == nil else { return nil }
        let list: [JSON]
        do {
            guard let l = try await http.get("/repos/\(repo)/tags?per_page=100") as? [JSON] else { return nil }
            list = l
        } catch { RateGate.note(error); return nil }
        if list.isEmpty { return .noTags }
        let names = SupplyChain.tagNames(at: sha, in: list)
        if names.isEmpty { return .noneOnCommit(partial: list.count == 100) }
        var out: [SupplyChain.Tag] = []
        for name in names.prefix(3) {
            let ref = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            var signature = SupplyChain.TagSignature.unknown
            if let o = SupplyChain.tagObject((try? await http.get("/repos/\(repo)/git/ref/tags/\(ref)")) as? JSON) {
                if o.annotated { signature = SupplyChain.tagSignature((try? await http.get("/repos/\(repo)/git/tags/\(o.sha)")) as? JSON) }
                else { signature = .lightweight }
            }
            out.append(.init(name: name, signature: signature))
        }
        return .tags(out)
    }

    /// The open pull requests against the deployed branch, newest first. With a token, the checks of the first ten.
    func openPulls(repo: String, branch: String) async throws -> [OpenPull] {
        let list = (try await http.get("/repos/\(repo)/pulls?state=open&per_page=50&base=\(Self.queryValue(branch))") as? [JSON]) ?? []
        var out: [OpenPull] = list.compactMap(Self.pull)
        guard !http.token.isEmpty else { return out }
        // At most four pull requests at a time, as in fill().
        let api = self
        await withTaskGroup(of: (Int, OpenPull.Checks?).self) { g in
            var n = 0
            for i in out.indices.prefix(10) {
                guard let sha = out[i].sha else { continue }
                if n >= 4, let done = await g.next() { out[done.0].checks = done.1; n -= 1 }
                g.addTask { (i, await api.checks(repo: repo, sha: sha)) }
                n += 1
            }
            for await done in g { out[done.0].checks = done.1 }
        }
        return out
    }

    /// One entry of GitHub's pull request list; nil without a number. Links only to github.com.
    static func pull(_ d: JSON) -> OpenPull? {
        guard let n = d.int("number") else { return nil }
        let link = d.str("html_url").flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil }
        return OpenPull(number: n, title: LogMask.mask(d.str("title") ?? "") ?? "", author: d.str("user.login") ?? "?",
                        draft: d["draft"] as? Bool ?? false, url: link, sha: d.str("head.sha"), createdAt: isoDate(d.str("created_at")))
    }

    /// Check runs and commit statuses together; nil when there are none or they cannot be read.
    func checks(repo: String, sha: String) async -> OpenPull.Checks? {
        let runs = ((try? await http.get("/repos/\(repo)/commits/\(sha)/check-runs?per_page=100")) as? JSON)?["check_runs"] as? [JSON] ?? []
        var states = runs.map { r -> OpenPull.Checks in
            if r.str("status") != "completed" { return .running }
            return ["success", "neutral", "skipped"].contains(r.str("conclusion") ?? "") ? .passed : .failed
        }
        let status = (try? await http.get("/repos/\(repo)/commits/\(sha)/status")) as? JSON
        if (status?.int("total_count") ?? 0) > 0, let s = status?.str("state") {
            states.append(s == "success" ? .passed : s == "pending" ? .running : .failed)
        }
        return states.contains(.failed) ? .failed : states.contains(.running) ? .running : states.first
    }

    /// "(#12)" from a squash merge, else "Merge pull request #12". The subject line only: the body names issues too.
    static func prNumber(_ full: String) -> Int? {
        let message = firstLine(full) ?? ""
        for pattern in [#"\(#(\d+)\)"#, #"Merge pull request #(\d+)"#] {
            if let r = message.range(of: pattern, options: .regularExpression) {
                let digits = message[r].filter(\.isNumber)
                if let n = Int(digits) { return n }
            }
        }
        return nil
    }
}

// MARK: - Approvals of a commit (ApprovalFetch.swift reads them through these calls)

extension GitHub: ApprovalSource {
    var hasToken: Bool { !http.token.isEmpty }

    /// One read as an answer: the JSON, a status that is not 2xx, or why there was none. A spent limit is remembered
    /// (RateGate) and asks nothing until it is free again.
    private func answer(_ path: () async throws -> Any) async -> GitHubAnswer {
        if let until = RateGate.until { return .rateLimited(until) }
        do { return .ok(try await path()) }
        catch let e as APIError {
            RateGate.note(e)
            if e.rateLimited || e.status == 429 { return .rateLimited(e.retryAt) }
            return e.status == 0 ? .failed(e.message) : .status(e.status)
        } catch let e as URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .timedOut, .cannotConnectToHost, .dnsLookupFailed: return .offline
            default: return .failed(e.localizedDescription)
            }
        } catch { return .failed(error.localizedDescription) }
    }

    /// The teams of the token's account (needs read:org), for the approvals list (ApprovalInbox.swift).
    /// The organizations of the token's account with the role there (needs read:org), for "Who am I where".
    func orgMemberships() async -> GitHubAnswer { await answer { try await http.get("/user/memberships/orgs?per_page=100") } }
    func userTeams() async -> GitHubAnswer { await answer { try await http.get("/user/teams?per_page=100") } }
    func openPullRequests(repo: String) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)/pulls?state=open&per_page=100") } }
    func pullFiles(repo: String, number: Int) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)/pulls/\(number)/files?per_page=100") } }
    func login() async -> GitHubAnswer { await answer { try await http.get("/user") } }
    func contents(repo: String, name: String) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)/contents/\(Self.pathValue(name))") } }
    func repository(repo: String) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)") } }
    func commitPulls(repo: String, sha: String) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)/commits/\(sha)/pulls") } }
    func reviews(repo: String, number: Int, page: Int) async -> GitHubAnswer {
        await answer { try await http.get("/repos/\(repo)/pulls/\(number)/reviews?per_page=100&page=\(page)") }
    }
    func openIssues(repo: String, page: Int) async -> GitHubAnswer {
        await answer { try await http.get("/repos/\(repo)/issues?state=open&per_page=100&page=\(page)") }
    }
    func events(repo: String, number: Int, page: Int) async -> GitHubAnswer {
        await answer { try await http.get("/repos/\(repo)/issues/\(number)/events?per_page=100&page=\(page)") }
    }
    func commit(repo: String, sha: String) async -> GitHubAnswer { await answer { try await http.get("/repos/\(repo)/commits/\(sha)") } }
    func permission(repo: String, login: String) async -> GitHubAnswer {
        await answer { try await http.get("/repos/\(repo)/collaborators/\(Self.pathPart(login))/permission") }
    }
    func member(org: String, login: String) async -> GitHubAnswer {
        await answer { try await http.get("/orgs/\(Self.pathPart(org))/members/\(Self.pathPart(login))") }
    }

    /// A login or organization in a path: GitHub's logins are letters, digits and hyphens; anything else is encoded.
    static func pathPart(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-"))) ?? s }
}
