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

    // Cuts made of cards.
    let log = "# Log\n## Unreleased\n\n## 1.2.0 - 2026-01-02\n- **New** [thing](http://x) with `code`,\n  on two lines\n- more\n## 1.1.0\n- old\n"
    let found = CardCuts.changelog(log)
    expect("cards: the newest section with points", [found?.heading ?? ""] + (found?.points ?? []), ["1.2.0 - 2026-01-02", "New thing with code, on two lines", "more"])
    expect("cards: no points, no video", CardCuts.changelog("## 1.0\ntext") == nil, true)
    let news = CardCuts.news("shop", "1.2.0", ["a", "b"])
    expect("cards: title, a card per point, end", news.map(\.kind), [.title, .text, .text, .title])
    expect("cards: the week without rollbacks", CardCuts.week(deploys: 3, failed: 1, rollbacks: 0, busiest: nil, projects: []).count, 4)
    let made = dir.appendingPathComponent("made"), json = made.appendingPathComponent("edit_decisions.json")
    try! FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    try! CardCuts.write(news + [news[0]], wide, to: json)
    let n = VideoProject(path: json.path)
    expect("cards: the made cut opens with all its cards", [n.cuts.count, n.cuts.compactMap { n.resolve($0.source) }.count, Set(n.cuts.map(\.id)).count], [5, 5, 5])
    expect("cards: in its frame, editable", [n.cardSize == wide, n.card(n.cuts[1].uid) == news[1]], [true, true])

    // Recording: the part drawn on the small picture, on the screen.
    expect("cards: a drawn part in screen points", RecordMath.area(CGRect(x: 10, y: 20, width: 100, height: 50), shown: CGSize(width: 500, height: 300), content: CGSize(width: 1000, height: 600)), CGRect(x: 20, y: 40, width: 200, height: 100))
    expect("cards: outside is nothing", RecordMath.area(CGRect(x: 600, y: 0, width: 5, height: 5), shown: CGSize(width: 500, height: 300), content: wide), CGRect.zero)
    expect("cards: even pixels, not above 3840", "\(RecordMath.pixels(CGSize(width: 3000, height: 1001), scale: 2)) \(RecordMath.pixels(CGSize(width: 101, height: 51), scale: 1))", "(3840, 1280) (100, 50)")
}
