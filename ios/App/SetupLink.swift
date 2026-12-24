// Deploy Center for iPhone — a setup link: deploycenter://setup?v=1&providers=vercel,github&vercelTeam=…&githubOrg=…
// &teamRepo=owner%2Fname&label=… fills in which hosts, the Vercel team, GitHub organizations, the repos with a
// deploy-center.json and a label. It never carries a key: a name that sounds like one (token, key, secret, password,
// auth) or a value that looks like one (a known key prefix, or 32 and more letters, digits, _ and - in a row) refuses
// the whole link, as does an unknown name or a value that does not fit. Each person still adds their own keys. On a
// managed phone a link cannot ask for more than the MDM settings allow (refusals(_:managed:)).
// The same rules as `deploys phone-setup-link` (lib/x-phone-setup-link.sh), which writes these links; both are tested
// against ios/Tests/fixtures/setup-link/cases.json. Foundation only, so ios/Tests checks it on any machine.

import Foundation

enum SetupLink {
    static let providers = ["vercel", "render", "github"]
    static let names: Set<String> = ["v", "providers", "vercelTeam", "githubOrg", "teamRepo", "label"]

    struct Fields: Equatable {
        var providers: [String]
        var vercelTeam: String?
        var githubOrgs: [String]
        var teamRepos: [String]
        var label: String?
    }

    /// Why a link is refused, as the same codes the CLI prints with --json.
    enum Refusal: Error, Equatable {
        case scheme, length, key, unknown(String), version, providers, vercelTeam, githubOrg, teamRepo, label
        var code: String {
            switch self {
            case .scheme: return "scheme"
            case .length: return "length"
            case .key: return "key"
            case .unknown(let n): return "unknown:" + n
            case .version: return "version"
            case .providers: return "providers"
            case .vercelTeam: return "vercelTeam"
            case .githubOrg: return "githubOrg"
            case .teamRepo: return "teamRepo"
            case .label: return "label"
            }
        }
        var says: String {
            switch self {
            case .key: return L("A name or a value looks like a key: a setup link never carries one.",
                                "Ein Name oder Wert sieht wie ein Schlüssel aus: Ein Einrichtungs-Link trägt nie einen.")
            case .unknown(let n): return L("The link names \"\(n)\", which the setup does not know.",
                                           "Der Link nennt „\(n)“, das die Einrichtung nicht kennt.")
            default: return L("This setup link cannot be used (\(code)).", "Dieser Einrichtungs-Link ist nicht verwendbar (\(code)).")
            }
        }
    }

