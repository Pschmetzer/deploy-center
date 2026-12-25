// Settings opens beside the main window (SettingsPlacement.swift).
import Foundation

func suite_settings_placement() {
    let screen = CGRect(x: 0, y: 0, width: 2000, height: 1200)
    let size = CGSize(width: 560, height: 600)
    func at(_ main: CGRect) -> String {
        guard let p = SettingsPlacement.origin(size: size, main: main, visible: screen) else { return "-" }
        return "\(Int(p.x)),\(Int(p.y))"
    }
    expect("settings place: right of the main window", at(CGRect(x: 100, y: 300, width: 800, height: 700)), "912,400")
    expect("settings place: else left of it", at(CGRect(x: 1000, y: 300, width: 800, height: 700)), "428,400")
    expect("settings place: no room on either side", at(CGRect(x: 300, y: 300, width: 1400, height: 700)), "-")
    expect("settings place: never below the screen", at(CGRect(x: 100, y: 0, width: 800, height: 400)), "912,0")
}
