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
    expectSame("video files: length on the start page", s?.length ?? 0, 3)
    expectSame("video files: the first clip", s?.first?.lastPathComponent ?? "", "a.png")
    expectSame("video files: no cut, no summary", VideoProject.summary(put("no.json", "{}").path) == nil, true)

    // Folders
    put(".hidden/edit_decisions.json", cut)
    put("x.app/Contents/edit_decisions.json", cut)
    put("1/2/3/4/5/edit_decisions.json", cut)
    put("other.json", #"{"cuts":3}"#)
    expectSame("video files: cuts found below a folder", VideoProject.cuts(below: dir.path).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }, [file.path])
    expectSame("video files: search by folder and name, pinned first", VideoProject.matching(["/x/shop/a.json", "/x/blog/b.json", "/x/shop/c.json"], search: "shop", pinned: ["/x/shop/c.json"]), ["/x/shop/c.json", "/x/shop/a.json"])
    expectSame("video files: found ones follow the recent ones", VideoProject.listed(recent: ["a"], found: ["b", "a", "c", "b"], hidden: ["c"]), ["a", "b"])

    // Missing files
    let lost = put("two/edit_decisions.json", #"{"cuts":[{"id":"a","source":"/gone/a.mp4","in_seconds":0,"out_seconds":1}],"audio":{"music":{"asset_id":"m.mp3"}},"keep":{"source":"web"}}"#)
    put("there/deep/a.mp4"); put("there/m.mp3"); put("there/deeper/er/m.mp3")
    let p = VideoProject(path: lost.path), undo = UndoManager()
    undo.groupsByEvent = false
    p.undo = undo
    let found = VideoProject.files(below: dir.appendingPathComponent("there"))
    undo.beginUndoGrouping(); let n = p.relink(to: found); undo.endUndoGrouping()
    expectSame("video files: both linked again", n, 2)
    expectSame("video files: the clip points at the file", p.cuts[0].source.hasSuffix("there/deep/a.mp4"), true)
    expectSame("video files: of two names the higher one", (p.music?["asset_id"] as? String ?? "").hasSuffix("there/m.mp3"), true)
    expectSame("video files: other fields stay", (p.doc["keep"] as? [String: String])?["source"], "web")
    undo.undo()
    expectSame("video files: one step back", [p.cuts[0].source, p.music?["asset_id"] as? String ?? ""], ["/gone/a.mp4", "m.mp3"])

    // Versions
    let kept = put("three/edit_decisions.json", cut)
    let v = VideoProject(path: kept.path), u2 = UndoManager()
    u2.groupsByEvent = false
    v.undo = u2
    u2.beginUndoGrouping(); v.remove(v.cuts[1].uid); u2.endUndoGrouping()
    v.save()
    expectSame("video files: a save keeps the state before", VideoProject.versions(of: kept).count, 1)
    u2.beginUndoGrouping(); v.adopt(VideoProject.read(VideoProject.versions(of: kept)[0])!); u2.endUndoGrouping()
    expectSame("video files: a version comes back", v.cuts.map(\.id), ["a", "b"])
    u2.undo()
    expectSame("video files: and that is one step", v.cuts.map(\.id), ["a"])
    for i in 0..<55 { try! Data("{\(i)}".utf8).write(to: kept); VideoProject.keepVersion(of: kept, now: Date(timeIntervalSince1970: 1_000_000 + Double(i))) }
    VideoProject.keepVersion(of: kept, now: Date(timeIntervalSince1970: 3_000_000_000))
    expectSame("video files: at most fifty, the same state once", VideoProject.versions(of: kept).count, 50)

    // Drafts
    let open3 = put("four/edit_decisions.json", cut)
    let w = VideoProject(path: open3.path), u3 = UndoManager()
    u3.groupsByEvent = false
    w.undo = u3
    u3.beginUndoGrouping(); w.remove(w.cuts[1].uid); u3.endUndoGrouping()
    try? await Task.sleep(for: .seconds(1.4))
    expectSame("video files: a change is written aside", (VideoProject(path: open3.path).draft?["cuts"] as? [Any])?.count, 1)
    expectSame("video files: the cut itself is untouched", VideoProject.summary(open3.path)?.length, 3)
    w.save()
    expectSame("video files: saved, no draft", FileManager.default.fileExists(atPath: w.draftFile.path), false)
    do { let gone = VideoProject(path: open3.path); gone.edit { gone.cuts[0].raw["id"] = "late" } }
    try? await Task.sleep(for: .seconds(1.4))
    let late = VideoProject(path: open3.path)
    expectSame("video files: a change is written aside after its window closed", ((late.draft?["cuts"] as? [[String: Any]])?.first?["id"]) as? String, "late")
    late.dropDraft()

    // Collect
    put("five/a/x.mp4", "one"); put("five/b/x.mp4", "two"); put("five/asset_manifest.json", #"{"assets":[{"id":"vo","path":"a/x.mp4"}]}"#)
    let from = put("five/edit_decisions.json", #"{"cuts":[{"source":"a/x.mp4"},{"source":"b/x.mp4"},{"source":"no.mp4"}],"audio":{"narration":{"segments":[{"asset_id":"vo"}]}},"keep":1}"#)
    let into = VideoProject.freePlace("got", in: dir.appendingPathComponent("five"))
    let missing = try! VideoProject.collect(VideoProject.read(from)!, at: from, into: into)
    let got = VideoProject.read(into.appendingPathComponent("edit_decisions.json"))!
    expectSame("video files: collected paths are relative, equal names apart", (got["cuts"] as! [[String: Any]]).map { $0["source"] as! String }, ["media/x.mp4", "media/x-2.mp4", "no.mp4"])
    expectSame("video files: the same file once", ((got["audio"] as! [String: Any])["narration"] as! [String: Any])["segments"] as! [[String: String]], [["asset_id": "media/x.mp4"]])
    expectSame("video files: the second file is the second", try? String(contentsOf: into.appendingPathComponent("media/x-2.mp4"), encoding: .utf8), "two")
    expectSame("video files: missing ones are named", missing, ["no.mp4"])
    expectSame("video files: unknown fields stay", got["keep"] as? Int, 1)
    expectSame("video files: a place that is taken is numbered", VideoProject.freePlace("got", in: dir.appendingPathComponent("five")).lastPathComponent, "got 2")

    // Unused clips
    for n in ["six/used.mp4", "six/aside.mp4", "six/new.mp4", "six/sub/pic.png", "six/notes.txt", "six/edit_decisions-edit.mp4", "six/edit_decisions-9x16.mp4", "six/edit_decisions-picture.png", "six/renders/final.mp4"] { put(n) }
    let six = put("six/edit_decisions.json", #"{"cuts":[{"source":"used.mp4"}],"metadata":{"clips_set_aside":[{"source":"aside.mp4"}]}}"#)
    expectSame("video files: unused clips", VideoProject.unused(VideoProject.read(six)!, at: six).map(\.lastPathComponent), ["new.mp4", "pic.png"])

    // Templates
    let named = ["b10.mp4", "outro.mp4", "b2.png", "01-hook.mp4", "weekend.mp4"].map { URL(fileURLWithPath: "/v/\($0)") }
    expectSame("video files: intro first, outro last, numbers as numbers", VideoTemplate.ordered(named).map(\.lastPathComponent), ["01-hook.mp4", "b2.png", "b10.mp4", "weekend.mp4", "outro.mp4"])
    let made = VideoTemplate.reel.doc([VideoCut(raw: ["source": "/v/a.mp4", "in_seconds": 0.0, "out_seconds": 9.0]), VideoCut(raw: ["source": "/v/b.png", "in_seconds": 0.0, "out_seconds": 3.0])])
    expectSame("video files: a reel is upright", VideoProject.frame(made), CGSize(width: 1080, height: 1920))
    expectSame("video files: with short clips", (made["cuts"] as! [[String: Any]]).map { $0["out_seconds"] as! Double }, [3, 2])

    // FCPXML
    let a = URL(fileURLWithPath: "/v/a & b.mp4"), pic = URL(fileURLWithPath: "/v/p.png"), song = URL(fileURLWithPath: "/v/m.mp3")
    let xml = FCPXML.document(name: "cut", size: CGSize(width: 1080, height: 1920), clips: [
        FCPClip(url: a, name: "a", inS: 2, outS: 6, speed: 2, still: false, seconds: 10, sound: true),
        FCPClip(url: nil, name: "gone", inS: 0, outS: 1, speed: 1, still: false, seconds: 0, sound: false),
        FCPClip(url: pic, name: "p", inS: 0, outS: 3, speed: 1, still: true, seconds: 0, sound: false),
        FCPClip(url: a, name: "a2", inS: 1, outS: 2.0 + 1.0 / 3, speed: 1, still: false, seconds: 10, sound: true),
    ], sounds: [FCPSound(url: song, at: 0, length: 7, seconds: 20, volume: 0.5, music: true), FCPSound(url: song, at: 2.5, length: 1, seconds: 20, volume: 1, music: false)])
    let tree = try? XMLDocument(xmlString: xml)
    func all(_ path: String) -> [String] { ((try? tree?.nodes(forXPath: path)) ?? []).compactMap(\.stringValue) }
    expectSame("video files: fcpxml parses", tree != nil, true)
    expectSame("video files: one asset per file", all("//asset/@id"), ["a1", "a2", "a3"])
    expectSame("video files: the path is a URL", all("//asset[@id='a1']/media-rep/@src"), ["file:///v/a%20&%20b.mp4"])
    expectSame("video files: spine in order", all("//spine/*/@offset"), ["0s", "6000/3000s", "9000/3000s", "18000/3000s"])
    expectSame("video files: lengths on the timeline", all("//spine/*/@duration"), ["6000/3000s", "3000/3000s", "9000/3000s", "4000/3000s"])
    expectSame("video files: in at double speed", all("//spine/asset-clip[@name='a']/@start"), ["3000/3000s"])
    expectSame("video files: the time map runs the whole file", all("//timeMap/timept[2]/@value"), ["30000/3000s"])
    expectSame("video files: sequence length", all("//sequence/@duration"), ["22000/3000s"])
    expectSame("video files: music under the first clip, in its time", all("//asset-clip[@lane='-2']/@offset"), ["3000/3000s"])
    expectSame("video files: narration where it starts", all("//gap/asset-clip[@lane='-1']/@offset"), ["1500/3000s"])
    expectSame("video files: music volume", all("//adjust-volume/@amount"), ["-6.0dB"])
    expectSame("video files: the frame", all("//format[@id='r1']/@height"), ["1920"])
    let quiet = FCPXML.document(name: "cut", size: CGSize(width: 1080, height: 1920), clips: [
        FCPClip(url: a, name: "m", inS: 0, outS: 2, speed: 1, still: false, seconds: 10, sound: true, volume: 0),
        FCPClip(url: a, name: "h", inS: 0, outS: 2, speed: 1, still: false, seconds: 10, sound: true, volume: 0.5),
    ], sounds: [FCPSound(url: song, at: 0, length: 1, seconds: 20, volume: 0.25, music: false)], fps: 25)
    let quietTree = try? XMLDocument(xmlString: quiet)
    func quietAll(_ path: String) -> [String] { ((try? quietTree?.nodes(forXPath: path)) ?? []).compactMap(\.stringValue) }
    expectSame("video files: a muted clip stays muted", quietAll("//spine/asset-clip[@name='m']/adjust-volume/@amount"), ["-96.0dB"])
    expectSame("video files: a clip's level and the narration's", quietAll("//adjust-volume/@amount").sorted(), ["-12.0dB", "-6.0dB", "-96.0dB"])
    expectSame("video files: the chosen rate", [quietAll("//format[@id='r1']/@frameDuration"), quietAll("//spine/*/@duration")], [["100/2500s"], ["5000/2500s", "5000/2500s"]])
    expectSame("video files: what the file leaves out", FCPXML.left(overlays: 1, transitions: 0, fades: 2, subtitles: 3).count, 3)
    let whole = await VideoProject(path: file.path).fcpxml()
    expectSame("video files: a cut of pictures exports", (try? XMLDocument(xmlString: whole))?.rootElement()?.name, "fcpxml")

    // Spotlight and palette
    expectSame("video files: a cut is named after its folder", [VideoProject.title(of: "/v/spring/edit_decisions.json"), VideoProject.title(of: "/v/spring/short.json")], ["spring", "spring – short"])
    expectSame("video files: a Spotlight hit of a cut", VideoProject.spotlightPath("video:/v/a.json"), "/v/a.json")
    expectSame("video files: a project's hit is none", VideoProject.spotlightPath("vercel/x"), nil)
    let keys = VideoProject.shortcuts.entries.map(\.keys)
    expectSame("video files: no key listed twice", Set(keys).count, keys.count)
}
