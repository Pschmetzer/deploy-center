// Claude in the video editor (app/VideoClaude*.swift): the prompts, the comparison of two cuts, the variants and
// which session works on a cut.
import Foundation

@MainActor func suite_video_claude() {
    let path = "/tmp/demo/edit_decisions.json"
    expectSame("claude: the render prompt names the file", ClaudePrompt.render(path).contains(ClaudePrompt.quoted(path)), true)
    expectSame("claude: and survives the link", ClaudeOpen.url(prompt: ClaudePrompt.render(path)) != nil, true)
    let change = ClaudePrompt.change(path, "shorter")
    expectSame("claude: a change names the file and the wish", change.contains(ClaudePrompt.quoted(path)) && change.contains("shorter"), true)
    expectSame("claude: says where sound and subtitles lie in the file",
               [change, ClaudePrompt.render(path), ClaudePrompt.translate(path, to: "Deutsch", into: "/tmp/demo/a.json")].map {
                   $0.contains("metadata.subtitles.lines") }, [true, true, true])
    expectSame("claude: three examples to start from", ClaudePrompt.examples.count, 3)
    expectSame("claude: a path is quoted as for a shell", ClaudePrompt.quoted("/a b/it's $(z) `w`"), #"'/a b/it'\''s $(z) `w`'"#)
    let ready = [ClaudePrompt.openings(path, ["/tmp/demo/a.json", "/tmp/demo/b.json"]), ClaudePrompt.weakSpots(path), ClaudePrompt.title(path),
                 ClaudePrompt.translate(path, to: "Deutsch", into: "/tmp/demo/a.json"), ClaudePrompt.firstCut("/tmp/demo/raw", like: path, into: "/tmp/demo/a.json")]
    expectSame("claude: every ready prompt names the cut and says the files are data", ready.map { $0.contains(ClaudePrompt.quoted(path)) && $0.contains(ClaudePrompt.data) }, [true, true, true, true, true])
    let shorts = ClaudePrompt.shortClips(path, (1...5).map { "/tmp/demo/edit_decisions-clip-\($0).json" })
    expectSame("claude: five clips, each its own file, upright, by the transcript",
               [shorts.contains(ClaudePrompt.quoted(path)), shorts.contains("edit_decisions-clip-5.json"), shorts.contains("1080x1920"),
                shorts.contains("metadata.subtitles.lines"), shorts.contains(ClaudePrompt.data)], [true, true, true, true, true])
    expectSame("claude: the clip prompt comes through the link unchanged",
               ClaudeOpen.url(prompt: shorts).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value } == shorts, true)
    // What the link carries is the prompt as written.
    let odd = ClaudePrompt.change("/a b/it's &=+#? 100%.json", "a & b = c + #d?")
    expectSame("claude: every prompt comes through the link unchanged", (ready + [odd]).map { p in
        ClaudeOpen.url(prompt: p).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value } == p
    }, [true, true, true, true, true, true])
    expectSame("claude: a backup is another file", ClaudeWorking.names(path, cwd: "/elsewhere", commands: ["cp \(path).bak /tmp/x"]), false)
    expectSame("claude: the opening variants are named", ready[0].contains(ClaudePrompt.quoted("/tmp/demo/b.json")), true)
    let cwd = "/tmp/demo"
    func works(_ command: String, in folder: String = cwd) -> Bool { ClaudeWorking.names(path, cwd: folder, commands: [command]) }
    expectSame("claude: a command with the path works on it", works("jq . '\(path)'", in: "/elsewhere"), true)
    expectSame("claude: or with its name, in its folder", works("cat edit_decisions.json | jq ."), true)
    expectSame("claude: the name from another folder is another file", works("cat edit_decisions.json", in: "/tmp/other"), false)
    expectSame("claude: and a longer name is another file", works("cat old_edit_decisions.json edit_decisions.json.bak"), false)
    cutDiffChecks()
    claudeAcceptChecks()
}

private func clip(_ id: String, _ from: Double = 0, _ to: Double = 2, speed: Double? = nil) -> [String: Any] {
    var c: [String: Any] = ["id": id, "source": id + ".mp4", "in_seconds": from, "out_seconds": to]
    if let speed { c["speed"] = speed }
    return c
}

