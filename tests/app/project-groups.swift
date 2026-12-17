// App tests: own project groups and the group: search (ProjectGroups.swift).

import Foundation

@MainActor func suite_project_groups() {
    expect("group: name cleaned", ProjectGroups.clean("  Team  A "), "Team-A")
    expect("group: empty stays empty", ProjectGroups.clean("   "), "")
    expect("group: cut at 30", ProjectGroups.clean(String(repeating: "x", count: 50)).count, 30)
    expect("group: operator read", SearchQuery("group:team-a api").group ?? "nil", "team-a")
    expect("group: the rest stays a word", SearchQuery("group:team-a api").terms, ["api"])
    let d = UserDefaults(suiteName: "groups-test-\(UUID().uuidString)")!
    d.set(["vercel/1": "b", "vercel/2": "a", "vercel/3": "a"], forKey: ProjectGroups.key)
    ProjectGroups.setKey("vercel/9", "New Team", d)
    expect("group: a dropped row joins the group", ProjectGroups.table(d)["vercel/9"] ?? "nil", "New-Team")
    ProjectGroups.setKey("vercel/9", "", d)
    expect("group: dropped on nothing leaves it", ProjectGroups.table(d)["vercel/9"] == nil, true)
    expect("group: the chip toggles its operator", SearchQuery.toggled("api", "group:team-a"), "api group:team-a")
    expect("group: names sorted and unique", ProjectGroups.names(d), ["a", "b"])
    // The search completes the person's own groups.
    let saved = UserDefaults.standard.object(forKey: ProjectGroups.key)
    UserDefaults.standard.set(["vercel/1": "Team-A"], forKey: ProjectGroups.key)
    expect("group: completed in the search", SearchQuery.completions(for: "api group:te"), ["group:team-a"])
    if let saved { UserDefaults.standard.set(saved, forKey: ProjectGroups.key) } else { UserDefaults.standard.removeObject(forKey: ProjectGroups.key) }
}
