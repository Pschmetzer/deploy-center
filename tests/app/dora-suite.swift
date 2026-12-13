// DORA metrics (Dora.swift, `deploys dora`): reading the report, durations, the toast line.
import Foundation

func suite_dora() {
    let json = #"{"days":30,"project":null,"deploys":4,"perDay":0.13,"leadTime":45000,"leadSamples":2,"changeFailureRate":25,"rolledBack":1,"timeToRestore":4500,"restores":2,"bands":{"frequency":"medium","leadTime":"elite","changeFailureRate":"low","timeToRestore":"high"}}"#
    let r = DoraReport.parse(Data(json.utf8))
    expect("dora: read", "\(r?.deploys ?? 0) \(r?.bands.leadTime ?? "")", "4 elite")
    expect("dora: a broken answer is nil", DoraReport.parse(Data("[]".utf8)) == nil, true)
    expect("dora: durations", [DoraReport.duration(600), DoraReport.duration(45000), DoraReport.duration(300_000)], ["10m", "12.5h", "3.5d"])
    expect("dora: the line", r?.line ?? "", L("DORA: 4 live · lead time 12.5h · failure rate 25% · restore 1.2h", "DORA: 4 live · Vorlaufzeit 12.5h · Fehlerquote 25% · Wiederherstellung 1.2h"))
    let empty = DoraReport.parse(Data(#"{"days":30,"deploys":0,"perDay":0,"leadTime":null,"changeFailureRate":null,"timeToRestore":null,"bands":{"frequency":null,"leadTime":null,"changeFailureRate":null,"timeToRestore":null}}"#.utf8))
    expect("dora: nothing yet", empty?.line ?? "", "DORA: " + L("0 live", "0 live"))
    MainActor.assumeIsolated {
        expect("dora: in the palette", PaletteCommands.all(Store()).map(\.id).contains("action.dora"), true)
    }
}
