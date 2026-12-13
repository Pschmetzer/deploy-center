// The disk map's actions (app/DiskMap.swift): "Move to the Trash …" only inside the standard folders of the home folder.
import AppKit

func suite_disk_map() {
    let h = "/Users/you"
    expect("map: a folder in Downloads", DiskMapText.trashable(h + "/Downloads/old-videos", home: h), true)
    expect("map: Downloads itself", DiskMapText.trashable(h + "/Downloads", home: h), false)
    expect("map: a project named like a standard folder", DiskMapText.trashable(h + "/code/MusicPlayer", home: h), false)
    expect("map: a folder that only starts with the name", DiskMapText.trashable(h + "/DesktopClient/build", home: h), false)
    expect("map: outside the home folder", DiskMapText.trashable("/Volumes/x/Movies/a", home: h), false)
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
    expect("size: GB in the app's language, decimal", DiskText.gb(1_000_000_000 / 1024 * 3 / 2), L("1.5 GB", "1,5 GB"))
    expect("size: MB under 1 GB", DiskText.size(350_000_000 / 1024), "350 MB")
    expect("size: partial measurement", DiskText.measured(0, timedOut: true, stale: false), L("at least 0.0 GB", "mind. 0,0 GB"))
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
    let f = try! JSONDecoder().decode(DiskLarge.self, from: Data(#"{"minMB":1,"files":[{"path":"/x/new.mov","name":"new.mov","kb":9,"kind":"video","group":"other","modified":200},{"path":"/x/unknown","name":"unknown","kb":8,"kind":"other","group":"other"},{"path":"/x/old.zip","name":"old.zip","kb":7,"kind":"archive","group":"other","modified":100}]}"#.utf8)).files
    expect("large: longest untouched first, unknown last", DiskLargeText.arrange(f, search: "", oldestFirst: true).map(\.name), ["old.zip", "new.mov", "unknown"])
    expect("large: search", DiskLargeText.arrange(f, search: "OLD", oldestFirst: false).map(\.name), ["old.zip"])
    expect("large: running app", DiskLargeText.isRunning("/Applications/A.app", in: ["/Applications/A.app"]), true)
}
