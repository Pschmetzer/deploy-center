// Deploy Center — "Check the sites regularly" (Settings → Deploy, off by default): every site is asked also
// without a deploy, only while this Mac is awake. It only tells; nothing is ever rolled back.

import Foundation

/// When the last round ran, and each row's failures in a row.
struct SiteRounds {
    var last = Date.distantPast
    var running = false
    var fails: [String: Int] = [:]
}

extension Store {
    nonisolated static let siteCheckKey = "siteCheckMinutes"

    enum SiteNews: Equatable { case down, back }
    /// The second failure in a row says "down", once; the first good answer after that says "back". Pure.
    nonisolated static func siteStep(fails: Int, good: Bool) -> (fails: Int, news: SiteNews?) {
        good ? (0, fails >= 2 ? .back : nil) : (fails + 1, fails == 1 ? .down : nil)
    }

    /// Asked about once a minute by the app's loop.
    func siteRoundIfDue() {
        let minutes = UserDefaults.standard.integer(forKey: Self.siteCheckKey)
        // Switched off: an old "down" must not say "back" days later.
        guard minutes > 0 else { siteRounds.fails = [:]; return }
        // Half a minute early counts: the loop's naps are a minute and a little loose.
        guard !Demo.on, !RefreshPause.active, Date().timeIntervalSince(siteRounds.last) >= Double(minutes) * 60 - 30 else { return }
        Task { await siteRound() }
    }

    /// Every visible row with a web address. A deploy under way and a watch after one check on their own.
    func siteRound() async {
        guard !siteRounds.running else { return }
        siteRounds.running = true; siteRounds.last = Date()
        defer { siteRounds.running = false }
        let rows = allItems.filter {
            $0.link?.hasPrefix("http") == true && !$0.paused && !$0.state.isActive && !isHidden($0) && watches[Self.key($0)] == nil
        }
        await withTaskGroup(of: Void.self) { group in
            for item in rows { group.addTask { @MainActor in await self.checkRegularly(item) } }
        }
    }

    private func checkRegularly(_ item: Item) async {
        guard let link = item.link, let answer = await siteAnswer(item, link),
              itemNow(item)?.state.isActive != true else { return }
        let key = Self.key(item)
        let step = Self.siteStep(fails: siteRounds.fails[key] ?? 0, good: answer.good)
        siteRounds.fails[key] = step.fails
        switch step.news {
        case .down:
            say(L("\(item.name) is not answering properly", "\(item.name) antwortet nicht richtig"), answer.why,
                ok: false, project: item.name, row: key)
        case .back:
            say(L("\(item.name) answers again", "\(item.name) antwortet wieder"), link, ok: true, project: item.name, row: key)
        case nil: break
        }
    }

    /// The same addresses and page text as after a deploy. Nil says nothing either way: this Mac is offline,
    /// or a 4xx that may only be a wrong path.
    private func siteAnswer(_ item: Item, _ link: String) async -> (good: Bool, why: String)? {
        let key = Self.key(item), links = Self.checkLinks(link, healthPaths(item))
        var odd = false, first: (code: Int?, ms: Int)?
        for address in links {
            guard let url = URL(string: address) else { continue }
            let t0 = Date()
            let code = await Self.probe(url, timeout: 20, light: true).code
            if first == nil { first = (code, Int(Date().timeIntervalSince(t0) * 1000)) }
            let up = code != nil ? true : await Self.networkUp()
            switch Self.siteVerdict(code: code, networkUp: up) {
            case .fine: continue
            case .broken:
                SiteLog.note(key, up: false, code: code)
                return (false, address + " → " + (code.map(String.init) ?? L("no answer", "keine Antwort")))
            case .odd, .unreachable: odd = true
            }
        }
        guard !odd, let first else { return nil }
        let want = siteText(item)
        if !want.isEmpty {
            // "status == ok" is read from the checked address, a person's words from the front page.
            let rule = SiteHistory.jsonRule(want)
            if let url = (rule == nil ? link : links.first).flatMap(URL.init(string:)), let body = await Self.pageText(url),
               !(rule.map { SiteHistory.jsonHolds(body, path: $0.path, want: $0.want) } ?? Self.pageHas(body, want)) {
                SiteLog.note(key, up: false, code: first.code)
                return (false, L("Not found: ", "Nicht gefunden: ") + "\u{201C}\(want)\u{201D} – " + url.absoluteString)
            }
        }
        SiteLog.note(key, up: true, code: first.code, ms: first.ms)
        return (true, "")
    }
}
