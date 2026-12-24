// Sleep with the lid closed (KeepAwake.swift): turned back on only when the app turned it off, else a warning.
import Foundation

func suite_keep_awake_lid() {
    expect("lid: pmset says off", KeepAwake.lidOff(pmset: " standby  1\n SleepDisabled\t\t1\n hibernatemode 3"), true)
    expect("lid: pmset says on", KeepAwake.lidOff(pmset: " SleepDisabled  0\n"), false)
    expect("lid: no line, on", KeepAwake.lidOff(pmset: "System-wide power settings:\n"), false)
    expect("lid: sleep on, nothing to do", KeepAwake.lidEnd(lidOff: false, setByApp: true) == .none, true)
    expect("lid: the app turned it off, back on", KeepAwake.lidEnd(lidOff: true, setByApp: true) == .restore, true)
    expect("lid: turned off elsewhere, a warning", KeepAwake.lidEnd(lidOff: true, setByApp: false) == .warn, true)
    let held = AwakeHolder.parse("""
    Assertion status system-wide:
       PreventUserIdleSystemSleep    1
    Listed by owning process:
       pid 412(caffeinate): [0x0000a1b2000700d1] 01:12:34 PreventUserIdleSystemSleep named: "caffeinate command-line tool"
       pid 98(powerd): [0x0000a1b2000700d2] 00:00:05 UserIsActive named: "a key was pressed"
    """)
    expect("awake: who holds it, what keeps nothing awake left out", held.map { "\($0.pid) \($0.name) \($0.since) \($0.reason)" },
           ["412 caffeinate 01:12:34 caffeinate command-line tool"])
}

func suite_keep_awake_watcher() {
    let on = KeepAwake.lidScript(off: true, flag: "/tmp/a b/o'x/lid-awake", pid: 42)
    expect("lid: off starts the watcher in the same call", on.contains("disablesleep 1 && { /bin/sh -c ") && on.contains("2>&1 & }"), true)
    expect("lid: the flag's path is quoted for the shell and for AppleScript", on.contains(#"lid-watch '/tmp/a b/o'\\''x/lid-awake' 42 "#), true)
    expect("lid: the watcher's quotes are escaped", on.contains(#"while [ -e \"$1\" ]"#), true)
    expect("lid: back on starts nothing", KeepAwake.lidScript(off: false, flag: "/f", pid: 42),
           #"do shell script "/usr/bin/pmset -a disablesleep 0" with administrator privileges"#)
}
