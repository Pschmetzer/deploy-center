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
    expect("group: names sorted and unique", ProjectGroups.names(d), ["a", "b"])
}
