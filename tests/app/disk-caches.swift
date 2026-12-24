// The list before app caches are deleted (DiskCaches.swift): the total of the ticked ones and what gets saved.
import Foundation

func suite_disk_caches() {
    let json = #"{"items":[{"name":"a.app","kb":100,"keep":false},{"name":"b.music","kb":40,"keep":true},{"name":"c.slow","kb":null,"keep":false}]}"#
    guard let p = try? JSONDecoder().decode(DiskCachesPlan.self, from: Data(json.utf8)) else { expect("caches: the plan decodes", false, true); return }
    expect("caches: the total leaves the kept one out", p.kb(keeping: ["b.music"]) == 100, true)
    expect("caches: an unmeasured ticked folder makes the total a floor", p.partial(keeping: ["b.music"]), true)
    expect("caches: kept, it does not", p.partial(keeping: ["c.slow"]), false)
    expect("caches: unchanged ticks save nothing", p.changes(to: ["b.music"]).isEmpty, true)
    expect("caches: new ticks are saved", p.changes(to: ["a.app"]) == [["disk", "cache-keep", "add", "a.app"], ["disk", "cache-keep", "remove", "b.music"]], true)
}