private func cutDiffChecks() {
    func kinds(_ a: [[String: Any]], _ b: [[String: Any]]) -> [String] {
        CutDiff.changes(["cuts": a], ["cuts": b]).map { "\($0.kind) \($0.name)" }
    }
    let abc = [clip("a"), clip("b"), clip("c")]
    expectSame("claude: the same cut has no changes", kinds(abc, abc), [String]())
    expectSame("claude: a speed of 1 that is written out is no change", kinds([clip("a")], [clip("a", speed: 1)]), [String]())
    expectSame("claude: a clip added", kinds(abc, abc + [clip("d")]), ["added d"])
    expectSame("claude: a clip removed, the others did not move", kinds(abc, [clip("b"), clip("c")]), ["removed a"])
    expectSame("claude: one clip moved to the end", kinds(abc, [clip("b"), clip("c"), clip("a")]), ["moved a"])
    expectSame("claude: trimmed and faster", kinds([clip("a")], [clip("a", 0.5, 2, speed: 2)]), ["trimmed a", "speed a"])
    var why = clip("a"); why["reason"] = "hook"
    expectSame("claude: another field of a clip", kinds([clip("a")], [why]), ["changed a · reason"])
    expectSame("claude: two clips with one id", kinds([clip("a"), clip("a")], [clip("a")]), ["removed a"])
    let meta = CutDiff.changes(["cuts": abc], ["cuts": abc, "metadata": ["title": "New"]])
    expectSame("claude: what is beside the clips is named", meta.map(\.name), ["metadata.title"])
    expectSame("claude: before and after", [meta.first?.before ?? "", meta.first?.after ?? ""], ["–", "New"])
    expectSame("claude: half a file is no cut", CutDiff.parse(Data(#"{"cuts":[{"id""#.utf8)) == nil, true)
    expectSame("claude: the first free name", CutFiles.free("edit_decisions.json", "mine", taken: []), "edit_decisions-mine.json")
    expectSame("claude: and the next one", CutFiles.free("edit_decisions.json", "mine", taken: ["Edit_Decisions-mine.json"]), "edit_decisions-mine-2.json")
}

@MainActor private func claudeAcceptChecks() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-claude-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("edit_decisions.json")
    try! VideoProject.write(["cuts": [clip("a"), clip("b")]], to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false
    p.undo = undo
    func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }
    step { p.remove(p.cuts[0].uid) }
    try! VideoProject.write(["cuts": [clip("a"), clip("b"), clip("c")]], to: file)
    step { p.acceptFromDisk() }
    expectSame("claude: accept takes the file", p.cuts.map(\.id), ["a", "b", "c"])
    let mine = (try? Data(contentsOf: dir.appendingPathComponent("edit_decisions-mine.json"))).flatMap(CutDiff.parse)
    expectSame("claude: the unsaved cut is kept beside", (mine?["cuts"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? [], ["b"])
    undo.undo()
    expectSame("claude: and one undo brings it back", p.cuts.map(\.id), ["b"])

    // A file replaced as a whole (a new inode), as Claude and most programs write it.
    try! VideoProject.write(["cuts": [clip("x")]], to: file)
    let change = p.diskChange()
    expectSame("claude: a replaced file is noticed", change?.changes.map(\.name) ?? [], ["b", "x"])
    if let change { p.diskSeen(change.data) }
    expectSame("claude: keep mine leaves the cut and it stays unsaved", [p.cuts.map(\.id).joined(), "\(p.dirty)", "\(p.diskChange() == nil)"], ["b", "true", "true"])
    try! Data(#"{"cuts":[{"id""#.utf8).write(to: file, options: .atomic)
    expectSame("claude: half a file is not offered", p.diskChange() == nil, true)
    p.dropDraft()

    // A variant with a look in metadata keeps it through taking over.
    let look: [String: Any] = ["cuts": [clip("v")], "metadata": ["look": ["v": ["fit": "fit"]]]]
    step { p.takeOver(look) }
    expectSame("claude: a variant is taken over with its looks", CutDiff.changes(p.whole, look).map(\.name), [String]())
    for name in ["edit_decisions-opening-10.json", "edit_decisions-opening-2.json", "other-1.json", "edit_decisions-x.bak"] { try! Data().write(to: dir.appendingPathComponent(name)) }
    expectSame("claude: the variants beside the cut, in the order one counts", p.variants().map(\.lastPathComponent),
           ["edit_decisions-mine-2.json", "edit_decisions-mine.json", "edit_decisions-opening-2.json", "edit_decisions-opening-10.json"])
    p.dropDraft()
}
