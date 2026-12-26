// Checks of the device and app hardening of IDEEN-74 F: DeviceIntegrity, SessionGuard, BiometryState, TextSafety,
// SafeLink, SecurityCheck, ManagedRows, the QR check words (shared/CheckWords.swift) and LogMask on error texts of the clients.
// Called from main.swift and ios/Tests/team-rules.sh (Foundation only, also on Linux).

import Foundation

func runHardeningTests() {
    func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    // 434, 435: jailbreak signs
    let clean = DeviceIntegrity.probe(exists: { _ in false }, canWriteOutsideSandbox: { false }, simulator: false)
    check(clean.isEmpty && DeviceIntegrity.level(clean) == .none, "integrity: a stock phone shows nothing")
    let jb = DeviceIntegrity.probe(exists: { $0 == "/var/jb" || $0 == "/Applications/Sileo.app" }, canWriteOutsideSandbox: { true }, simulator: false)
    check(jb.count == 3 && DeviceIntegrity.level(jb) == .suspect && DeviceIntegrity.summary(jb).contains("2 file(s)") && DeviceIntegrity.summary(jb).contains("sandbox"),
          "integrity: files and a write outside the sandbox are suspect")
    check(DeviceIntegrity.probe(exists: { _ in true }, canWriteOutsideSandbox: { true }, simulator: true).isEmpty, "integrity: the Simulator counts nothing")

    // 451, 452: idle lock
    let t0 = at("2027-01-05T09:00:00Z")
    check(!SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(299), minutes: 5)
          && SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(300), minutes: 5), "idle: the lock after 5 minutes without a touch")
    check(!SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(9999), minutes: 0), "idle: 0 is off")
    check(SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(61), minutes: 0, managedMax: 1)
          && SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(61), minutes: 10, managedMax: 1)
          && !SessionGuard.idleLocked(lastTouch: t0, now: t0.addingTimeInterval(61), minutes: 10, managedMax: 0), "idle: the MDM's grace shortens it")

    // 437, 438: biometrics changed
    let s1 = BiometryState.fingerprint(Data([1, 2, 3])), s2 = BiometryState.fingerprint(Data([1, 2, 4]))
    check(s1 != nil && s1 != s2 && s1?.count == 64 && BiometryState.fingerprint(Data()) == nil, "biometry: a hash of the state, never the state")
    check(BiometryState.compare(stored: nil, current: s1) == .first && BiometryState.compare(stored: s1, current: s1) == .same
          && BiometryState.compare(stored: s1, current: s2) == .changed && BiometryState.compare(stored: s1, current: nil) == .unavailable,
          "biometry: first, same, changed, unavailable")
    check(BiometryState.text(.changed) != nil && BiometryState.text(.same) == nil, "biometry: a note only when changed")

    // 497, 498, 499: hidden characters
    check(TextSafety.clean("shop\u{202E}bew\u{202C}") == "shopbew" && TextSafety.hadTricks("shop\u{202E}x"), "text safety: a right-to-left override is removed")
    check(TextSafety.clean("a\u{200B}b\u{2066}c\u{2069}\u{FEFF}") == "abc", "text safety: zero width space, isolates, byte order mark")
    check(TextSafety.clean("👨‍👩‍👧 Fix") == "👨‍👩‍👧 Fix" && !TextSafety.hadTricks("Müller & Söhne"), "text safety: emoji with joiners and umlauts stay")
    check(TextSafety.clean("a\u{0007}b\tc") == "ab\tc", "text safety: control characters, not tabs")

    // 494, 495, 496: links
    func v(_ s: String, _ known: [String] = []) -> SafeLink.Verdict { SafeLink.verdict(URL(string: s)!, known: known) }
    check(v("https://vercel.com/acme/shop") == .open && v("https://shop-git-main.vercel.app") == .open && v("https://github.com/acme/shop/pull/1") == .open,
          "safe link: the hosts' pages and deployments open")
    check(v("http://vercel.com") == .refuse && v("javascript:alert(1)") == .refuse && v("https://user:pw@vercel.com") == .refuse
          && v("https://vercel.com/\u{202E}x") == .refuse, "safe link: http, javascript, logins in links and hidden characters never")
    check(v("https://evil.example.org/login") == .ask("evil.example.org") && v("https://vercel.com.evil.example.org") == .ask("vercel.com.evil.example.org"),
          "safe link: another host asks first (also one that starts like ours)")
    check(v("https://shop.example.com/x", ["shop.example.com"]) == .open && v("https://www.shop.example.com", ["https://shop.example.com"]) == .open
          && v("https://notshop.example.com", ["shop.example.com"]) == .ask("notshop.example.com"), "safe link: the project's own domains")
    check(v("https://192.168.0.1/") == .ask("192.168.0.1") && SafeLink.question("x.example").contains("x.example"), "safe link: an IP address asks")

    // 484 to 487: the self-test
    var facts = SecurityCheck.Facts(passcode: true, biometrics: true, appLock: true, strictKeys: true, keyAgeDays: ["vercel": 10, "github": 30],
                                    osVersion: "26.1", newestMajor: 26)
    var items = SecurityCheck.run(facts)
    check(SecurityCheck.light(items) == .green && items.count == 7, "security check: all green \(items.filter { $0.light != .green }.map(\.id))")
    // Keychain.protection sets "when unlocked", with no tie to Face ID: the check says no more than that.
    check(items.first { $0.id == "strict" }.map { $0.detail.contains("unlocked") && !$0.detail.contains("Face ID") } == true, "security check: strict protection claims no Face ID binding")
    facts.osVersion = "18.7"
    check(SecurityCheck.run(facts).first { $0.id == "os" }?.light == .yellow, "security check: iOS 18 is one release behind 26, not many")
    facts.strictKeys = false
    check(SecurityCheck.light(SecurityCheck.run(facts)) == .yellow, "security check: one major behind and no strict keys are yellow")
    facts.osVersion = "17.7"; facts.passcode = false; facts.jailbreak = .suspect; facts.keyAgeDays = ["vercel": 200]
    items = SecurityCheck.run(facts)
    check(SecurityCheck.light(items) == .red && items.filter { $0.light == .red }.map(\.id) == ["passcode", "os", "integrity"], "security check: red findings")
    check(items.first { $0.id == "keys" }?.title.contains("vercel") == true, "security check: the old key's host")
    let share = SecurityCheck.shareText(items, appVersion: "1.4", now: at("2027-01-05T09:00:00Z"))
    check(share.hasPrefix("Deploy Center security check, 2027-01-05, app 1.4") && share.contains("FAIL No device passcode")
          && !share.contains("shop"), "security check: the text to share")

    // 478 to 480: check words
    let d = SHA256.digest(Data("deploycenter-link:1:abc".utf8))
    let w = CheckWords.words(digest: d)
    check(w.count == 4 && w.allSatisfy { CheckWords.list.contains($0) } && CheckWords.words(digest: d) == w, "check words: four fixed words")
    check(CheckWords.words(digest: SHA256.digest(Data("deploycenter-link:1:abd".utf8))) != w, "check words: another code, other words")
    check(CheckWords.words(digest: [0, 0, 0]) == ["alpha", "alpha", "alpha", "alpha"] && CheckWords.words(digest: [255, 255, 255]) == ["yeti", "yeti", "yeti", "yeti"]
          && CheckWords.words(digest: [1]) == [], "check words: the bits, in order")
    check(Set(CheckWords.list).count == 64, "check words: 64 different words")
    // The SHA-256 of "abc" is ba7816…: the same on the Mac (CryptoKit) and the phone (SHA256.swift), so the same words.
    check(CheckWords.words(digest: SHA256.digest(Data("abc".utf8))) == ["jazz", "kiwi", "sofa", "whiskey"], "check words: a known SHA-256 gives known words")

    // 470, 471: an error text with a key in a URL is masked
    let err = "The request to https://api.vercel.com/v6/deployments?token=Bearer abc failed: Authorization: Bearer vcp_1234567890abcdefghijklmnop"
    let masked = LogMask.mask(err) ?? ""
    check(!masked.contains("vcp_1234567890abcdefghijklmnop"), "log mask: a key in an error text is masked (\(masked))")

    // E383, E388: the page of managed settings and the switches the MDM holds
    let raw: [String: Any] = ["organizationName": "Example Co", "requireAppLock": true, "allowedProviders": ["vercel", "render"],
                              "keyMaxAgeDays": 90, "typoKey": 1, "supportURL": String(repeating: "x", count: 300) + "\u{202E}"]
    let rows = ManagedRows.rows(raw)
    check(rows.map(\.name) == ["requireAppLock", "organizationName", "supportURL", "allowedProviders", "keyMaxAgeDays", "typoKey"].sorted { a, b in
              let k = ManagedConfig.keys.map(\.name); return (k.firstIndex(of: a) ?? 999, a) < (k.firstIndex(of: b) ?? 999, b) },
          "managed rows: in the form's order, unknown keys last (\(rows.map(\.name)))")
    check(rows.first { $0.name == "requireAppLock" }?.value == "on" && rows.first { $0.name == "allowedProviders" }?.value == "vercel, render"
          && rows.first { $0.name == "keyMaxAgeDays" }?.value == "90", "managed rows: values as text")
    check(rows.first { $0.name == "supportURL" }.map { $0.value.count == 160 && !$0.value.contains("\u{202E}") } == true, "managed rows: long values cut, hidden characters gone")
    check(rows.last == ManagedRows.Row(name: "typoKey", value: "", unknown: true) && ManagedRows.rows(nil).isEmpty, "managed rows: an unknown key by name only")
    let mc = ManagedConfig.read(raw)
    check(ManagedRows.held(mc) == [.lock] && ManagedRows.held(ManagedConfig()).isEmpty && ManagedRows.note(mc) == "Set by Example Co"
          && ManagedRows.note(ManagedConfig()) == "Set by your organization", "managed rows: the switches the MDM holds")

    // E395: what a setup link sets, shown before it is used
    if case .success(let f) = SetupLink.parse("deploycenter://setup?v=1&providers=vercel,github&vercelTeam=team_abc&githubOrg=example-org&label=Example%20Co") {
        let sum = SetupLink.summary(f, current: nil)
        check(sum == ["Saves the Vercel team: team_abc", "From: Example Co"], "setup link: the summary names only what is saved (\(sum))")
        check(SetupLink.summary(f, current: "team_old").first == "Replaces your Vercel team team_old with team_abc."
              && SetupLink.summary(f, current: "team_abc").first?.hasPrefix("Nothing new") == true, "setup link: another team is replaced only when said")
    } else { check(false, "setup link: a good link parses") }
}
