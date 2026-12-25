// Deploy Center — After going live: does the site answer, its certificate and text, and the watch for a while.
// The stored state (siteTexts, lastCodes, responseTimes, watches) is in Store.swift.

import SwiftUI
import Network

extension Store {
    /// The site's certificate after going live (FEA-085): a word when it ends within two weeks,
    /// once a day per project. Platforms renew their own certificates; a custom one may not be.
    /// Once a day every https site, so a certificate of a project not deployed for long is noticed too.
    func checkCertificatesDaily() async {
        let d = UserDefaults.standard, today = localDay()
        if Bundle.main.bundleIdentifier != nil { Self.staleDayMarks(d.dictionaryRepresentation(), today: today).forEach(d.removeObject(forKey:)) }
        guard Bundle.main.bundleIdentifier != nil, !Demo.on, d.string(forKey: "certDailyCheck") != today, !allItems.isEmpty else { return }
        d.set(today, forKey: "certDailyCheck")
        for i in allItems where !isHidden(i) {
            if let u = i.link.flatMap(URL.init(string:)) { await checkCertificate(i, u) }
        }
    }
    /// The "already said today" marks of a project (certificate, budget) that are of an earlier day: they no
    /// longer hold anything back, and for a deleted project they would stay forever.
    nonisolated static func staleDayMarks(_ all: [String: Any], today: String) -> [String] {
        all.compactMap { key, value in
            ["certWarned.", "budgetAlarm|", "budgetOverAlarm|"].contains { key.hasPrefix($0) } && value as? String != today ? key : nil
        }
    }
    private func checkCertificate(_ item: Item, _ url: URL) async {
        guard url.scheme == "https", let end = await CertificateProbe.expiry(url) else { return }
        SiteHistory.noteCertificate(Self.key(item), ends: end)
        guard let days = Self.certificateWarning(expires: end) else { return }
        let d = UserDefaults.standard, k = "certWarned." + Self.key(item), today = localDay()
        guard d.string(forKey: k) != today else { return }
        d.set(today, forKey: k)
        // Expired only when the end has passed: under a day left rounds down to 0 but is still valid.
        say(end <= Date() ? L("\(item.name): the certificate has expired", "\(item.name): das Zertifikat ist abgelaufen")
            : days <= 0 ? L("\(item.name): the certificate ends today", "\(item.name): das Zertifikat endet heute")
                      : L("\(item.name): the certificate ends in \(days) \(days == 1 ? "day" : "days")", "\(item.name): das Zertifikat endet in \(days) \(days == 1 ? "Tag" : "Tagen")"),
            (url.host ?? "") + " – " + uiDate(end), ok: false)
    }
    /// Days left when they are 14 or fewer (0: under a day, or expired; the caller compares the end with now); nil otherwise.
    nonisolated static func certificateWarning(expires: Date, now: Date = Date()) -> Int? {
        let days = Int((expires.timeIntervalSince(now) / 86_400).rounded(.down))
        return days <= 14 ? days : nil
    }

