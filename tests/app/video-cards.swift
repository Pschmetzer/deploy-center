// The cards, the generated cuts, the recording and the covered areas of the video editor (app/VideoCards*.swift,
// VideoRecord.swift, VideoBlur.swift).

import AppKit
import AVFoundation

@MainActor func suite_video_cards() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-video-cards-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("edit_decisions.json")

    // Cards.
    let c = CardSpec(.code, "T", "let a = 1", style: .blue)
    expect("cards: a card reads what it wrote", CardSpec(c.written), c)
    let wide = CGSize(width: 320, height: 180)
    expect("cards: same card, same file", c.file(wide), CardSpec(c.written)!.file(wide))
    expect("cards: another text, another file", c.file(wide) == CardSpec(.code, "T", "let a = 2", style: .blue).file(wide), false)
    expect("cards: code is coloured", CardCode.pieces(#"let a = "x // y" + 12 // z"#).map { "\($0.0)|\($0.1)" },
           ["let|keyword", " a = |plain", "\"x // y\"|string", " + |plain", "12|number", " |plain", "// z|comment"])
    expect("cards: a # inside a word is no comment", CardCode.pieces("a#b").map(\.1), [.plain])

    try! Data(#"{"version":"1.0","own":7,"metadata":{"resolution":"320x180"},"cuts":[]}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false; p.undo = undo
    func step(_ run: () -> Void) { undo.beginUndoGrouping(); run(); undo.endUndoGrouping() }
    step { p.putCard(c, at: 0) }
    expect("cards: a card is a clip with its picture", [p.cuts.count == 1, p.resolve(p.cuts.first?.source ?? "") != nil], [true, true])
    let drawn = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent(c.file(wide)))) ?? Data())
    expect("cards: drawn in the frame of the cut", [drawn?.pixelsWide ?? 0, drawn?.pixelsHigh ?? 0], [320, 180])
    expect("cards: and can be written again", p.card(p.cuts.first?.uid), c)
    var other = c; other.text = "let b = 2"
    step { p.putCard(other, changing: p.cuts[0].uid, at: 0) }
    expect("cards: changed in place", [p.cuts.count == 1, p.card(p.cuts[0].uid) == other], [true, true])
    undo.undo()
    expect("cards: one undo brings the old card back", p.card(p.cuts[0].uid), c)
    step { p.putCard(CardSpec(.title, "mid"), at: 1) }
    expect("cards: at the playhead, the clip split around it", p.cuts.map(\.length), [1, 3, 2])
    expect("cards: unknown fields stay", p.whole["own"] as? Int, 7)
}
