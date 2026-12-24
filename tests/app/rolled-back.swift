// Rolled-back commits (RolledBack.swift, rolled-back.json): which waiting head "Deploy all" leaves out.
import Foundation

func suite_rolledBack() {
    let d = Data(#"{"vercel/web":{"abcdef1234567":1}}"#.utf8)
    expect("rolled back: that head is held", RolledBack.holds(d, platform: "vercel", name: "web", head: "abcdef1234567"), true)
    expect("rolled back: a short head matches too", RolledBack.holds(d, platform: "vercel", name: "web", head: "abcdef1"), true)
    expect("rolled back: a newer commit goes", RolledBack.holds(d, platform: "vercel", name: "web", head: "1234567abcdef"), false)
    expect("rolled back: the same name on another platform goes", RolledBack.holds(d, platform: "render", name: "web", head: "abcdef1234567"), false)
    expect("rolled back: no file holds nothing", RolledBack.holds(nil, platform: "vercel", name: "web", head: "abcdef1234567"), false)
    expect("rolled back: an unknown head is not held", RolledBack.holds(d, platform: "vercel", name: "web", head: nil), false)
}
