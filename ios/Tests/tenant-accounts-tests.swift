// Deploy Center for iPhone — tests of an ended client (IDEEN-74 R 1143, 1144). In ios/test.sh only: Accounts.swift
// needs the keychain.

import Foundation

func runTenantAccountsTests() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var north = Account(provider: "vercel", id: "n1", label: "Nord")
    let south = Account(provider: "render", id: "s1", label: "Süd")
    check(Tenants.reads(north), "tenants: an active account is read")
    north.ended = now
    check(!Tenants.reads(north) && Accounts.schedule([north, south], active: nil, remaining: [:], parallel: 2) == [["s1"]],
          "tenants: an ended client's account is not read any more")
    check(Accounts.inventory([north], now: now).contains("ended"), "tenants: the inventory says ended")
    let r = Tenants.removal(client: "nord", accounts: [north, south], labels: ["vercel/a": "Nord", "render/b": "Süd", "vercel/c": "nord"],
                            projectKeys: ["vercel/x"], historyKeys: ["vercel/x", "vercel/a", "render/b"])
    check(r.keys == ["vercel.n1"] && r.labels == ["vercel/a", "vercel/c"] && r.history == ["vercel/x", "vercel/a"] && !r.defaults.contains { $0.contains("s1") },
          "tenants: deleting a client takes its keys, labels and history, nothing of another client")
    let text = Tenants.removalReport(client: "Nord", r, now: now)
    check(text.contains("Nord") && text.contains("Keys: 1") && !text.contains("vercel.n1") && text.contains("audit log stays"),
          "tenants: the deletion report counts, names no key and says the audit log stays")
}
