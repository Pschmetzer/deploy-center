// App tests: the dragged order of the pinned rows (PinOrder.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_pin_order() {
    expect("pin order: dragged first, the rest as they came", PinOrder.sorted(["a", "b", "c"], order: ["c"], key: { $0 }), ["c", "a", "b"])
    expect("pin order: no saved order changes nothing", PinOrder.sorted(["b", "a"], order: [], key: { $0 }), ["b", "a"])
    expect("pin order: a row takes the target's place", PinOrder.moved("c", onto: "a", shown: ["a", "b", "c"], old: []) ?? [], ["c", "a", "b"])
    expect("pin order: downwards too, pins of another tab keep theirs",
           PinOrder.moved("a", onto: "b", shown: ["a", "b"], old: ["x", "a"]) ?? [], ["b", "a", "x"])
    expect("pin order: onto itself or from an unpinned row does nothing",
           PinOrder.moved("a", onto: "a", shown: ["a"], old: []) == nil && PinOrder.moved("z", onto: "a", shown: ["a"], old: []) == nil, true)
    expect("build progress: half, and never full", [Row.progress(seconds: 60, usualMinutes: 2), Row.progress(seconds: 999, usualMinutes: 2)], [0.5, 0.95])
    expect("build text without motion: the usual time as a clock", Row.runningText("building", seconds: 65, usualMinutes: 3, still: true),
           "building · 1:05" + L(" of ≈ 3:00", " von ≈ 3:00"))
    expect("build text with motion: the usual minutes", Row.runningText("building", seconds: 65, usualMinutes: 3, still: false),
           "building · 1:05" + L(" (usually ~3 min)", " (meist ~3 Min)"))
    expect("group colour: the same for any spelling, always a known one",
           ProjectGroups.colorName("Team-A") == ProjectGroups.colorName("team-a") && ProjectColor(rawValue: ProjectGroups.colorName("x")) != nil, true)
}
