// Round r8d: reading build logs a few at a time. All names are made up; no real call goes out (Tool.testRunner).

import Foundation

@MainActor func suite_r8d() {
    Tool.testRunner = { args in
        if args.last == "bad" { throw CocoaError(.fileReadUnknown) }
        return Data("log of \(args.last ?? "")".utf8)
    }
    defer { Tool.testRunner = nil }
    var got: [String?]?
    Task { @MainActor in got = await LogRead.all([["a"], ["bad"], ["c"], ["d"], ["e"], ["f"]], limit: 2) }
    let end = Date().addingTimeInterval(5)
    while got == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    expect("log read: in order, a failure is nil", got?.map { $0 ?? "-" } ?? [], ["log of a", "-", "log of c", "log of d", "log of e", "log of f"])
}
