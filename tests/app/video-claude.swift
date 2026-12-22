// Claude in the video editor (app/VideoClaude*.swift): the prompts, the comparison of two cuts, the variants and
// which session works on a cut.
import Foundation

func suite_video_claude() {
    let path = "/tmp/demo/edit_decisions.json"
    expect("claude: the render prompt names the file", ClaudePrompt.render(path).contains(path), true)
    expect("claude: and survives the link", ClaudeOpen.url(prompt: ClaudePrompt.render(path)) != nil, true)
    let change = ClaudePrompt.change(path, "shorter")
    expect("claude: a change names the file and the wish", change.contains(path) && change.contains("shorter"), true)
    expect("claude: three examples to start from", ClaudePrompt.examples.count, 3)
    let ready = [ClaudePrompt.openings(path), ClaudePrompt.weakSpots(path), ClaudePrompt.title(path), ClaudePrompt.translate(path)]
    expect("claude: every ready prompt names the file", ready.allSatisfy { $0.contains(path) }, true)
    expect("claude: the variants are files beside the cut", ready[0].contains("edit_decisions-opening-3.json"), true)
    expect("claude: weak spots become markers", ready[1].contains("metadata.markers"), true)
    let first = ClaudePrompt.firstCut(folder: "/tmp/demo/raw", into: "/tmp/demo/edit_decisions-first.json")
    expect("claude: a first cut names folder and new file", first.contains("/tmp/demo/raw") && first.contains("edit_decisions-first.json"), true)
    expect("claude: a session that names the file", ClaudeOnCut.names("jq . \(path)", path: path, cwd: "/tmp"), true)
    expect("claude: the name alone counts in the file's folder", ClaudeOnCut.names("jq . edit_decisions.json", path: path, cwd: "/tmp/demo"), true)
    expect("claude: and not elsewhere", ClaudeOnCut.names("jq . edit_decisions.json", path: path, cwd: "/tmp/other"), false)
    let at = ClaudeOnCut.Session(id: "s1", name: "demo", cwd: "/tmp", commands: ["cat \(path)"])
    expect("claude: who works on the cut", ClaudeOnCut.who(path, [at]) ?? "nil", "demo")
    cutDiffChecks()
    MainActor.assumeIsolated { claudeAcceptChecks() }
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
    expect("claude: the same cut has no changes", kinds(abc, abc), [String]())
    expect("claude: a speed of 1 that is written out is no change", kinds([clip("a")], [clip("a", speed: 1)]), [String]())
    expect("claude: a clip added", kinds(abc, abc + [clip("d")]), ["added d"])
    expect("claude: a clip removed, the others did not move", kinds(abc, [clip("b"), clip("c")]), ["removed a"])
    expect("claude: one clip moved to the end", kinds(abc, [clip("b"), clip("c"), clip("a")]), ["moved a"])
    expect("claude: trimmed and faster", kinds([clip("a")], [clip("a", 0.5, 2, speed: 2)]), ["trimmed a", "speed a"])
    var why = clip("a"); why["reason"] = "hook"
    expect("claude: another field of a clip", kinds([clip("a")], [why]), ["changed a · reason"])
    expect("claude: two clips with one id", kinds([clip("a"), clip("a")], [clip("a")]), ["removed a"])
    let meta = CutDiff.changes(["cuts": abc], ["cuts": abc, "metadata": ["title": "New"]])
    expect("claude: what is beside the clips is named", meta.map(\.name), ["metadata.title"])
    expect("claude: before and after", [meta.first?.before ?? "", meta.first?.after ?? ""], ["–", "New"])
    expect("claude: half a file is no cut", CutDiff.parse(Data(#"{"cuts":[{"id""#.utf8)) == nil, true)
    expect("claude: the variants beside a cut",
           CutFiles.variants(of: "edit_decisions.json", in: ["edit_decisions.json", "edit_decisions-10.json", "edit_decisions-2.json", "edit_decisions.json.bak", "asset_manifest.json"]),
           ["edit_decisions-2.json", "edit_decisions-10.json"])
    expect("claude: the first free name", CutFiles.free("edit_decisions.json", "mine", taken: []), "edit_decisions-mine.json")
    expect("claude: and the next one", CutFiles.free("edit_decisions.json", "mine", taken: ["Edit_Decisions-mine.json"]), "edit_decisions-mine-2.json")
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
    expect("claude: accept takes the file", p.cuts.map(\.id), ["a", "b", "c"])
    let mine = (try? Data(contentsOf: dir.appendingPathComponent("edit_decisions-mine.json"))).flatMap(CutDiff.parse)
    expect("claude: the unsaved cut is kept beside", (mine?["cuts"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? [], ["b"])
    undo.undo()
    expect("claude: and one undo brings it back", p.cuts.map(\.id), ["b"])
    step { p.takeOver(["cuts": [clip("v")], "metadata": ["title": "Other"]]) }
    expect("claude: a variant is taken over", p.cuts.map(\.id), ["v"])
    let onDisk = (try? Data(contentsOf: file)).flatMap(CutDiff.parse)
    expect("claude: the file waits for Save", (onDisk?["cuts"] as? [[String: Any]])?.count ?? 0, 3)
    undo.undo()
    expect("claude: and one undo takes it back", p.cuts.map(\.id), ["b"])
}
