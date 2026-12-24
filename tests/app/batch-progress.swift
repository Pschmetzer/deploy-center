// The footer's progress of a run of several deploys (BatchProgress.swift).
import Foundation

func suite_batch_progress() {
    let b = BatchProgress.of([.done(nil), .failed("x"), .queued])
    expect("batch progress: counted", b?.text ?? "", L("1 of 3 live · 1 failed", "1 von 3 live · 1 fehlgeschlagen"))
    expect("batch progress: one deploy is no run", BatchProgress.of([.queued]) == nil, true)
    expect("batch progress: over is over", BatchProgress.of([.done(nil), .done(nil)]) == nil, true)
}
