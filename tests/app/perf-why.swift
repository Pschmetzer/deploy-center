// "Why is my Mac slow?" (PerfWhy.swift, `deploys perf why`): the sentence, and which calls the button ends.
import Foundation

func suite_perf_why() {
    let json = #"{"kind":"session","session":"aaaa1111","folder":"shop","run":"vitest","stuck":true,"cores":6,"minutes":40,"calls":[{"pid":7,"ageS":2400,"command":"npm test"}]}"#
    let w = try? JSONDecoder().decode(PerfWhy.self, from: Data(json.utf8))
    expect("perf why: one sentence with run, session, cores and time", w?.sentence(demo: false),
           L("A hanging vitest from session shop is using 6 cores for 40 min.", "Ein hängender vitest aus Sitzung shop nutzt 6 Kerne seit 40 Min."))
    expect("perf why: the button names the calls it ends", w?.abortArgs, ["control", "abort", "aaaa1111", "--pid", "7", "--yes"])
    expect("perf why: nothing to end without calls", PerfWhy(kind: "cause", what: "x", agoMin: 0).abortArgs, nil)
    expect("perf why: nothing slows", PerfWhy(kind: "none").sentence(demo: false),
           L("Nothing is slowing the Mac down right now.", "Gerade bremst den Mac nichts."))
}
