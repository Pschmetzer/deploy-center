// Deploy Center — Is it live yet? (`deploys is-live`, lib/x-is-live.sh): type a commit or "#42" into the command
// palette (⌘K); when nothing matches, "Is … live?" asks GitHub through the CLI and says in a toast on which projects
// it is live and where it still waits. For "#42" it also copies the way of the pull request (`deploys pr-lead`). Reads only.

import Foundation

struct IsLiveReport: Decodable, Equatable {
    struct Row: Decodable, Equatable { let project: String; let platform: String; let state: String; let liveSince: String? }
    let commit: String?
    let pr: String?
    let projects: [Row]
    var merged: Bool? = nil

    /// What `deploys is-live --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> IsLiveReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(IsLiveReport.self, from: data)
    }

    /// A pasted GitHub link to a pull request or a commit, as what `deploys is-live` takes: "#42" or the
    /// commit, and the repo the link names. Anything else comes back as typed, without a repo. Pure.
    static func target(_ q: String) -> (what: String, repo: String?) {
        let s = q.trimmingCharacters(in: .whitespaces)
        guard let u = URL(string: s.contains("://") ? s : "https://" + s), u.host?.lowercased() == "github.com" else { return (s, nil) }
        let p = u.pathComponents.filter { $0 != "/" }
        guard p.count >= 4 else { return (s, nil) }
        let repo = p[0] + "/" + p[1]
        if p[2] == "pull" { return ("#" + p[3], repo) }
        if p[2] == "commit" { return (p[3], repo) }
        return (s, nil)
    }

    /// Whether a palette query can be asked: a commit (7 to 40 hex characters) or "#<number>". Pure.
    static func askable(_ q: String) -> Bool {
        let s = target(q).what
        if s.hasPrefix("#") { return s.count > 1 && s.dropFirst().allSatisfy(\.isNumber) && s.count <= 8 }
        return (7...40).contains(s.count) && s.allSatisfy(\.isHexDigit) && s.contains(where: \.isNumber)
    }

    /// The toast: where it is live, where it waits; ok only when it is live everywhere. Pure.
    func toast(mask: (String) -> String = { $0 }) -> (text: String, ok: Bool) {
        let what = pr.map { "#\($0)" } ?? String((commit ?? "").prefix(7))
        if merged == false { return (L("\(what) is not merged yet", "\(what) ist noch nicht gemergt"), false) }
        if projects.isEmpty { return (L("No project's repo holds \(what)", "Kein Repo deiner Projekte enthält \(what)"), false) }
        let live = projects.filter { $0.state == "live" }.map { mask($0.project) }
        let waits = projects.filter { $0.state != "live" }.map { mask($0.project) }
        var parts: [String] = []
        if !live.isEmpty { parts.append(L("live on \(live.joined(separator: ", "))", "live auf \(live.joined(separator: ", "))")) }
        if !waits.isEmpty { parts.append(L("not yet on \(waits.joined(separator: ", "))", "noch nicht auf \(waits.joined(separator: ", "))")) }
        return ("\(what): " + parts.joined(separator: "; "), waits.isEmpty)
    }

    /// `--repo owner/name` for a pasted link: a bare "#42" is ambiguous across repos.
    static func repoArgs(_ query: String) -> [String] { target(query).repo.map { ["--repo", $0] } ?? [] }

    @MainActor static func ask(_ store: Store, _ query: String) async {
        let q = target(query).what
        let a = await Tool.answer(["is-live", q, "--json", "--exit-zero"] + repoArgs(query), timeout: 90)
        guard let r = parse(a.data) else {
            store.show(Store.Toast(text: Tool.failure(L("Could not tell whether \(q) is live. In the terminal: deploys is-live \(q)",
                                                        "Ob \(q) live ist, ließ sich nicht sagen. Im Terminal: deploys is-live \(q)"), a.why), ok: false))
            return
        }
        let t = r.toast(mask: Demo.mask)
        store.show(Store.Toast(text: t.text, ok: t.ok))
    }

    /// Whether a query is a pull request ("#42"), for "the way of #42" (`deploys pr-lead`). Pure.
    static func isPullRequest(_ q: String) -> Bool {
        askable(q) && target(q).what.hasPrefix("#")
    }

    /// Copies a pull request's way (opened → merged → live per project) as Markdown, from `deploys pr-lead`.
    @MainActor static func copyWay(_ store: Store, _ query: String) async {
        let q = target(query).what
        let a = await Tool.answer(["pr-lead", q, "--markdown"] + repoArgs(query), timeout: 60)
        guard let d = a.data, let text = String(data: d, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not trace \(q). In the terminal: deploys pr-lead \(q)", "\(q) ließ sich nicht verfolgen. Im Terminal: deploys pr-lead \(q)"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: L("The way of \(q) copied", "Der Weg von \(q) kopiert"), ok: true))
    }
}
