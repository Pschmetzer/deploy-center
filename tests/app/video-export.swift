// The video editor's exports (app/VideoExport*.swift): the rules of app/VideoExportPlan.swift.
import Foundation

@MainActor func suite_video_export() {
    expect("export: file names", ExportKind.allCases.map { $0.fileName("cut") }, ["cut-edit.mp4", "cut-edit.m4a", "cut-picture.png", "cut-edit.gif"])
    expect("gif: a short cut is fine", GifPlan.problem(seconds: 15.0) == nil, true)
    expect("gif: a long one is refused with its length", GifPlan.problem(seconds: 20.4)?.contains("21 s") ?? false, true)
    expect("gif: nothing is no GIF", GifPlan.problem(seconds: 0) != nil, true)
    expect("gif: ten pictures a second", GifPlan.times(from: 0, length: 2).count, 20)
    expect("gif: from the start of the range", GifPlan.times(from: 3, length: 0.3).map { ($0 * 10).rounded() }, [30, 31, 32])
    expect("gif: at least one picture", GifPlan.times(from: 1, length: 0.01), [1.0])
}
