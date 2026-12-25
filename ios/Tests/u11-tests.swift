// Checks for the last iPhone roadmap round: what the phone feed says about one project, and which deploys are compared.

import Foundation

@MainActor func u11Tests() {
    func r(_ id: String, _ st: String, _ sha: String?) -> DeployRecord { DeployRecord(id: id, state: st, at: Date(timeIntervalSince1970: 0), sha: sha) }
    let list = [r("5", "READY", "eee"), r("4", "ERROR", "ddd"), r("3", "READY", "eee"), r("2", "READY", "bbb"), r("1", "READY", "aaa")]
    check(DeployCompare.before(list[0], in: list) == "bbb", "compare: failed builds and redeploys of the same commit are passed over")
    check(DeployCompare.before(list[4], in: list) == nil && DeployCompare.before(r("9", "READY", "x"), in: list) == nil, "compare: nothing before the oldest or an unknown record")

    let now = Date()
    let json = """
    {"format":"deploy-center-phone-feed","at":"\(ISO8601DateFormatter().string(from: now))",
     "claude":{"cloudOpen":2},
     "secrets":{"found":2,"scanned":1,"projects":[{"platform":"vercel","name":"atlas","id":7,"found":2,"files":[".env"]}]},
     "domains":{"list":[{"host":"example.com","kind":"registration","daysLeft":20},{"host":"atlas.example.com","kind":"tls","daysLeft":6},{"host":"other.example.net","kind":"tls","daysLeft":1}]}}
    """
    guard let f = PhoneFeed.read(Data(json.utf8)) else { check(false, "feed: the secrets' projects decode, unknown fields ignored"); return }
    check(FeedWords.secretNote(f, platform: "Vercel", name: "atlas", hideNames: false, now: now)?.hasSuffix(": .env") == true, "secrets: the project's find, with its file")
    check(FeedWords.secretNote(f, platform: "Vercel", name: "atlas", hideNames: true, now: now)?.contains(".env") == false, "secrets: no file names while names are hidden")
    check(FeedWords.secretNote(f, platform: "Render", name: "atlas", hideNames: false, now: now) == nil, "secrets: another host's project of the same name")
    check(FeedWords.domainNote(f, domains: ["atlas.example.com"], now: now) == FeedWords.expiryWhat("tls") + " " + FeedWords.expiryWhen(6), "domain: the soonest of its certificate and its registration")
    check(FeedWords.domainNote(f, domains: ["https://shop.example.com/x"], now: now) == FeedWords.expiryWhat("registration") + " " + FeedWords.expiryWhen(20), "domain: a registration covers the subdomain")
    check(FeedWords.domainNote(f, domains: ["example.org"], now: now) == nil, "domain: unknown stays silent")
    let dns = PhoneFeed.read(Data(#"{"format":"deploy-center-phone-feed","version":1,"at":"2026-12-18T15:00:00Z","dns":{"problems":2,"total":3,"list":[{"host":"old.example.com","platform":"vercel","state":"elsewhere","pointsTo":["netlify"]},{"host":"gone.example.com","platform":"vercel","state":"none","pointsTo":[]}]}}"#.utf8))!
    let t = dns.atDate!.addingTimeInterval(60)
    check(FeedWords.dnsNote(dns, domains: ["https://old.example.com/x"], now: t)?.contains("netlify") == true, "dns: points elsewhere")
    check(FeedWords.dnsNote(dns, domains: ["gone.example.com"], now: t)?.contains("gone.example.com") == true, "dns: no record")
    check(FeedWords.dnsNote(dns, domains: ["shop.example.com"], now: t) == nil && FeedWords.dnsNote(dns, domains: ["old.example.com"], now: t.addingTimeInterval(90000)) == nil, "dns: not listed and an old feed stay silent")
    check(FeedWords.lines(f, hideNames: false, now: now).contains { $0.symbol == "cloud" }, "feed: open cloud sessions have a line")
}
