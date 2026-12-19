// Deploy Center for iPhone — property tests, fuzzing and time tests of the enterprise logic (IDEEN-74 U 1218–1221, 1228–1230).
// A fixed seed: a failure comes back the same way on every run and on every machine. Runs on Linux (ios/Tests/team-rules.sh)
// and on a Mac (ios/test.sh).

import Foundation

/// SplitMix64: small, fast and the same everywhere (Swift's own generator is not seedable).
struct FuzzRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.upperBound - r.lowerBound + 1)) }
    mutating func bool() -> Bool { next() & 1 == 1 }
    mutating func pick<T>(_ a: [T]) -> T { a[int(0...(a.count - 1))] }
    mutating func bytes(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8(truncatingIfNeeded: next()) }) }
}

func runFuzzTests() {
    var rnd = FuzzRandom(seed: 74_1218)
    let utc = TimeZone(identifier: "UTC")!
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // 1218: random team files built from good and bad parts. Whatever the file says, the rules stay in range, and a
    // value out of range is named as a problem (which refuses a production deploy) instead of being used.
    let values: [Any] = [-1, 0, 1, 2, 10, 11, 500, 501, "2", true, false, NSNull(), [1], ["x": 1], "", 2.5]
    let windows: [Any] = [["days": ["mon"], "from": "09:00", "to": "17:00"], ["from": "25:00"], "always", [["to": "02:00", "from": "22:00", "tz": "Asia/Kolkata"]], ["tz": "Mars/Base"]]
    let freezes: [Any] = [["from": "2026-12-24", "to": "2026-12-26"], ["from": "x"], [["from": "2028-02-29", "to": "2028-03-01", "tz": "Europe/Berlin"]], 7]
    var inRange = true, outNamed = true, stable = true, extrasOk = true
    for _ in 0..<400 {
        var o: [String: Any] = [:]
        let approvals = rnd.pick(values)
        if rnd.bool() { o["approvals"] = approvals }
        if rnd.bool() { o["window"] = rnd.pick(windows) }
        if rnd.bool() { o["freeze"] = rnd.pick(freezes) }
        if rnd.bool() { o["bulkPolicy"] = ["max": rnd.pick(values), "approvals": rnd.pick(values)] }
        if rnd.bool() { o["requireTicket"] = rnd.pick(values) }
        if rnd.bool() { o["projects"] = ["shop-web": ["approvals": rnd.pick(values), "window": rnd.pick(windows)], "shop-api": rnd.pick(values)] }
        guard let data = try? JSONSerialization.data(withJSONObject: o) else { continue }
        let f = TeamRules.parse(data)
        if TeamRules.parse(data) != f { stable = false }
        for p in ["shop-web", "shop-api", "other"] {
            let r = TeamRules.rules(for: p, in: f)
            if !(0...10).contains(r.approvals) { inRange = false }
            let x = Policy.extras(data, project: p)
            if let m = x.bulkMax, !(1...500).contains(m) { extrasOk = false }
            if !(0...10).contains(x.bulkApprovals) { extrasOk = false }
        }
        if let n = approvals as? Int, !(approvals is Bool), o["approvals"] != nil, !(0...10).contains(n), f.problems.isEmpty { outNamed = false }
    }
    check(inRange, "property: random team files never give approvals outside 0…10")
    check(outNamed, "property: approvals out of range are named as a problem, never used")
    check(stable, "property: reading the same file twice gives the same result")
    check(extrasOk, "property: the policy parts stay in range (bulk max 1…500, approvals 0…10)")

    // 1219: random bytes and broken copies of a good file. Nothing crashes, and what is not JSON is a problem (fail closed).
    let good = Data(#"{"approvals":2,"window":{"days":["mon"],"from":"09:00","to":"17:00"},"projects":{"shop-web":{"approvals":1}}}"#.utf8)
    var junkNamed = true, cutNamed = true
    for i in 0..<300 {
        let junk = rnd.bytes(rnd.int(0...200))
        if (try? JSONSerialization.jsonObject(with: junk)) == nil, TeamRules.parse(junk).problems.isEmpty { junkNamed = false }
        _ = Policy.extras(junk, project: "shop-web")
        var cut = good
        cut[rnd.int(0...(cut.count - 1))] = UInt8(truncatingIfNeeded: rnd.next())
        if i % 3 == 0 { cut = cut.prefix(rnd.int(0...(good.count - 1))) }
        let f = TeamRules.parse(cut)
        if (try? JSONSerialization.jsonObject(with: cut)) == nil, f.problems.isEmpty { cutNamed = false }
        _ = TeamRules.rules(for: "shop-web", in: f)
    }
    check(junkNamed, "fuzz: random bytes as a team file are a problem, not an empty set of rules")
    check(cutNamed, "fuzz: a broken copy of a good team file is a problem")

    // Properties of the decision itself, on random facts.
    let kinds: [Policy.Kind] = [.deploy, .preview, .rollback, .cancel, .bulk]
    var agree = true, failedRefuses = true, freezeMonotone = true, roundTrip = true
    for _ in 0..<1000 {
        var f = Policy.Facts()
        f.kind = rnd.pick(kinds); f.count = rnd.int(1...40)
        f.passcode = rnd.pick([nil, true, false]); f.auditUnwritable = rnd.int(0...9) == 0
        f.mdmViewer = rnd.int(0...7) == 0; f.mdmDeployOff = rnd.int(0...7) == 0; f.mdmBlocked = rnd.int(0...9) == 0
        f.mdmBulkMax = rnd.bool() ? rnd.int(1...30) : nil; f.bulkMax = rnd.bool() ? rnd.int(1...30) : nil
        f.observer = rnd.int(0...9) == 0; f.teamStale = rnd.int(0...9) == 0; f.phoneOff = rnd.int(0...9) == 0
        f.windowOpen = rnd.int(0...4) != 0; f.hoursOpen = rnd.int(0...4) != 0
        f.need = rnd.int(0...3); f.have = rnd.int(0...3); f.ticketRequired = rnd.bool(); f.ticketPresent = rnd.bool()
        f.excepted = rnd.bool() ? [rnd.pick(["window", "hours", "ticket"])] : []
        let d = Policy.combine(f)
        if d.allowed != d.reasons.isEmpty { agree = false }
        var g = f; g.failed = [rnd.pick(Policy.order)]
        if Policy.combine(g).allowed { failedRefuses = false }
        var h = f; h.freeze = true
        if Policy.combine(h).allowed && !d.allowed { freezeMonotone = false }
        if Policy.facts(json: Policy.json(f)) != f { roundTrip = false }
    }
    check(agree, "property: a decision is allowed exactly when it has no reason")
    check(failedRefuses, "property: a check that failed at any stage refuses, whatever else holds")
    check(freezeMonotone, "property: a freeze never turns a refusal into an allowed deploy")
    check(roundTrip, "property: facts survive the JSON form unchanged (the decision table, deploys policy decide)")

    // 1220: the setup link (deploycenter://setup). Random links never get a key through, and what is accepted builds the
    // same link again.
    let parts = ["v=1", "providers=vercel", "providers=vercel,github", "vercelTeam=team_acme", "githubOrg=acme", "teamRepo=acme/shop",
                 "label=Acme", "token=abc", "vercelTeam=vcp_0123456789abcdef0123456789abcdef", "x=%00", "label=%E2%9C%93", "", "&", "=", "v=2"]
    var noKey = true, rebuilt = true, accepted = 0
    for _ in 0..<600 {
        var link = rnd.pick(["deploycenter://setup?", "deploycenter://setup", "https://setup?", "deploycenter://other?", "deploycenter://setup?v=1&"])
        for _ in 0..<rnd.int(0...6) { link += rnd.pick(parts) + rnd.pick(["&", "", "&&"]) }
        if rnd.int(0...5) == 0 { link += String(decoding: rnd.bytes(rnd.int(1...12)), as: UTF8.self) }
        if case .success(let fields) = SetupLink.parse(link) {
            accepted += 1
            let all = [fields.vercelTeam ?? "", fields.label ?? ""] + fields.githubOrgs + fields.teamRepos + fields.providers
            if all.contains(where: SetupLink.keyValue) || link.contains("token=") { noKey = false }
            if case .success(let again) = SetupLink.parse(SetupLink.build(fields)), again == fields {} else { rebuilt = false }
        }
    }
    check(noKey, "fuzz: no setup link with a key in it is accepted (\(accepted) of 600 accepted)")
    check(rebuilt, "fuzz: an accepted setup link builds to a link that reads the same")
    check(accepted > 0, "fuzz: the generator also makes good setup links")

    // 1221: the managed configuration with values of every type. Nothing crashes, a value of the wrong type is named
    // and not used, and the numbers stay in their ranges.
    let anyValue: [Any] = [true, false, 0, 1, 61, -5, 501, "viewer", "deployer", "root", "", ["vercel"], [1, 2], ["a": 1], 3.7, NSNull()]
    var mdmNamed = true, mdmRange = true
    for _ in 0..<500 {
        var d: [String: Any] = [:]
        for _ in 0..<rnd.int(1...6) { let k = rnd.pick(ManagedConfig.keys); d[k.name] = rnd.pick(anyValue) }
        let c = ManagedConfig.read(d)
        if let m = c.maxBulkDeploy, !(1...500).contains(m) { mdmRange = false }
        if let r = d["role"], c.role == nil, !(r is NSNull), c.problems.isEmpty { mdmNamed = false }
        if let b = d["allowDeployFromPhone"], !(b is Bool), c.allowDeployFromPhone != nil { mdmNamed = false }
    }
    check(mdmNamed, "fuzz: a managed value of the wrong type is named and not used")
    check(mdmRange, "fuzz: the managed bulk limit stays within 1…500")

    // 1228: time zones. A window in Asia/Kolkata (+5:30) opens on its half hour, Los Angeles keeps 09:00 across the
    // change to summer time, and a window over midnight in Berlin belongs to the day it starts.
    let kolkata = [TeamRules.Window(days: ["mon"], from: "09:00", to: "17:00", tz: "Asia/Kolkata", dates: nil)]
    check(TeamRules.windowOpen(kolkata, now: at("2026-12-21T03:30:00Z"), local: utc) && !TeamRules.windowOpen(kolkata, now: at("2026-12-21T03:29:00Z"), local: utc),
          "time zones: Asia/Kolkata opens at 09:00 local, which is 03:30 UTC")
    check(TeamRules.windowOpen(kolkata, now: at("2026-12-21T11:29:00Z"), local: utc) && !TeamRules.windowOpen(kolkata, now: at("2026-12-21T11:30:00Z"), local: utc),
          "time zones: Asia/Kolkata closes at 17:00 local, which is 11:30 UTC")
    let la = [TeamRules.Window(days: ["sun"], from: "09:00", to: "10:00", tz: "America/Los_Angeles", dates: nil)]
    check(TeamRules.windowOpen(la, now: at("2027-03-07T17:00:00Z"), local: utc) && !TeamRules.windowOpen(la, now: at("2027-03-07T16:00:00Z"), local: utc),
          "time zones: Los Angeles in winter (UTC-8): 09:00 is 17:00 UTC")
    check(TeamRules.windowOpen(la, now: at("2027-03-14T16:00:00Z"), local: utc) && !TeamRules.windowOpen(la, now: at("2027-03-14T17:00:00Z"), local: utc),
          "time zones: Los Angeles on the day summer time starts (UTC-7): 09:00 is 16:00 UTC")
    let night = [TeamRules.Window(days: ["fri"], from: "22:00", to: "02:00", tz: "Europe/Berlin", dates: nil)]
    check(TeamRules.windowOpen(night, now: at("2026-12-18T23:30:00Z"), local: utc) && !TeamRules.windowOpen(night, now: at("2026-12-19T23:30:00Z"), local: utc),
          "time zones: a Friday window over midnight in Berlin is open early Saturday, not early Sunday")
    let diwali = [TeamRules.Freeze(from: "2026-12-24", to: "2026-12-24", reason: nil, tz: "Asia/Kolkata")]
    check(TeamRules.activeFreeze(diwali, now: at("2026-12-23T18:30:00Z")) != nil && TeamRules.activeFreeze(diwali, now: at("2026-12-23T18:29:00Z")) == nil,
          "time zones: a freeze day in Asia/Kolkata starts at 18:30 UTC the day before")
    check(TeamRules.windowOpen(kolkata, now: at("2026-12-21T05:00:00Z"), local: TimeZone(identifier: "America/Los_Angeles")!),
          "time zones: a window with its own zone does not depend on the phone's zone")

    // 1229: leap years. 29 February is a whole day in 2028, and an exception, a freeze or an observer ending on it ends
    // at its midnight.
    check(TeamRules.end(of: "2028-02-29") == at("2028-03-01T00:00:00Z"), "leap year: until 2028-02-29 ends at the start of 1 March")
    let ex = [Policy.Exception(project: "shop-web", rule: "window", until: "2028-02-29", reason: "migration")]
    check(Policy.excepted(ex, project: "shop-web", now: at("2028-02-29T23:59:00Z")) == ["window"]
          && Policy.excepted(ex, project: "shop-web", now: at("2028-03-01T00:00:00Z")).isEmpty, "leap year: an exception until 29 February counts that whole day")
    check(Policy.expiring(ex, now: at("2028-02-23T00:01:00Z")).count == 1 && Policy.expiring(ex, now: at("2028-02-21T23:59:00Z")).isEmpty,
          "leap year: the reminder 7 days before counts 29 February as a day")
    let leapFreeze = [TeamRules.Freeze(from: "2028-02-28", to: "2028-02-29", reason: nil, tz: "UTC")]
    check(TeamRules.activeFreeze(leapFreeze, now: at("2028-02-29T23:59:00Z")) != nil && TeamRules.activeFreeze(leapFreeze, now: at("2028-03-01T00:00:00Z")) == nil,
          "leap year: a freeze to 29 February ends with that day")
    check(TeamRules.isObserver("dev-one", [TeamRules.Observer(login: "dev-one", until: "2027-02-29")], now: at("2030-01-01T00:00:00Z")),
          "leap year: 2027-02-29 does not exist, so an observer with it keeps counting (fail closed)")

    // 1230: 500 projects with random facts decide quickly (the decision is pure; no network).
    var many: [Policy.Facts] = []
    for _ in 0..<500 { var f = Policy.Facts(); f.need = rnd.int(0...2); f.have = rnd.int(0...2); f.windowOpen = rnd.bool(); many.append(f) }
    let start = Date()
    let refused = many.filter { !Policy.combine($0).allowed }.count
    check(Date().timeIntervalSince(start) < 1.0, "time: 500 decisions in under a second (\(refused) refused)")
}

/// The demo mode "company" (IDEEN-74 1231, 1232): its data reads without problems, shows one allowed deploy and each
/// kind of refusal, and uses only made-up names.
func runDemoEnterpriseTests() {
    let c = ManagedConfig.read(DemoEnterprise.managed)
    check(c.problems.isEmpty && c.unknown.isEmpty && c.organizationName == DemoEnterprise.organization, "demo company: the managed configuration reads without problems")
    let file = TeamRules.parse(Data(DemoEnterprise.teamFile.utf8))
    check(file.problems.isEmpty && TeamRules.rules(for: "Nova-820", in: file).approvals == 2, "demo company: the team file reads without problems")
    check(Policy.extras(Data(DemoEnterprise.teamFile.utf8), project: "Atlas-214").problems.isEmpty, "demo company: the policy parts read without problems")
    let codes = DemoEnterprise.rows().map(\.decision.codes)
    check(codes == [[], ["freeze.active"], [], ["approval.missing"], ["mdm.project.blocked"], []], "demo company: one allowed deploy and each kind of refusal \(codes)")
    let text = DemoEnterprise.teamFile + "\(DemoEnterprise.managed)"
    func all(_ pattern: String) -> [String] {
        let re = try! NSRegularExpression(pattern: pattern), ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: $0.numberOfRanges - 1)) }
    }
    let hosts = all(#"https?://([a-z0-9.-]+)"#)
    check(!hosts.isEmpty && hosts.allSatisfy { $0 == "example.com" || $0.hasSuffix(".example.com") }, "demo company: every address is under example.com")
    check(all(#"(@[a-z]+/)"#).count == text.filter { $0 == "@" }.count, "demo company: no e-mail address, only @org/team names")
}
