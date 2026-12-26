// The disk map's actions (app/DiskMap.swift): "Move to the Trash …" only inside the standard folders of the home folder.
import AppKit

func suite_disk_map() {
    let h = "/Users/you"
    expect("map: demo mode names no folder", DiskMapText.short(h + "/code/acme-shop", demo: true).contains("acme"), false)
    expect("map: an error quotes no file name", Demo.fileError("“acme-offer.pdf” couldn’t be moved.", demo: true).contains("acme"), false)
    expect("map: off, the error stays", Demo.fileError("“acme-offer.pdf”", demo: false), "“acme-offer.pdf”")
    expect("map: a folder in Downloads", DiskMapText.trashable(h + "/Downloads/old-videos", home: h), true)
    expect("map: Downloads itself", DiskMapText.trashable(h + "/Downloads", home: h), false)
    expect("map: a project named like a standard folder", DiskMapText.trashable(h + "/code/MusicPlayer", home: h), false)
    expect("map: a folder that only starts with the name", DiskMapText.trashable(h + "/DesktopClient/build", home: h), false)
    expect("map: outside the home folder", DiskMapText.trashable("/Volumes/x/Movies/a", home: h), false)
    let checked = Date(timeIntervalSince1970: 0)
    expect("disk: the slow checks say when", DiskSpaceSection.decideTitle(checked: checked).contains(uiTimeOrDay(checked)), true)
    // The confirmation names the days the CLI reports, also ones set outside the app.
    expect("disk: days from the CLI", DiskModel.days(Data("3\n".utf8)) ?? 0, 3)
    expect("disk: a value set elsewhere is a choice", DiskModel.dayChoices(21), [3, 7, 14, 21, 30])
}

