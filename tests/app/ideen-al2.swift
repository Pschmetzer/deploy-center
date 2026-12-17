// Fixes from the list "Mac app A-L" (17.12.2026), batch 2: accounts.
import Foundation

private final class RefusingSecrets: SecretStore {
    func read(service: String, account: String) -> String? { "k" }
    func write(_ secret: String, service: String, account: String) -> Bool { true }
    func delete(service: String, account: String) -> Bool { false }
}

func suite_ideen_al2() {
    expect("al2: a plain label stays", Accounts.cleanLabel("Arbeit"), "Arbeit")
    expect("al2: a Cyrillic look-alike inside a Latin word is refused", Accounts.cleanLabel("\u{410}rbeit") == nil, true)
    expect("al2: an all-Cyrillic label is fine", Accounts.cleanLabel("\u{0420}\u{0430}\u{0431}\u{043E}\u{0442}\u{0430}") != nil, true)
    expect("al2: a decomposed umlaut becomes one character", Accounts.cleanLabel("Mu\u{308}ller")?.count ?? 0, 6)
    let d = UserDefaults(suiteName: "al2-\(UUID().uuidString)")!
    let ok = FakeSecrets()
    expect("al2: add works", Accounts.add(host: "vercel", label: "Work", key: "abc123", secrets: ok, d), true)
    expect("al2: remove works", Accounts.remove(host: "vercel", label: "Work", secrets: ok, d), true)
    expect("al2: the name is gone", Accounts.names("vercel", d), [])
    _ = Accounts.add(host: "vercel", label: "Work", key: "abc123", secrets: ok, d)
    expect("al2: a refused delete is reported", Accounts.remove(host: "vercel", label: "Work", secrets: RefusingSecrets(), d), false)
    expect("al2: and the name stays", Accounts.names("vercel", d), ["Work"])
}
