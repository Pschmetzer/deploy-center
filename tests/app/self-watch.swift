// App tests: when the app's own memory is worth a note (SelfWatch.swift).

import Foundation

func suite_self_watch() {
    func r(_ minute: Double, _ mb: UInt64) -> (at: Date, bytes: UInt64) { (Date(timeIntervalSince1970: minute * 60), mb << 20) }
    expect("self watch: calm", SelfWatch.alarming([r(0, 160), r(1, 170), r(2, 400)]), false)
    expect("self watch: 500 MB within two minutes", SelfWatch.alarming([r(0, 160), r(1, 300), r(2, 700)]), true)
    expect("self watch: slow growth below 1 GB", SelfWatch.alarming([r(0, 160), r(30, 900)]), false)
    expect("self watch: past 1 GB", SelfWatch.alarming([r(0, 1100)]), true)
}
