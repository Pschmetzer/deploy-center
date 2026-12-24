// Wall display (WallDisplay.swift): the state a tile shows and the order of the wall.
import Foundation

func suite_wall_display() {
    var live = item(last: "a", head: "a"); live.changed = false
    var waiting = item(changed: true)
    var broken = item(changed: true); broken.state = .failed("boom")
    var busy = item(changed: true); busy.building = true
    expect("wall: live", WallTile.of(live), WallTile.live)
    expect("wall: waiting", WallTile.of(waiting), WallTile.waiting)
    expect("wall: failed", WallTile.of(broken), WallTile.failed)
    expect("wall: building", WallTile.of(busy), WallTile.running)
    waiting.selected = false
    expect("wall: failed first, live last", WallTile.sorted([live, waiting, busy, broken]).map(WallTile.of), [WallTile.failed, .running, .waiting, .live])
    expect("wall: all lists current says nothing", WallTile.staleNote([]) == nil, true)
    expect("wall: a stale list is named", WallTile.staleNote(["Vercel", "Render"])?.contains("Vercel, Render") ?? false, true)
    expect("wall: no pause says nothing", WallTile.pauseNote(until: nil) == nil, true)
    expect("wall: a pause is named", WallTile.pauseNote(until: Date().addingTimeInterval(3600)) != nil, true)
    let idle = [(project: "vercel/gone", last: Date(timeIntervalSince1970: 0)), (project: "vercel/here", last: Date(timeIntervalSince1970: 1))]
    expect("idle: deleted projects drop out", WeekGoals.existing(idle, keys: ["vercel/here"], loaded: ["vercel"]).map(\.project), ["vercel/here"])
    expect("idle: an unloaded platform keeps its entries", WeekGoals.existing(idle, keys: [], loaded: []).count, 2)
    expect("idle: another platform is not judged", WeekGoals.existing(idle, keys: [], loaded: ["render"]).count, 2)
    expect("idle: the platform spelling does not matter", WeekGoals.existing([(project: "vercel/Shop", last: Date())], keys: [WeekGoals.canonical("Vercel/Shop")], loaded: ["vercel"]).count, 1)
}
