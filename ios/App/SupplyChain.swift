// Deploy Center for iPhone — Supply chain at a glance (IDEEN-74 X): open security alerts by severity, what the waiting
// commits change that deserves a look (lockfiles, CI workflows, the team file, CODEOWNERS, the host's build settings,
// `[skip ci]`), bot commits, a force-push on the production branch, and whether a build is attested.
// Pure: the client reads GitHub, this only counts and says. Only numbers of alerts, never their content.

import Foundation

enum SupplyChain {
    // MARK: Alerts

    struct Alerts: Equatable {
        var critical = 0, high = 0, medium = 0, low = 0
        var secrets: Int?       // secret scanning: a number, never a value (1285)
        var code: Int?          // code scanning (1286)
        var total: Int { critical + high + medium + low }
        var vulnerable: Bool { critical + high > 0 || (secrets ?? 0) > 0 }
    }

    /// Counts Dependabot alerts (`/dependabot/alerts?state=open`) by severity (1282); other states are left out.
    static func count(dependabot list: [[String: Any]]) -> Alerts {
        var a = Alerts()
        for item in list {
            if let s = item["state"] as? String, s != "open" { continue }
            let adv = item["security_advisory"] as? [String: Any]
            let vuln = item["security_vulnerability"] as? [String: Any]
            switch ((vuln?["severity"] ?? adv?["severity"]) as? String ?? "").lowercased() {
            case "critical": a.critical += 1
            case "high": a.high += 1
            case "medium", "moderate": a.medium += 1
            case "low": a.low += 1
            default: break
            }
        }
        return a
    }

