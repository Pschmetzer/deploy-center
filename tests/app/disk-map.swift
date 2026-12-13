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
