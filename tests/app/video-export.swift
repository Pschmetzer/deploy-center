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

    var r = ExportRange()
    let span = { (m: (start: Double, end: Double)?) -> [Double] in m.map { [$0.start, $0.end] } ?? [] }
    expect("range: nothing marked", span(r.marked(total: 10)), [])
    expect("range: then an export takes all", span(r.exported(total: 10)), [0, 10])
    r.setStart(2)
    expect("range: to the end of the cut", span(r.marked(total: 10)), [2, 10])
    r.setEnd(5)
    expect("range: both ends", span(r.exported(total: 10)), [2, 5])
    r.setStart(6)
    expect("range: a start behind the end drops the end", span(r.marked(total: 10)), [6, 10])
    r.setEnd(3)
    expect("range: an end before the start drops the start", span(r.marked(total: 10)), [0, 3])
    r.setStart(8); r.setEnd(9)
    expect("range: a cut grown shorter cuts the range off", span(r.marked(total: 8.5)), [8, 8.5])
    expect("range: nothing left is no export", span(r.exported(total: 4)), [])
    r.limitsExport = false
    expect("range: not limited, all", span(r.exported(total: 4)), [0, 4])

    expect("preset: the upright places are 9:16", [ExportPreset.reels, .tiktok, .shorts].map { $0.format.resolution ?? "" }, ["1080x1920", "1080x1920", "1080x1920"])
    expect("preset: none keeps the cut's frame", ExportPreset.free.format.resolution == nil, true)
    expect("preset: a Short ends at 3 minutes", [180.0, 181].map { ExportPreset.shorts.warning(seconds: $0) != nil }, [false, true])
    expect("preset: YouTube above 15 minutes", [900.0, 901].map { ExportPreset.youtube.warning(seconds: $0) != nil }, [false, true])
    expect("preset: a website takes any length", ExportPreset.website.warning(seconds: 9999) == nil, true)

    let chosen = URL(fileURLWithPath: "/tmp/x/cut-edit.mp4")
    expect("formats: one takes the chosen name", ExportFiles.videos(chosen, [.square]).map { $0.file.lastPathComponent }, ["cut-edit.mp4"])
    expect("formats: several are told apart", ExportFiles.videos(chosen, [.asCut, .portrait, .square]).map { $0.file.lastPathComponent },
           ["cut-edit.mp4", "cut-edit-portrait.mp4", "cut-edit-square.mp4"])
    expect("formats: none chosen is the cut's own", ExportFiles.videos(chosen, []).map { $0.format }, [.asCut])

    expect("fps: the chosen one wins", FrameRate.effective(chosen: 50, first: 24), 50)
    expect("fps: else the first clip's", FrameRate.effective(chosen: nil, first: 24), 24)
    expect("fps: else 30", FrameRate.effective(chosen: nil, first: nil), 30)
    expect("fps: nonsense in the file is skipped", FrameRate.effective(chosen: 0, first: 25), 25)
    expect("fps: a picture's length", [24.0, 29.97, 23.976, 30].map { let d = FrameRate.duration($0); return "\(d.value)/\(d.scale)" }, ["1/24", "1001/30000", "1001/24000", "1/30"])

    expect("queue: the first waiting one", ExportQueueRules.next(forced: [false, false], busy: false), 0)
    expect("queue: all wait while the Mac is very busy", ExportQueueRules.next(forced: [false, false], busy: true), nil)
    expect("queue: unless told to start", ExportQueueRules.next(forced: [false, true], busy: true), 1)
    expect("queue: empty", ExportQueueRules.next(forced: [], busy: false), nil)

    expect("quit: the question counts", [1, 3].map { ExportQuit.question($0).contains("3") }, [false, true])
}
