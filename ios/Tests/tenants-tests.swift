// Deploy Center for iPhone — tests of the clients of an agency (IDEEN-74 R): labels, the client: filter's match, the
// overview, a report for one client only, the same name under two clients, Face ID for a sensitive client.

import Foundation

func runTenantsTests() {
    check(Tenants.clean("  Nord\n") == "Nord" && Tenants.clean(" ") == nil && Tenants.clean(String(repeating: "x", count: 90))?.count == 40,
          "tenants: a label is trimmed, one line and at most 40 characters")
    let d = UserDefaults(suiteName: "tenants-tests")!
    d.removePersistentDomain(forName: "tenants-tests")
    Tenants.set("Nord", for: "vercel/a", d); Tenants.set("Süd", for: "render/b", d); Tenants.set("", for: "render/b", d)
    check(Tenants.labels(d) == ["vercel/a": "Nord"], "tenants: a label is kept, an empty one removes it")
    check(Tenants.spotlightLabel(key: "vercel/a", labels: ["vercel/a": "Nord"], sensitive: []) == "Nord"
          && Tenants.spotlightLabel(key: "vercel/a", labels: ["vercel/a": "Nord"], sensitive: ["nord"]) == nil
          && Tenants.spotlightLabel(key: "vercel/x", labels: [:], sensitive: []) == nil, "tenants: Spotlight shows a client label, never a sensitive one")
    check(Tenants.client(key: "vercel/a", labels: ["vercel/a": "Nord"], center: "Marketing") == "Nord"
          && Tenants.client(key: "vercel/x", labels: [:], center: "Marketing") == "Marketing" && Tenants.client(key: "vercel/x", labels: [:], center: nil) == nil,
          "tenants: the label wins, else the cost center")
    check(Tenants.matches("Süd", "sud") && Tenants.matches("Nord", "NORD") && !Tenants.matches("Nordwest", "nord") && !Tenants.matches(nil, "nord"),
          "tenants: client: matches the whole name, case and accents aside")
    check(Tenants.query("Nord") == "client:Nord" && Tenants.query("Nord West") == "client:\"Nord West\"", "tenants: the query of one client")

    let g = Tenants.groups([.init(client: "Süd"), .init(client: "Nord", failed: true), .init(client: nil, failed: true),
                            .init(client: "Nord", waiting: true), .init(client: "Ost", failed: true), .init(client: "Ost", failed: true)])
    check(g.map(\.name) == ["Ost", "Nord", "Süd", Tenants.none], "tenants: the clients with most failures first, no client last")
    check(g[1] == Tenants.Group(name: "Nord", projects: 2, failed: 1, waiting: 1, building: 0), "tenants: the counts of a client")
    check(Tenants.shows(g) && !Tenants.shows(Tenants.groups([.init(client: "Nord"), .init(client: nil)])), "tenants: the overview shows from two clients on")
    check(Tenants.summary(g) == "3 clients · 6 projects · 4 failed · 1 waiting", "tenants: the summary line")
    check(Tenants.failingLine(g) == "Clients with failures: Ost (2), Nord (1)" && Tenants.failingLine(Tenants.groups([.init(client: "A")])) == nil,
          "tenants: the clients with failures as the top line")

    // 1135, 1136: a report for client A holds no name of client B.
    let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86_400.0
    let all = [WeeklyReport.Deploy(project: "north-shop", at: now - day, title: "Checkout faster", owner: "team-north", center: "Nord", account: "acc-north"),
               WeeklyReport.Deploy(project: "south-portal", at: now - day, failed: true, title: "South secret launch", owner: "team-south", center: "Süd", account: "acc-south"),
               WeeklyReport.Deploy(project: "loose-site", at: now - 2 * day, title: "Loose change")]
    let of: (String) -> String? = { ["north-shop": "Nord", "south-portal": "Süd"][$0] }
    let only = Tenants.only("nord", all, clientOf: of)
    check(only.map(\.project) == ["north-shop"] && only.allSatisfy { $0.account == nil && $0.center == nil }, "tenants: one client's deploys only, without account and center")
    let text = Tenants.report("Nord", all, clientOf: of, now: now, zone: TimeZone(identifier: "UTC")!)
    check(text.contains("north-shop") || text.contains("Checkout"), "tenants: the client's report names its own work")
    check(!["south", "Süd", "loose", "Loose", "acc-", "team-south"].contains(where: { text.contains($0) }), "tenants: the report of client A holds no name of client B")
    check(text.contains("client Nord"), "tenants: the report says which client it covers")

    check(Tenants.sameNames([("web", "Nord"), ("Web", "Süd"), ("api", "Nord"), ("api", "Nord"), ("docs", nil), ("docs", "Ost")]) == ["docs", "web"],
          "tenants: the same name under two clients")
    check(Tenants.sameNameNote([]) == nil && Tenants.sameNameNote(["web"])?.contains("web") == true, "tenants: the mix-up note")

    Tenants.setSensitive("Nord", true, d)
    check(Tenants.sensitive(d) == ["nord"], "tenants: a sensitive client is kept")
    check(Tenants.needsFaceID("NORD", sensitive: Tenants.sensitive(d), opened: []) && !Tenants.needsFaceID("Nord", sensitive: ["nord"], opened: ["nord"])
          && !Tenants.needsFaceID("Süd", sensitive: ["nord"], opened: []), "tenants: Face ID once per session for a sensitive client")
    check(Tenants.locked("Süd", wanted: ["sud"], sensitive: ["süd"], opened: []) && !Tenants.locked("Süd", wanted: ["sud"], sensitive: ["süd"], opened: ["süd"])
          && !Tenants.locked("Süd", wanted: [], sensitive: ["süd"], opened: []) && !Tenants.locked("Ost", wanted: ["ost"], sensitive: ["süd"], opened: [])
          && !Tenants.locked(nil, wanted: ["sud"], sensitive: ["süd"], opened: []), "tenants: a typed client: term asks for Face ID too")
    Tenants.setSensitive("nord", false, d)
    check(Tenants.sensitive(d).isEmpty, "tenants: a client is no longer sensitive")
    d.removePersistentDomain(forName: "tenants-tests")
}