    func siteText(_ i: Item) -> String { siteTexts[Self.key(i)] ?? "" }
    func setSiteText(_ i: Item, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        siteTexts[Self.key(i)] = t.isEmpty ? nil : t
        UserDefaults.standard.set(siteTexts, forKey: "siteTexts")
    }
    /// Case and runs of spaces aside, as a person reads the page.
    nonisolated static func pageHas(_ body: String, _ text: String) -> Bool {
        func fold(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        let t = fold(text)
        return t.isEmpty || fold(body).contains(t)
    }
    /// The page's first 512 KB as text, nil when nothing answered.
    nonisolated static func pageText(_ url: URL) async -> String? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("DeployCenter (post-deploy check)", forHTTPHeaderField: "User-Agent")
        guard let (bytes, _) = try? await probeSession.bytes(for: req, delegate: PublicRedirectDelegate()) else { return nil }
        defer { bytes.task.cancel() }
        var data = Data()
        var chunk = [UInt8](); chunk.reserveCapacity(4096)
        let limit = 512 * 1024
        do {
            for try await b in bytes {
                chunk.append(b)
                if chunk.count >= 4096 { data.append(contentsOf: chunk); chunk.removeAll(keepingCapacity: true) }
                if data.count + chunk.count >= limit { break }
            }
        } catch { return nil }
        data.append(contentsOf: chunk)
        return String(decoding: data.prefix(limit), as: UTF8.self)
    }
    /// "/health", with a leading slash; spaces and other characters a URL cannot hold are encoded,
    /// so the check after going live is not silently skipped.
    nonisolated static func cleanPath(_ path: String) -> String? {
        let t = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let slashed = t.hasPrefix("/") ? t : "/" + t
        // "/health?check=1": the query is not part of the path and must not become %3F.
        let parts = slashed.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        func enc(_ s: String, _ allowed: CharacterSet) -> String { s.removingPercentEncoding.flatMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) } ?? s }
        let path = enc(parts[0], .urlPathAllowed)
        guard parts.count > 1 else { return path }
        return path + "?" + enc(parts[1], .urlQueryAllowed)
    }

    /// What the check after going live makes of an answer.
    enum SiteVerdict: Equatable {
        case fine            // it answers (2xx/3xx), or answers but is protected or rate-limited
        case broken          // 5xx, or no answer while the network works: may roll back
        case unreachable     // no answer and this Mac seems offline: warn only, never roll back
        case odd             // another 4xx (a wrong path, say): warn only
    }
    /// `networkUp` is the answer of a second, well-known address when the site gave none.
    nonisolated static func siteVerdict(code: Int?, networkUp: Bool) -> SiteVerdict {
        guard let c = code else { return networkUp ? .broken : .unreachable }
        // 401/403: protected (Deployment Protection, a login). 429: bot protection or a rate limit.
        if c < 400 || c == 401 || c == 403 || c == 429 { return .fine }
        return c >= 500 ? .broken : .odd
    }

    /// A page that answered below 400 and now says 401/403: a wrong env variable or a WAF rule after the deploy.
    nonisolated static func accessLost(before: Int?, now: Int) -> Bool {
        guard let b = before, b < 400 else { return false }
        return now == 401 || now == 403
    }
    /// What the next answer is compared with. A 429 says nothing about access, so the answer before it stays.
    nonisolated static func accessBaseline(before: Int?, now: Int) -> Int? { now == 429 ? before : now }
    private func noteAccessChange(_ item: Item, _ code: Int, url: URL) {
        let k = Self.key(item), seen = k + "|" + url.absoluteString   // per address: a new check path is no change
        defer { lastCodes[seen] = Self.accessBaseline(before: lastCodes[seen], now: code) }
        guard Self.accessLost(before: lastCodes[seen], now: code) else { return }
        say(L("\(item.name) now answers \(code)", "\(item.name) antwortet jetzt mit \(code)"),
            L("It answered fine before. Check the environment variables and any firewall or protection rule.",
              "Vorher antwortete die Seite normal. Umgebungsvariablen und Firewall- oder Schutzregeln prüfen."), ok: false,
            project: item.name, key: k)
    }

    /// No cache: the check must see what the site says now, not a stored answer.
    nonisolated private static let probeSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// A HEAD answer is taken only when all is well: some servers answer HEAD with 404 or 405 for a page that is fine,
    /// so everything else is asked again with GET, which decides.
    nonisolated static func headSettles(code: Int?) -> Bool { code.map { $0 < 400 } ?? false }

    /// Tests: what an address answers instead of the network, and the wait between two questions.
    nonisolated(unsafe) static var probeFake: (@Sendable (URL) -> Int)?
    nonisolated(unsafe) static var siteNanos: UInt64?

    /// The HTTP status of an address (nil when nothing answered) and where the redirects ended. `light` asks with HEAD
    /// first: page view counters do not count it (the watch asks every minute).
    nonisolated static func probe(_ url: URL, timeout: TimeInterval, light: Bool = false) async -> (code: Int?, final: URL?) {
        if let fake = probeFake { return (fake(url), url) }
        if light {
            let head = await probe(url, timeout: timeout, method: "HEAD")
            if headSettles(code: head.code) { return head }
        }
        return await probe(url, timeout: timeout, method: "GET")
    }
    nonisolated private static func probe(_ url: URL, timeout: TimeInterval, method: String) async -> (code: Int?, final: URL?) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("DeployCenter (post-deploy check)", forHTTPHeaderField: "User-Agent")
        // Only the status is needed: stop reading once the headers are in.
        guard let (bytes, resp) = try? await probeSession.bytes(for: req, delegate: PublicRedirectDelegate()) else { return (nil, nil) }
        bytes.task.cancel()
        return ((resp as? HTTPURLResponse)?.statusCode, resp.url)
    }

    /// Where a redirect ended: nothing to say, another host, or a login or maintenance page.
    enum Landing: Equatable { case expected, otherHost(String), gate(String) }
    /// "www." aside, the host should be the one asked for. A path like /login or /maintenance that the
    /// asked address does not have answers 200 too, but is not the site.
    nonisolated static func landing(asked: URL, final: URL?) -> Landing {
        guard let final, let to = final.host?.lowercased(), let from = asked.host?.lowercased() else { return .expected }
        func bare(_ h: String) -> String { h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }
        func gated(_ u: URL) -> Bool {
            u.pathComponents.contains { ["login", "signin", "sign-in", "sso", "maintenance"].contains($0.lowercased()) }
        }
        if gated(final), !gated(asked) { return .gate(to + final.path) }
        return bare(to) == bare(from) ? .expected : .otherHost(to)
    }

    private static let landingKey = "redirectHosts"
    /// A login or maintenance page is said after every deploy; another host only when it is new for this
    /// address (a redirect to the own domain is normal). Never a reason to roll back.
    private func noteLanding(_ item: Item, _ url: URL, _ final: URL?) {
        let d = UserDefaults.standard, k = Self.key(item) + "|" + url.absoluteString
        var seen = d.dictionary(forKey: Self.landingKey) as? [String: String] ?? [:]
        let before = seen[k]
        let target: String, repeated: Bool
        switch Self.landing(asked: url, final: final) {
        case .expected:
            seen[k] = nil; d.set(seen, forKey: Self.landingKey)
            return
        case .otherHost(let h): target = h; repeated = before == h
        case .gate(let p): target = p; repeated = false
        }
        seen[k] = target; d.set(seen, forKey: Self.landingKey)
        guard !repeated else { return }
        // A notice, not a failure: no key, so no failure note, no reminder and no task trigger.
        say(L("\(item.name) is live, but redirects elsewhere", "\(item.name) ist live, leitet aber woandershin"),
            Self.landingText(asked: url, target: target), ok: true, project: item.name, row: Self.key(item))
    }
    /// "asked → where it ended"; in demo mode the foreign target is a stand-in.
    nonisolated static func landingText(asked: URL, target: String) -> String { asked.absoluteString + " → " + Demo.mask(target) }

    /// "Check the site now" from a row's menu: one request, the answer in a note. Looks only: it never rolls back.
    func checkSiteNow(_ item: Item) async {
        guard let link = item.link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let key = Self.key(item)
        // One question at a time per project.
        guard !checkingSite.contains(key) else { return }
        checkingSite.insert(key)
        defer { checkingSite.remove(key) }
        show(Toast(text: L("\(Demo.mask(item.name)) is being checked …", "\(Demo.mask(item.name)) wird geprüft …"), ok: true))
        // The same addresses the check after a deploy asks; the first that does not answer well is the answer.
        var asked = url, code: Int?, final: URL?, fine = false, ms = 0
        for next in Self.checkLinks(link, healthPaths(item)).compactMap(URL.init(string:)) {
            asked = next
            let t0 = Date()
            (code, final) = await Self.probe(next, timeout: 20)
            ms = Int(Date().timeIntervalSince(t0) * 1000)
            fine = code != nil && Self.siteVerdict(code: code, networkUp: true) == .fine
            if !fine { break }
        }
        let name = Demo.mask(item.name)
        // No answer and no other site answers either: this Mac is offline, which says nothing about the site.
        if code == nil, !(await Self.networkUp()) {
            show(Toast(text: L("This Mac cannot reach the network, \(name) was not checked", "Dieser Mac erreicht das Netz nicht, \(name) wurde nicht geprüft"), ok: false))
            return
        }
        var text = code.map { fine ? L("\(name) answers \($0) in \(ms) ms", "\(name) antwortet mit \($0) in \(ms) ms")
                                   : L("\(name) answers \($0)", "\(name) antwortet mit \($0)") }
                   ?? L("\(name) does not answer", "\(name) antwortet nicht")
        let away: String?
        switch Self.landing(asked: asked, final: final) {
        case .expected: away = nil
        case .otherHost(let h), .gate(let h): away = h
        }
        if let away { text += L(", after a redirect to \(Demo.mask(away))", ", nach Weiterleitung auf \(Demo.mask(away))") }
        let want = siteText(item)
        var lacks = false
        if fine, !want.isEmpty {
            if let rule = SiteHistory.jsonRule(want) { lacks = !SiteHistory.jsonHolds(await Self.pageText(asked) ?? "", path: rule.path, want: rule.want) }
            else if let body = await Self.pageText(url) { lacks = !Self.pageHas(body, want) }
            if lacks { text += L(", but its text is missing", ", aber der Text fehlt") }
        }
        show(Toast(text: text, ok: fine && away == nil && !lacks))
    }

    /// An address as notifications and messages show it: a query may hold a key.
    nonisolated static func shownAddress(_ link: String) -> String {
        guard var c = URLComponents(string: link), c.query != nil else { return link }
        c.query = nil
        return (c.string ?? "") + "?…"
    }

    /// What could not be reached while this Mac seemed offline is asked again once it is back (never rolls back).
    func recheckUnreached() async {
        let due = unreachedSites
        unreachedSites = [:]
        for (item, link) in due.values { await checkSite(item, [link], mayRollBack: false) }
    }

    /// "Save and check now" in the after-deploy check: every address once, status and time in one note.
    func checkPathsNow(_ item: Item) async {
        guard let link = item.link else { show(Toast(text: L("No address to check", "Keine Adresse zum Prüfen"), ok: false)); return }
        var parts: [String] = [], allFine = true
        for address in Self.checkLinks(link, healthPaths(item)) {
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
            let t0 = Date()
            let (code, _) = await Self.probe(url, timeout: 20)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            allFine = allFine && code != nil && Self.siteVerdict(code: code, networkUp: true) == .fine
            let path = url.path.isEmpty ? "/" : url.path
            parts.append(path + ": " + (code.map { "\($0), \(ms) ms" } ?? L("no answer", "keine Antwort")))
        }
        show(Toast(text: Demo.mask(item.name) + " — " + parts.joined(separator: " · "), ok: allFine && !parts.isEmpty))
    }

    /// A finished preview answers like a live deploy should: the same verdict, a warning only (a preview
    /// is not live, so nothing is rolled back). Previews are often protected: 401/403 count as fine.
    func checkPreview(_ item: Item, _ link: String) async {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        var code: Int?
        for attempt in 0..<3 {
            code = await Self.probe(url, timeout: 20).code
            if Self.siteVerdict(code: code, networkUp: true) != .broken { break }
            if attempt < 2 { try? await Task.sleep(nanoseconds: Self.siteNanos ?? 6_000_000_000) }
        }
        guard Self.siteVerdict(code: code, networkUp: true) == .broken else { return }
        say(L("\(item.name): the preview does not answer", "\(item.name): die Vorschau antwortet nicht"),
            (code.map { "HTTP \($0) — " } ?? "") + Self.shownAddress(link), ok: false, project: item.name, key: Self.key(item))
    }

    /// A broken answer after a deploy joins `deploys live-errors`, so its "fix" switch can hand it to Claude like an
    /// error from the log; `code` nil: the address is fine again. No answer at all is not sent: that may be this Mac.
    func noteCheckError(_ item: Item, _ url: URL, _ code: Int?) {
        guard !Demo.on else { return }
        let path = url.path.isEmpty ? "/" : url.path
        let args = ["live-errors", "check", "\(item.platform.cli):\(item.name)", path, code.map(String.init) ?? "ok"]
        Task { _ = try? await Tool.run(args, timeout: 60) }
    }

    /// The picture is of the site itself: a health path only answers "ok" or JSON. Pure.
    nonisolated static func shotURL(_ link: String?, checked: URL) -> URL { link.flatMap(URL.init(string:)) ?? checked }

    /// After going live: every address in turn; the first is timed and watched.
    func checkSite(_ item: Item, _ links: [String], mayRollBack: Bool) async {
        // Every address is asked, also after one failed (its warning is its own), all at once: each
        // may take three tries of 20 s. The first one's answer time is kept.
        let asked = links.enumerated().compactMap { n, link in URL(string: link).map { (n: n, link: link, url: $0) } }
        let fine = await withTaskGroup(of: (Int, Bool).self) { group in
            for a in asked {
                group.addTask { @MainActor in (a.n, await self.checkSite(item, a.link, a.url, mayRollBack: mayRollBack, timed: a.n == asked.first?.n)) }
            }
            var ok: Set<Int> = []
            for await (n, good) in group where good { ok.insert(n) }
            return ok
        }
        guard let url = asked.first(where: { fine.contains($0.n) })?.url else { return }
        watch(item, url, mayRollBack: mayRollBack)
        await checkCertificate(item, url)
        // Beside the checks, not before them: a picture takes a while.
        let shotKey = Self.key(item)
        let shot = Self.shotURL(item.link, checked: url)
        Task { await SiteShot.take(shot, project: shotKey) }
        // The text is a person's words on the front page, not in /health's JSON.
        let want = siteText(item)
        if let rule = SiteHistory.jsonRule(want) {
            // "status == ok": read from what the checked address (the health path) answers.
            var answer = await Self.pageText(url) ?? ""
            for _ in 0..<2 where !SiteHistory.jsonHolds(answer, path: rule.path, want: rule.want) {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                answer = await Self.pageText(url) ?? answer
            }
            guard !SiteHistory.jsonHolds(answer, path: rule.path, want: rule.want) else { return }
            say(L("\(item.name) is live, but the answer lacks \(want)", "\(item.name) ist live, aber in der Antwort fehlt \(want)"),
                Self.shownAddress(url.absoluteString), ok: false, project: item.name, key: Self.key(item))
            return
        }
        guard !want.isEmpty, let page = item.link.flatMap(URL.init(string:)),
              var body = await Self.pageText(page) else { return }
        // A CDN may still hand out the old page: asked again twice before saying anything.
        for _ in 0..<2 where !Self.pageHas(body, want) {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            body = await Self.pageText(page) ?? body
        }
        guard !Self.pageHas(body, want) else { return }
        say(L("\(item.name) is live, but the page lacks its text", "\(item.name) ist live, aber der Seite fehlt ihr Text"),
            L("Not found: ", "Nicht gefunden: ") + "\u{201C}\(want)\u{201D} – " + Self.shownAddress(page.absoluteString), ok: false,
            project: item.name, key: Self.key(item))
    }

    /// One address: does it answer? A deploy can be "ready" and the page still broken. False when it
    /// warned or rolls back.
    private func checkSite(_ item: Item, _ link: String, _ url: URL, mayRollBack: Bool, timed: Bool) async -> Bool {
        let name = item.name
        var code: Int?
        // A fresh Render service can answer 502/503 for a few seconds: ask up to three times.
        for attempt in 0..<3 {
            let t0 = Date()
            let answer = await Self.probe(url, timeout: 20)
            code = answer.code
            if Self.siteVerdict(code: code, networkUp: true) == .fine {
                noteLanding(item, url, answer.final)
                // Every address keeps its own last status; only the first is timed and watched.
                if let c = code { noteAccessChange(item, c, url: url) }
                if timed {
                    var took = Date().timeIntervalSince(t0)
                    // The first request after a deploy often pays a cold start: ask again before calling it slower.
                    if let before = Self.median(answerTimes(Self.key(item))), Self.slower(before: before, after: took) {
                        let t1 = Date()
                        if Self.siteVerdict(code: await Self.probe(url, timeout: 20).code, networkUp: true) == .fine { took = min(took, Date().timeIntervalSince(t1)) }
                    }
                    noteResponseTime(item, took); SiteLog.note(Self.key(item), up: true, code: code, ms: Int(took * 1000))
                }
                noteCheckError(item, url, nil)
                return true
            }
            // A 4xx is an answer (a wrong path, say): asking again will not change it.
            if Self.siteVerdict(code: code, networkUp: true) == .odd { break }
            if attempt < 2 { try? await Task.sleep(nanoseconds: Self.siteNanos ?? 6_000_000_000) }
        }
        // No answer at all: is it the site, or this Mac (offline, DNS, a VPN switching)? A second,
        // well-known address decides; production is never rolled back for the Mac's own network.
        var networkUp = true
        if code == nil { networkUp = await Self.networkUp() }
        let verdict = Self.siteVerdict(code: code, networkUp: networkUp)
        if verdict == .fine { return true }
        if verdict == .broken {
            SiteLog.note(Self.key(item), up: false, code: code)
            if code != nil { noteCheckError(item, url, code) }
        }
        // A 404 may only be a wrong path, so it is not rolled back.
        if verdict == .broken, mayRollBack, rollsBack(item) { countDownToRollback(item, link, code); return false }
        if verdict == .unreachable {
            unreachedSites[Self.key(item) + " " + link] = (item, link)
            say(L("\(name) is live, but this Mac cannot reach it", "\(name) ist live, aber dieser Mac erreicht die Seite nicht"),
                L("The network seems down here; nothing was rolled back. ", "Hier scheint das Netz weg; es wurde nichts zurückgerollt. ") + Self.shownAddress(link), ok: false)
            return false
        }
        say(L("\(name) is live, but the site answers \(code.map(String.init) ?? "nothing")",
              "\(name) ist live, aber die Seite antwortet mit \(code.map(String.init) ?? "nichts")"), Self.shownAddress(link), ok: false,
            project: name, key: Self.key(item), rollBack: verdict == .broken)   // a 404 may be a wrong path: no rollback offer
        return false
    }

    // MARK: After the first check: the answer time against the last deploy's, and a watch for a while

    /// This run's last answer times; after a restart, the ones the site log kept, so there is a baseline at once.
    private func answerTimes(_ k: String) -> [TimeInterval] {
        responseTimes[k] ?? Array(SiteLog.checks(k).compactMap { c in c.ok ? c.ms.map { Double($0) / 1000 } : nil }.suffix(5))
    }

    private func noteResponseTime(_ item: Item, _ t: TimeInterval) {
        let k = Self.key(item)
        // Against the median of the last five: one odd measurement before does not decide.
        let earlier = answerTimes(k)
        let before = Self.median(earlier)
        responseTimes[k] = Array((earlier + [t]).suffix(5))
        if let b = before, Self.slower(before: b, after: t) {
            say(L("\(item.name) answers slower since this deploy", "\(item.name) antwortet seit diesem Deploy langsamer"),
                L("\(Int(b * 1000)) ms before, \(Int(t * 1000)) ms now", "vorher \(Int(b * 1000)) ms, jetzt \(Int(t * 1000)) ms"), ok: false)
        }
    }
    nonisolated static func median(_ v: [TimeInterval]) -> TimeInterval? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    /// Twice as slow and at least half a second more: worth a word, not every jitter.
    nonisolated static func slower(before: TimeInterval, after: TimeInterval) -> Bool { after > before * 2 && after - before > 0.5 }

    /// Settings → Deploy: ask the site again every minute for this long after it went live (0 = once).
    static var watchMinutes: Int { UserDefaults.standard.integer(forKey: "watchMinutes") }
    /// Two failed answers in a row count, one alone may be a blip.
    nonisolated static func watchFails(_ verdicts: [SiteVerdict]) -> Bool {
        verdicts.count >= 2 && verdicts.suffix(2).allSatisfy { $0 == .broken }
    }
    private func watch(_ item: Item, _ url: URL, mayRollBack: Bool, until resumeUntil: Date? = nil) {
        let minutes = Self.watchMinutes, key = Self.key(item)
        guard minutes > 0 else { return }
        watches[key]?.cancel()
        let deadline = resumeUntil ?? Date().addingTimeInterval(Double(minutes) * 60)
        // The end time is kept, so a restart of the app picks the watch up again (resumeWatches), without an automatic rollback.
        storeWatch(key, url: url, until: deadline)
        watches[key] = Task { [weak self] in
            var seen: [SiteVerdict] = []
            // Wall-clock deadline: a Mac that slept or a slow probe does not stretch the watch.
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: Self.siteNanos ?? 60_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // A new deploy of the row is checked on its own.
                if self.itemNow(item)?.state.isActive == true { self.endWatch(key); return }
                let t0 = Date()
                let code = await Self.probe(url, timeout: 20, light: true).code
                let took = Int(Date().timeIntervalSince(t0) * 1000)
                let up = code != nil ? true : await Self.networkUp()
                let v = Self.siteVerdict(code: code, networkUp: up)
                if let c = code { self.noteAccessChange(item, c, url: url) }
                seen.append(v)
                if v == .fine || v == .broken { SiteLog.note(key, up: v == .fine, code: code, ms: code == nil ? nil : took) }
                guard Self.watchFails(seen) else { continue }
                if code != nil { self.noteCheckError(item, url, code) }
                self.endWatch(key)
                if mayRollBack, self.rollsBack(item) { self.countDownToRollback(item, url.absoluteString, code); return }
                self.say(L("\(item.name) stopped answering after the deploy", "\(item.name) antwortet nach dem Deploy nicht mehr richtig"),
                         Self.shownAddress(url.absoluteString) + " → " + (code.map(String.init) ?? L("no answer", "keine Antwort")), ok: false,
                         project: item.name, key: Self.key(item), rollBack: true)
                return
            }
            self?.endWatch(key)
        }
    }
    private static let watchStateKey = "watchState"
    private func storeWatch(_ key: String, url: URL, until: Date) {
        var d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        d = d.filter { $0.value["until"] ?? 0 > Date().timeIntervalSince1970 }   // done ones go
        UserDefaults.standard.set(d.merging([key: ["until": until.timeIntervalSince1970]]) { _, n in n }, forKey: Self.watchStateKey)
        UserDefaults.standard.set((UserDefaults.standard.dictionary(forKey: Self.watchStateKey + "URL") ?? [:]).merging([key: url.absoluteString]) { _, n in n }, forKey: Self.watchStateKey + "URL")
    }
    private func endWatch(_ key: String) {
        watches[key] = nil
        var d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        d[key] = nil; UserDefaults.standard.set(d, forKey: Self.watchStateKey)
        // The address goes with it, else that table only grows.
        var urls = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey + "URL") as? [String: String]) ?? [:]
        urls[key] = nil; UserDefaults.standard.set(urls, forKey: Self.watchStateKey + "URL")
    }
    /// After a start: watches that were running when the app ended go on until their end time. Never with an automatic rollback.
    func resumeWatches() {
        let d = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey) as? [String: [String: Double]]) ?? [:]
        let urls = (UserDefaults.standard.dictionary(forKey: Self.watchStateKey + "URL") as? [String: String]) ?? [:]
        for (key, v) in d {
            guard watches[key] == nil, let t = v["until"], t > Date().timeIntervalSince1970, let u = urls[key].flatMap(URL.init(string:)), let item = item(key: key), Self.watchMinutes > 0 else { continue }
            watch(item, u, mayRollBack: false, until: Date(timeIntervalSince1970: t))
        }
    }
    /// Is this Mac online? First the system's own path monitor, then, behind a path that looks fine,
    /// Apple's captive portal page (the one macOS itself asks; the site's address is not sent): a hotel
    /// Wi-Fi before its login has a "satisfied" path and still reaches nothing.
    nonisolated static func networkUp() async -> Bool {
        guard await pathSatisfied() else { return false }
        guard let url = URL(string: "https://captive.apple.com/hotspot-detect.html") else { return true }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        do {
            let (data, resp) = try await probeSession.data(for: req, delegate: PublicRedirectDelegate())
            return captiveAnswerIsOpen(code: (resp as? HTTPURLResponse)?.statusCode, body: String(decoding: data.prefix(4096), as: UTF8.self),
                                       redirected: resp.url?.host != url.host)
        } catch {
            return !probeSaysOffline(error)
        }
    }
    /// The site gave no answer and Apple's page cannot be found or reached either: this Mac is offline, also when the
    /// Wi-Fi itself is connected. Any other error (TLS, say) proves nothing, so the site still counts as broken. Pure.
    nonisolated static func probeSaysOffline(_ error: Error) -> Bool {
        switch (error as? URLError)?.code {
        case .timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet: return true
        default: return false
        }
    }
    /// False only for what a captive portal answers: a redirect, or a 200 that is not Apple's "Success".
    nonisolated static func captiveAnswerIsOpen(code: Int?, body: String, redirected: Bool = false) -> Bool {
        guard let code else { return true }
        if redirected || (300..<400).contains(code) { return false }
        return code != 200 || body.contains("Success")
    }
    /// The path monitor's first answer. When it gives none within two seconds, the path counts as fine.
    nonisolated private static func pathSatisfied() async -> Bool {
        await withCheckedContinuation { cont in
            let monitor = NWPathMonitor()
            let once = OnceFlag()
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                cont.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue.global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                guard once.claim() else { return }
                monitor.cancel()
                cont.resume(returning: true)
            }
        }
    }
    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
}
