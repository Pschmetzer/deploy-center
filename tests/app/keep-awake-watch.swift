// What ends keeping awake by itself (KeepAwakeWatch.swift).
import Foundation

func suite_keep_awake_watch() {
    let t = Date(timeIntervalSince1970: 1_000_000)
    let first = KeepAwake.quiet(since: nil, working: false, now: t)
    expect("sessions: the first quiet read starts the clock", first.since == t && !first.over, true)
    expect("sessions: over after five quiet minutes", KeepAwake.quiet(since: t, working: false, now: t + 300).over, true)
    expect("sessions: not yet before that", KeepAwake.quiet(since: t, working: false, now: t + 299).over, false)
    expect("sessions: one that works starts over", KeepAwake.quiet(since: t, working: true, now: t + 900).since == nil, true)
    expect("sessions: an unreadable list keeps the Mac awake", KeepAwake.quiet(since: t, working: nil, now: t + 900).over, false)
}

func suite_keep_awake_strain() {
    expect("left: 1:59:59 is two hours, not one", KeepAwake.span(secondsLeft: 7199), "2 h 0 min")
    expect("left: 59:59 is a full hour", KeepAwake.span(secondsLeft: 3599), "1 h 0 min")
    expect("left: one second over the hour rounds up", KeepAwake.span(secondsLeft: 3601), "1 h 1 min")
    expect("left: whole minutes stay", KeepAwake.span(secondsLeft: 3540), "59 min")
    expect("left: never zero minutes", KeepAwake.span(secondsLeft: 0), "1 min")
    func strain(_ battery: Bool, _ percent: Int?, _ thermal: ProcessInfo.ThermalState, _ closed: Bool) -> KeepAwake.Strain? {
        KeepAwake.strain(onBattery: battery, percent: percent, thermal: thermal, lidClosed: closed)
    }
    expect("strain: 19 % on battery ends it", strain(true, 19, .nominal, false) == .battery, true)
    expect("strain: 20 % goes on", strain(true, 20, .nominal, false) == nil, true)
    expect("strain: 5 % on the charger goes on", strain(false, 5, .nominal, false) == nil, true)
    expect("strain: no battery, on the desk", strain(false, nil, .fair, true) == nil, true)
    expect("strain: hot and shut ends it", strain(false, 80, .serious, true) == .heat, true)
    expect("strain: hot and open goes on", strain(false, 80, .critical, false) == nil, true)
}
