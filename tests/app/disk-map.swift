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
