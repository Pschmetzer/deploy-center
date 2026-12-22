// The files around the video editor (app/VideoFiles*.swift): the start page, folders, relinking, versions,
// drafts, collecting, unused clips, templates and FCPXML.
import AppKit
import AVFoundation

@MainActor func suite_video_files() {
    var done = false
    Task { @MainActor in await videoFilesChecks(); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor private func videoFilesChecks() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-files-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: dir) }
    @discardableResult func put(_ name: String, _ text: String = "x") -> URL {
        let u = dir.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: u)
        return u
    }
    let cut = #"{"version":"1.0","cuts":[{"id":"a","source":"clips/a.png","in_seconds":0,"out_seconds":4,"speed":2},{"id":"b","source":"clips/b.png","in_seconds":0,"out_seconds":1}]}"#

    // Start page
    put("one/clips/a.png")
    let file = put("one/edit_decisions.json", cut)
    let s = VideoProject.summary(file.path)
    expect("video files: length on the start page", s?.length ?? 0, 3)
    expect("video files: the first clip", s?.first?.lastPathComponent ?? "", "a.png")
    expect("video files: no cut, no summary", VideoProject.summary(put("no.json", "{}").path) == nil, true)

    // Folders
    put(".hidden/edit_decisions.json", cut)
    put("x.app/Contents/edit_decisions.json", cut)
    put("1/2/3/4/5/edit_decisions.json", cut)
    put("other.json", #"{"cuts":3}"#)
    expect("video files: cuts found below a folder", VideoProject.cuts(below: dir.path).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }, [file.path])
    expect("video files: found ones follow the recent ones", VideoProject.listed(recent: ["a"], found: ["b", "a", "c", "b"], hidden: ["c"]), ["a", "b"])
}
