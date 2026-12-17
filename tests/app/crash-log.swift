// CrashLog (Tool.swift): the line an uncaught exception leaves in DeployCenter.log.
import Foundation

func suite_crash_log() {
    let l = CrashLog.line(name: "NSRangeException", reason: "index 5 beyond bounds", stack: ["0 App frame a", "1 App frame b"])
    expect("crash log: starts with the time and says CRASH", l.contains("  CRASH uncaught exception NSRangeException: index 5 beyond bounds"), true)
    expect("crash log: the stack is indented under it", l.contains("\n    0 App frame a\n    1 App frame b\n"), true)
    expect("crash log: no reason is said", CrashLog.line(name: "X", reason: nil, stack: []).contains("no reason"), true)
    let many = CrashLog.line(name: "X", reason: "r", stack: (0..<40).map { "f\($0)" })
    expect("crash log: only the first 12 frames", many.contains("f11") && !many.contains("f12"), true)
}
