import Foundation

@MainActor func suite_video_next() {
    let moved = SubtitleDrag.times(2, 3, .body, by: 1, from: 0, to: 10)
    expectSame("subtitle moved", [moved.start, moved.end], [3, 4])
    let stopped = SubtitleDrag.times(2, 3, .body, by: -5, from: 1, to: 10)
    expectSame("subtitle stays in its clip", [stopped.start, stopped.end], [1, 2])
    let start = SubtitleDrag.times(2, 3, .start, by: 5, from: 0, to: 10)
    expectSame("start stops before the end", [start.start, start.end], [2.9, 3])
    let end = SubtitleDrag.times(2, 3, .end, by: 20, from: 0, to: 10)
    expectSame("end stops with the clip", [end.start, end.end], [2, 10])
}
