// The accounts card draws from one read of the settings and the keychain (Accounts.swift, AccountsSnapshot).
import Foundation

func suite_accounts_snapshot() {
    let suite = testSuite("accounts-snapshot")
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    d.set(["Work", "Side"], forKey: "accounts.names.render")
    d.set("Work", forKey: "accounts.active.render")
    d.set("Old", forKey: "accounts.stale.render")
    d.set(1_000.0, forKey: "accounts.last.render.Side")
    var asked: [String] = []
    let now = Date(timeIntervalSince1970: 10 * 86_400)
    let all = AccountsSnapshot.read(hosts: ["render", "fly"], d, seen: ["render": 7 * 86_400], now: now) { service, name in
        asked.append(service + "/" + name); return name != "Side"
    }
    let r = all["render"]
    expect("accounts snapshot: names and marks", r?.names == ["Work", "Side"] && r?.active == "Work" && r?.stale == "Old", true)
    expect("accounts snapshot: age of the active key", r?.keyDays == 3, true)
    expect("accounts snapshot: last active", r?.lastActive["Side"] == Date(timeIntervalSince1970: 1_000), true)
    expect("accounts snapshot: the missing key", r?.keyMissing == ["Side"], true)
    expect("accounts snapshot: the keychain is asked once per account", asked == ["deploy-center-accounts-render/Work", "deploy-center-accounts-render/Side"], true)
    expect("accounts snapshot: a host without accounts", all["fly"]?.names.isEmpty == true && all["fly"]?.keyDays == nil, true)
    d.removePersistentDomain(forName: suite)
}