    static func parse(_ link: String) -> Result<Fields, Refusal> {
        guard link.count <= 2000 else { return .failure(.length) }
        let prefix = "deploycenter://setup?"
        guard link.hasPrefix(prefix) else { return .failure(.scheme) }
        var pairs: [(String, String)] = []
        for item in link.dropFirst(prefix.count).split(separator: "&", omittingEmptySubsequences: true) {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let n = decode(String(parts[0])), v = parts.count > 1 ? decode(String(parts[1])) : ""
            pairs.append((n, v))
        }
        // The first problem wins, in the CLI's order: key-like names, key-like values, unknown names, then each field.
        if pairs.contains(where: { keyName($0.0) }) || pairs.contains(where: { looksLikeKey($0.0, $0.1) }) { return .failure(.key) }
        if let u = pairs.first(where: { !names.contains($0.0) }) { return .failure(.unknown(u.0)) }
        func all(_ n: String) -> [String] { pairs.filter { $0.0 == n }.map(\.1) }
        let prov = uniq(all("providers").flatMap { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) })
        let vt = all("vercelTeam"), go = uniq(all("githubOrg")), tr = uniq(all("teamRepo")), lb = all("label")
        guard all("v") == ["1"] else { return .failure(.version) }
        guard !prov.isEmpty, prov.allSatisfy({ providers.contains($0) }) else { return .failure(.providers) }
        guard vt.count <= 1, vt.allSatisfy({ matches($0, "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$") }) else { return .failure(.vercelTeam) }
        guard go.count <= 20, go.allSatisfy({ matches($0, "^[A-Za-z0-9][A-Za-z0-9-]{0,38}$") }) else { return .failure(.githubOrg) }
        guard tr.count <= 20, tr.allSatisfy({ matches($0, "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") }) else { return .failure(.teamRepo) }
        guard lb.count <= 1, lb.allSatisfy({ !$0.isEmpty && $0.count <= 40 && !$0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f } })
        else { return .failure(.label) }
        return .success(Fields(providers: providers.filter { prov.contains($0) }, vercelTeam: vt.first, githubOrgs: go, teamRepos: tr, label: lb.first))
    }

    /// The link for these fields, in the CLI's fixed order and escaping, so both write the same text.
    static func build(_ f: Fields) -> String {
        var s = "deploycenter://setup?v=1&providers=" + f.providers.joined(separator: ",")
        if let t = f.vercelTeam { s += "&vercelTeam=" + escape(t) }
        for o in f.githubOrgs { s += "&githubOrg=" + escape(o) }
        for r in f.teamRepos { s += "&teamRepo=" + escape(r) }
        if let l = f.label { s += "&label=" + escape(l) }
        return s
    }

    /// What a link asks for that the company's MDM settings (ManagedConfig) do not allow: a host not in allowedProviders,
    /// a Vercel team not in vercelTeamIds, a GitHub organization or a team repo outside githubOrgs. A link never widens
    /// what the MDM allows: with any refusal the setup does not take the link.
    static func refusals(_ f: Fields, managed c: ManagedConfig) -> [String] {
        var out: [String] = []
        for p in f.providers where !c.providerAllowed(p) {
            out.append(L("\(p) is not one of the hosts your company allows.", "\(p) gehört nicht zu den Anbietern, die deine Firma erlaubt."))
        }
        if let t = f.vercelTeam, !c.teamAllowed(t) {
            out.append(L("The Vercel team \(t) is not one your company allows.", "Das Vercel-Team \(t) ist keines, das deine Firma erlaubt."))
        }
        for o in f.githubOrgs where !c.repoAllowed(o + "/x") {
            out.append(L("The GitHub organization \(o) is not one your company allows.", "Die GitHub-Organisation \(o) ist keine, die deine Firma erlaubt."))
        }
        for r in f.teamRepos where !c.repoAllowed(r) {
            out.append(L("The repo \(r) is outside the GitHub organizations your company allows.", "Das Repo \(r) liegt außerhalb der GitHub-Organisationen, die deine Firma erlaubt."))
        }
        return out
    }

    static func keyName(_ n: String) -> Bool { matches(n.lowercased(), "token|key|secret|password|passwd|auth") }
    static func keyValue(_ v: String) -> Bool { keyPrefix(v) || matches(v, "[A-Za-z0-9_-]{32,}") }
    static func keyPrefix(_ v: String) -> Bool { matches(v, "^(vercel_|rnd_|ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-|xox[abpr]-)") }
    /// Organization and repository names may be long: there only a known key prefix counts (their form is checked on).
    static func looksLikeKey(_ name: String, _ v: String) -> Bool {
        name == "githubOrg" || name == "teamRepo" ? v.split(separator: "/").contains { keyPrefix(String($0)) } : keyValue(v)
    }

    // jq's @uri: everything but A-Z a-z 0-9 - _ . ~ as %XX of its UTF-8 bytes.
    static func escape(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            switch b {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F, 0x2E, 0x7E: out.append(Character(UnicodeScalar(b)))
            default: out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    // %XX back to bytes; a % without two hex digits stays as it is (as perl's s/%(..)/chr(hex)/ge on the Mac).
    static func decode(_ s: String) -> String {
        var bytes: [UInt8] = []
        let u = Array(s.utf8)
        var i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c { case 0x30...0x39: return c - 0x30; case 0x41...0x46: return c - 0x37; case 0x61...0x66: return c - 0x57; default: return nil }
        }
        while i < u.count {
            if u[i] == 0x25, i + 2 < u.count, let h = hex(u[i + 1]), let l = hex(u[i + 2]) { bytes.append(h << 4 | l); i += 3 }
            else { bytes.append(u[i]); i += 1 }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
    static func uniq(_ a: [String]) -> [String] { var seen = Set<String>(); return a.filter { seen.insert($0).inserted } }
}

extension SetupLink {
    /// What the app shows before it takes a setup link (IDEEN-74 E395): only what "Use" really saves (the Vercel team;
    /// hosts, organizations and team repos of a link are not kept) and who sent it. Names are cleaned of hidden
    /// characters; the link holds no key, so nothing here is secret. <current>: the team saved on this iPhone.
    static func summary(_ f: Fields, current: String?) -> [String] {
        var out: [String]
        if let t = f.vercelTeam, t != current {
            let new = TextSafety.clean(t)
            if let old = current.map(TextSafety.clean) {
                out = [L("Replaces your Vercel team \(old) with \(new).", "Ersetzt dein Vercel-Team \(old) durch \(new).")]
            } else { out = [L("Saves the Vercel team: \(new)", "Speichert das Vercel-Team: \(new)")] }
        } else { out = [L("Nothing new is saved; Settings open for your keys.", "Es wird nichts Neues gespeichert; die Einstellungen öffnen sich für deine Schlüssel.")] }
        if let l = f.label { out.append(L("From: \(TextSafety.clean(l))", "Von: \(TextSafety.clean(l))")) }
        return out
    }
}