func suite_disk_idle_result() {
    func r(_ json: String) -> DiskIdleApplied { try! JSONDecoder().decode(DiskIdleApplied.self, from: Data(json.utf8)) }
    expect("idle: all moved", DiskIdleText.problem(r(#"{"moved":true,"count":2,"failed":0}"#), name: "x") == nil, true)
    expect("idle: nothing moved", DiskIdleText.problem(r(#"{"moved":false}"#), name: "x") != nil, true)
    expect("idle: partly moved", DiskIdleText.problem(r(#"{"moved":true,"count":1,"failed":1}"#), name: "x") != nil, true)
}

func suite_disk_map_sizes() {
    func n(_ p: String, _ kb: Int) -> DiskMap.Node { try! JSONDecoder().decode(DiskMap.Node.self, from: Data(#"{"kb":\#(kb),"path":"\#(p)","kind":"x"}"#.utf8)) }
    let all = [n("/a", 100), n("/a/b", 60), n("/a/b/c", 20), n("/a/bb", 5)]
    let cut = DiskMap.without(all[1], in: all)
    expect("map: the folder and its content go", cut.nodes.map(\.path), ["/a", "/a/bb"])
    expect("map: the parent shrinks", cut.nodes.map(\.kb), [40, 5])
    let back = DiskMap.restoring(all[1], cut.removed, in: cut.nodes)
    expect("map: undo restores the sizes", back.map(\.kb).reduce(0, +), 185)
    expect("map: undo after a new scan changes nothing", DiskMap.restoring(all[1], cut.removed, in: all).count, 4)
}

func suite_disk_sizes() {
    // The steps before "Free up space" read in the app's language, with the script's numbers.
    let deps = DiskText.stepWhat("deps", "node_modules and build output of projects unchanged for 14 days (3 folders; npm install or the next build brings them back)")
    expect("free: a step in the app's language, with days and count", deps.contains(L("unchanged for 14 days", "seit 14 Tagen unverändert")) && deps.hasSuffix(L(" (3 folders)", " (3 Ordner)")), true)
    expect("free: a step without numbers", DiskText.stepWhat("npm", "npm cache clean --force") != "npm cache clean --force", true)
    expect("free: an unknown step keeps the script's text", DiskText.stepWhat("new-step", "something new"), "something new")
    expect("size: GB in the app's language, decimal", DiskText.gb(1_000_000_000 / 1024 * 3 / 2), L("1.5 GB", "1,5 GB"))
    expect("size: MB under 1 GB", DiskText.size(350_000_000 / 1024), "350 MB")
    expect("size: partial measurement", DiskText.measured(0, timedOut: true, stale: false), L("unknown", "unbekannt"))
    expect("size: part of a measurement", DiskText.measured(2_000_000, timedOut: true, stale: false), L("at least \(DiskText.gb(2_000_000))", "mind. \(DiskText.gb(2_000_000))"))
    let r = try! JSONDecoder().decode(DiskFreeResult.self, from: Data(#"{"deleted":true,"failed":1,"steps":[{"id":"npm","status":"failed"},{"id":"pip","status":"ok"}]}"#.utf8))
    expect("free: one failed step, named", DiskText.failedSteps(r), L(", 1 step failed: npm cache", ", 1 Schritt fehlgeschlagen: npm-Cache"))
}

func suite_disk_lists() {
    func n(_ p: String, _ kb: Int) -> DiskMap.Node { try! JSONDecoder().decode(DiskMap.Node.self, from: Data(#"{"kb":\#(kb),"path":"\#(p)","kind":"x"}"#.utf8)) }
    let t = DiskMap.tree([n("/a", 100), n("/a/x/deep", 60), n("/a/b", 10), n("/a/b/c", 5), n("/ab", 1)])
    expect("tree: roots", t.roots.map(\.path), ["/a", "/ab"])
    expect("tree: nearest listed parent, biggest first", (t.children["/a"] ?? []).map(\.path), ["/a/x/deep", "/a/b"])
    expect("tree: grandchild", (t.children["/a/b"] ?? []).map(\.path), ["/a/b/c"])
    expect("du: several lines", DiskRules.duSizes("12\t/t/a\n3\t/t/b c\n") == ["/t/a": 12, "/t/b c": 3], true)
    let g = try! JSONDecoder().decode(DiskDupes.self, from: Data(#"{"minMB":500,"groups":[{"hash":"h","kb":10,"paths":["/a","/b","/c"]}]}"#.utf8)).groups
    var now = g; now[0].paths = ["/a", "/c"]
    expect("undo: copy back in its group", DupeRules.restoring(["/b"], from: g, into: now)[0].paths, ["/a", "/b", "/c"])
    expect("undo: group back", DupeRules.restoring(["/b"], from: g, into: [])[0].paths, ["/a", "/b", "/c"])
    // A cached list: the copy the rule would keep may be gone; never all copies to the Trash.
    let ms: [String: Date] = ["/a": Date(timeIntervalSince1970: 1), "/b": Date(timeIntervalSince1970: 2), "/c": Date(timeIntervalSince1970: 3)]
    expect("dupes: kept copy gone, the rule picks among the rest", DupeRules.toTrash(["/a", "/b", "/c"], rule: .newest, mtimes: ms, exists: { $0 != "/c" }), ["/a"])
    expect("dupes: one copy left, nothing to the Trash", DupeRules.toTrash(["/a", "/b", "/c"], rule: .newest, mtimes: ms, exists: { $0 == "/a" }), [String]())
    expect("dupes: all there, as before", DupeRules.toTrash(["/a", "/b", "/c"], rule: .newest, mtimes: ms, exists: { _ in true }), ["/a", "/b"])
    expect("dupes: one by hand while another is there", DupeRules.mayTrash("/a", in: g, exists: { $0 != "/b" }), true)
    expect("dupes: not the last copy that is there", DupeRules.mayTrash("/a", in: g, exists: { $0 == "/a" }), false)
    expect("dupes: a file in no group", DupeRules.mayTrash("/z", in: g, exists: { _ in false }), true)
    expect("dupes: a folder is no copy", DupeRules.fileExists(NSTemporaryDirectory()), false)
    let f = try! JSONDecoder().decode(DiskLarge.self, from: Data(#"{"minMB":1,"files":[{"path":"/x/new.mov","name":"new.mov","kb":9,"kind":"video","group":"other","modified":200},{"path":"/x/unknown","name":"unknown","kb":8,"kind":"other","group":"other"},{"path":"/x/old.zip","name":"old.zip","kb":7,"kind":"archive","group":"other","modified":100}]}"#.utf8)).files
    expect("large: longest untouched first, unknown last", DiskLargeText.arrange(f, search: "", oldestFirst: true).map(\.name), ["old.zip", "new.mov", "unknown"])
    expect("large: search", DiskLargeText.arrange(f, search: "OLD", oldestFirst: false).map(\.name), ["old.zip"])
    expect("large: running app", DiskLargeText.isRunning("/Applications/A.app", in: ["/Applications/A.app"]), true)
}