    /// "2 critical, 1 secret open"; nil when nothing is open (1287).
    static func line(_ a: Alerts) -> String? {
        var parts: [String] = []
        if a.critical > 0 { parts.append(L("\(a.critical) critical", "\(a.critical) kritisch")) }
        if a.high > 0 { parts.append(L("\(a.high) high", "\(a.high) hoch")) }
        if let s = a.secrets, s > 0 { parts.append(L("\(s) secret(s) exposed", "\(s) Geheimnis(se) offen")) }
        if let c = a.code, c > 0 { parts.append(L("\(c) code scanning", "\(c) Code-Scanning")) }
        if parts.isEmpty, a.total > 0 { parts.append(L("\(a.total) low or medium", "\(a.total) niedrig oder mittel")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// `is:vulnerable` in the list search (1288).
    static func matchesVulnerable(_ a: Alerts?) -> Bool { a?.vulnerable ?? false }

    /// Under `is:vulnerable`: what the list cannot say yet. <repos>: the listed repositories; <read>: what was asked so
    /// far, nil counts: not known. nil: every one was read.
    static func alertsNote(repos: Set<String>, read: [String: Alerts?]) -> String? {
        if repos.contains(where: { read.index(forKey: $0) == nil }) { return L("Reading security alerts …", "Sicherheitswarnungen werden gelesen …") }
        let n = repos.filter { (read[$0] ?? nil) == nil }.count
        guard n > 0 else { return nil }
        return L("Security alerts not known for \(n) of \(repos.count) repositories: they are not listed. The GitHub token needs to read Dependabot alerts.",
                 "Sicherheitswarnungen für \(n) von \(repos.count) Repositories unbekannt: Sie fehlen in der Liste. Das GitHub-Token muss Dependabot-Warnungen lesen dürfen.")
    }

    /// The critical alert numbers not told about yet; each is told once (1289).
    static func newCritical(_ now: [Int], told: Set<Int>) -> [Int] { now.filter { !told.contains($0) }.sorted() }

    // MARK: What the waiting commits change

    enum PathHint: String, CaseIterable, Equatable, Codable {
        case lockfiles, workflows, teamFile, codeowners, hostConfig, skipCI

        var text: String {
            switch self {
            case .lockfiles: return L("Dependencies changed (a lockfile).", "Abhängigkeiten geändert (eine Lock-Datei).")
            case .workflows: return L("The pipeline changed (CI workflows).", "Die Pipeline wurde geändert (CI-Workflows).")
            case .teamFile: return L("The team rules changed (deploy-center.json).", "Die Teamregeln wurden geändert (deploy-center.json).")
            case .codeowners: return L("CODEOWNERS changed.", "CODEOWNERS wurde geändert.")
            case .hostConfig: return L("The host's build settings changed (vercel.json, render.yaml …).", "Die Build-Einstellungen des Hosts wurden geändert (vercel.json, render.yaml …).")
            case .skipCI: return L("A commit skips CI ([skip ci]): it was not checked.", "Ein Commit überspringt CI ([skip ci]): Er wurde nicht geprüft.")
            }
        }
    }

    static let lockfiles = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "Gemfile.lock", "poetry.lock", "go.sum",
                            "Cargo.lock", "composer.lock", "Pipfile.lock", "uv.lock"]
    static let hostFiles = ["vercel.json", "render.yaml", "netlify.toml", "fly.toml", "railway.json", "railway.toml", "Procfile"]

    static func base(_ p: String) -> String { p.split(separator: "/").last.map(String.init) ?? p }
    static func isLockfile(_ p: String) -> Bool { lockfiles.contains(base(p)) }
    static func isWorkflow(_ p: String) -> Bool {
        (p.hasPrefix(".github/workflows/") && (p.hasSuffix(".yml") || p.hasSuffix(".yaml"))) || p == ".gitlab-ci.yml" || p.hasPrefix(".circleci/")
    }
    static func isTeamFile(_ p: String) -> Bool { TeamRules.fileNames.contains(base(p)) }
    static func isCodeowners(_ p: String) -> Bool { ["CODEOWNERS", ".github/CODEOWNERS", "docs/CODEOWNERS"].contains(p) }
    static func isHostConfig(_ p: String) -> Bool { hostFiles.contains(base(p)) }
    static func skipsCI(_ message: String) -> Bool {
        let m = message.lowercased()
        return ["[skip ci]", "[ci skip]", "[no ci]", "[skip actions]", "[actions skip]", "***no_ci***"].contains { m.contains($0) }
    }

    /// The hints for the waiting change from its file paths and commit messages (1290–1295, 1304).
    static func hints(paths: [String], messages: [String]) -> [PathHint] {
        var out: [PathHint] = []
        if paths.contains(where: isLockfile) { out.append(.lockfiles) }
        if paths.contains(where: isWorkflow) { out.append(.workflows) }
        if paths.contains(where: isTeamFile) { out.append(.teamFile) }
        if paths.contains(where: isCodeowners) { out.append(.codeowners) }
        if paths.contains(where: isHostConfig) { out.append(.hostConfig) }
        if messages.contains(where: skipsCI) { out.append(.skipCI) }
        return out
    }

    // MARK: Bots

    static func isBot(_ author: String) -> Bool {
        let a = author.lowercased()
        return a.hasSuffix("[bot]") || ["dependabot", "renovate", "renovate-bot", "github-actions"].contains(a)
    }

    struct Authors: Equatable { var bots = 0, people = 0 }

    /// Bot commits counted apart (1309).
    static func authors(_ list: [String]) -> Authors {
        list.reduce(into: Authors()) { if isBot($1) { $0.bots += 1 } else { $0.people += 1 } }
    }

    /// "Only bot changes": low risk, though lockfiles change (1310). nil when people wrote any of it.
    static func botsOnlyLine(_ a: Authors, hints: [PathHint]) -> String? {
        guard a.bots > 0, a.people == 0 else { return nil }
        return hints.contains(.lockfiles)
            ? L("Only bot changes (\(a.bots)): low risk, but dependencies change.", "Nur Bot-Änderungen (\(a.bots)): geringes Risiko, aber Abhängigkeiten ändern sich.")
            : L("Only bot changes (\(a.bots)): low risk.", "Nur Bot-Änderungen (\(a.bots)): geringes Risiko.")
    }

    // MARK: Force-push

    /// GitHub's compare of the last deployed sha with the branch head: "diverged" or "behind" means the deployed commit
    /// is no longer below the head — the branch was rewritten (1305, 1306). nil: nothing to say.
    static func forcePushSuspected(compareStatus: String?, lastDeployed: String?, head: String?) -> Bool? {
        guard let s = compareStatus, let a = lastDeployed, let b = head, !a.isEmpty, !b.isEmpty else { return nil }
        if a == b { return false }
        return s == "diverged" || s == "behind"
    }

    static var forcePushText: String {
        L("The live commit is no longer on the branch: it may have been force-pushed. Check before you deploy.",
          "Der Live-Commit ist nicht mehr auf dem Zweig: Er wurde womöglich per Force-Push überschrieben. Vor dem Deploy prüfen.")
    }

    // MARK: Tags

    enum TagSignature: Equatable { case signed, unsigned, unverified, lightweight, unknown }
    struct Tag: Equatable { var name: String; var signature: TagSignature }
    /// What the tags say about one commit. <partial>: only the first 100 tags of the repository were looked at.
    enum TagCheck: Equatable { case noTags, noneOnCommit(partial: Bool), tags([Tag]) }

    /// The names of the tags on a commit, from GitHub's `/repos/{r}/tags` (which names the commit, also for annotated tags).
    static func tagNames(at sha: String, in list: [[String: Any]]) -> [String] {
        list.compactMap { ($0["commit"] as? [String: Any])?["sha"] as? String == sha ? $0["name"] as? String : nil }
    }

    /// `object` of `/git/ref/tags/{name}`: a tag object of its own (annotated, can be signed), or the commit itself.
    static func tagObject(_ ref: [String: Any]?) -> (annotated: Bool, sha: String)? {
        guard let o = ref?["object"] as? [String: Any], let type = o["type"] as? String, let sha = o["sha"] as? String else { return nil }
        return type == "tag" ? (true, sha) : type == "commit" ? (false, sha) : nil
    }

    /// `verification` of `/git/tags/{sha}`: verified; reason "unsigned"; or signed but not verified.
    static func tagSignature(_ tag: [String: Any]?) -> TagSignature {
        guard let v = tag?["verification"] as? [String: Any], let ok = v["verified"] as? Bool else { return .unknown }
        return ok ? .signed : v["reason"] as? String == "unsigned" ? .unsigned : .unverified
    }

    static func says(_ t: Tag, shown name: String) -> String {
        switch t.signature {
        case .signed: return L("\(name): signature verified by GitHub.", "\(name): Signatur von GitHub bestätigt.")
        case .unsigned: return L("\(name): not signed.", "\(name): nicht signiert.")
        case .unverified: return L("\(name): signed, but GitHub cannot verify the signature.", "\(name): signiert, aber GitHub kann die Signatur nicht bestätigen.")
        case .lightweight: return L("\(name): not signed (a lightweight tag has no signature).", "\(name): nicht signiert (ein leichtgewichtiges Tag hat keine Signatur).")
        case .unknown: return L("\(name): signature not known.", "\(name): Signatur unbekannt.")
        }
    }

    // MARK: Attestations

    enum Attested: String, Equatable { case yes, no, unknown }

    /// GitHub `GET /repos/{r}/attestations/{digest}`: a list with entries is attested; an empty list or 404 is not;
    /// anything else (no access, no answer) is unknown (1302).
    static func attested(status: Int?, body: Data?) -> Attested {
        guard let st = status else { return .unknown }
        if st == 404 { return .no }
        guard st == 200, let b = body, let o = (try? JSONSerialization.jsonObject(with: b)) as? [String: Any],
              let list = o["attestations"] as? [Any] else { return .unknown }
        return list.isEmpty ? .no : .yes
    }

    /// The digests of a release's files (`assets`) that are builds: checksum lists and signatures are left out, and
    /// so is anything that is no SHA-256 digest.
    static func buildDigests(_ assets: [[String: Any]]) -> [String] {
        assets.compactMap { asset in
            let name = (asset["name"] as? String ?? "").lowercased()
            if [".sha256", ".sha512", ".sig", ".asc", ".pem", ".intoto.jsonl"].contains(where: name.hasSuffix)
                || name.contains("checksums") || name.contains("sha256sums") { return nil }
            guard let d = asset["digest"] as? String, d.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
            return d
        }
    }

    /// Several files of one commit: attested only when every one is; one without an attestation says no.
    static func combined(_ list: [Attested]) -> Attested {
        if list.contains(.no) { return .no }
        return !list.isEmpty && list.allSatisfy { $0 == .yes } ? .yes : .unknown
    }

    static func says(_ a: Attested) -> String {
        switch a {
        case .yes: return L("The build is attested (provenance).", "Der Build ist bescheinigt (Herkunftsnachweis).")
        case .no: return L("No attestation for this build.", "Kein Herkunftsnachweis für diesen Build.")
        case .unknown: return L("Attestation not known.", "Herkunftsnachweis unbekannt.")
        }
    }
}
