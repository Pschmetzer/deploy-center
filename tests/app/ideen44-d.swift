// IDEEN-44, app: fixes from a code review. All names are made up.

import Foundation

private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

@MainActor func suite_ideen44_d() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // 1, 9: the redirect line; the target is a stand-in in demo mode only.
    let asked = URL(string: "https://example.com")!
    let oldDemo = UserDefaults.standard.object(forKey: "demoMode")
    UserDefaults.standard.set(false, forKey: "demoMode")
    expect("d44 redirect line", Store.landingText(asked: asked, target: "other.example.net"), "https://example.com → other.example.net")
    UserDefaults.standard.set(true, forKey: "demoMode")
    expect("d44 redirect target masked", Store.landingText(asked: asked, target: "other.example.net").contains("other.example.net"), false)
    UserDefaults.standard.set(oldDemo, forKey: "demoMode")

    // 3: only a portal's own answer counts as offline.
    expect("d44 portal: server error is online", Store.captiveAnswerIsOpen(code: 503, body: ""), true)
    expect("d44 portal: no status is online", Store.captiveAnswerIsOpen(code: nil, body: ""), true)
    expect("d44 portal: redirect status", Store.captiveAnswerIsOpen(code: 302, body: ""), false)
    expect("d44 portal: redirected elsewhere", Store.captiveAnswerIsOpen(code: 200, body: "Success", redirected: true), false)

    // 4: unknown is no success.
    let sum = Store.summary([(.done(nil), false)], unknown: 1)
    expect("d44 previews are not counted as live", Store.summary([], previews: 3).title, L("0 live, 0 failed, 3 previews ready", "0 live, 0 fehlgeschlagen, 3 Vorschauen fertig"))
    expect("d44 unknown run is not ok", sum.ok, false)
    expect("d44 unknown run is named", sum.title, L("1 live, 0 failed, 1 unknown", "1 live, 0 fehlgeschlagen, 1 unbekannt"))

    // 5: the unknown note has the failed sound.
    expect("d44 unknown is a failed sound", NotifySound.of(category: NotifyRouter.unknownCategory, id: "x") == .failed, true)

    // 6: before 7:00, "until tomorrow" ends today.
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    expect("d44 pause at 1:00 ends today", RefreshPause.tomorrow(after: Date(timeIntervalSince1970: 3_600), calendar: utc).timeIntervalSince1970, 25_200.0)
    expect("d44 pause at 7:00 ends tomorrow", RefreshPause.tomorrow(after: Date(timeIntervalSince1970: 25_200), calendar: utc).timeIntervalSince1970, 111_600.0)

    // 7: a wait ends without a slot, and a release goes to who still waits.
    let gate = ToolGate(slots: 1), got = Answers()
    Task.detached {
        let first = try? await gate.acquire(rank: 0)
        got.add("first \(first == true)")
        let second = try? await gate.acquire(rank: 0, limit: 0.05)
        got.add("second \(second == true)")
        gate.release()
        let third = try? await gate.acquire(rank: 1, limit: 1)
        got.add("third \(third == true)")
    }
    spin { got.all.count == 3 }
    expect("d44 gate", got.all, ["first true", "second false", "third true"])

    // 8: safety options stay, wrong types are refused, the preview names the values.
    let file = Data(#"{"deployCenterSettings":1,"appPreferences":{"undoSeconds":0,"watchMinutes":5,"notifications":false,"compactRows":1,"refreshMinutes":true,"maxParallel":2,"hideDock":true}}"#.utf8)
    let d = UserDefaults(suiteName: testSuite("ideen44-d"))!
    d.removePersistentDomain(forName: testSuite("ideen44-d"))
    expect("d44 only fitting, harmless options", SettingsTransfer.apply(file, to: d), 2)
    let written = Set((d.persistentDomain(forName: testSuite("ideen44-d")) ?? [:]).keys)
    expect("d44 safety options and wrong types stay out", written.sorted(), ["hideDock", "maxParallel"])
    let preview = SettingsTransfer.previewLines(file)
    expect("d44 preview", [preview.contains("maxParallel = 2"), preview.contains("undoSeconds = 0")], [true, true])
    expect("d44 every option has a default", SettingsTransfer.keys.filter { SettingsTransfer.defaults[$0] == nil }, [String]())
    d.removePersistentDomain(forName: testSuite("ideen44-d"))

    // 11: a read of the status drops the reasons of allowances that are gone, and only those.
    let a = UserDefaults(suiteName: testSuite("ideen44-d-allow"))!
    a.removePersistentDomain(forName: testSuite("ideen44-d-allow"))
    AllowanceReason.set("release night", for: "vercel:shop", a)
    AllowanceReason.set("old one", for: "vercel:blog", a)
    let now = Date(timeIntervalSince1970: 1_000)
    AllowanceReason.sync([AutoDeployAllowance(platform: "vercel", project: "shop", expiresAt: Date(timeIntervalSince1970: 9_000))], now: now, a)
    expect("d44 running reason kept", AllowanceReason.all(a), ["vercel:shop": "release night"])
    a.removePersistentDomain(forName: testSuite("ideen44-d-allow"))

    // 100: what a tried key's answer means.
    expect("d44 key accepted", RenderKeyTest.verdict(code: 200).ok, true)
    expect("d44 key refused", RenderKeyTest.verdict(code: 401).text, KeyProblem.wrong.text)
    expect("d44 key not in the address", RenderKeyTest.request("rnd_madeup12345")?.url?.absoluteString.contains("rnd_") ?? true, false)
}
