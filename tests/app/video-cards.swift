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
    expectSame("cards: a card reads what it wrote", CardSpec(c.written), c)
    let wide = CGSize(width: 320, height: 180)
    expectSame("cards: same card, same file", c.file(wide), CardSpec(c.written)!.file(wide))
    expectSame("cards: another text, another file", c.file(wide) == CardSpec(.code, "T", "let a = 2", style: .blue).file(wide), false)
    expectSame("cards: code is coloured", CardCode.pieces(#"let a = "x // y" + 12 // z"#).map { "\($0.0)|\($0.1)" },
           ["let|keyword", " a = |plain", "\"x // y\"|string", " + |plain", "12|number", " |plain", "// z|comment"])
    expectSame("cards: a # inside a word is no comment", CardCode.pieces("a#b").map(\.1), [.plain])

    try! Data(#"{"version":"1.0","own":7,"metadata":{"resolution":"320x180"},"cuts":[]}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), undo = UndoManager()
    undo.groupsByEvent = false; p.undo = undo
    func step(_ run: () -> Void) { undo.beginUndoGrouping(); run(); undo.endUndoGrouping() }
    step { p.putCard(c, at: 0) }
    expectSame("cards: a card is a clip with its picture", [p.cuts.count == 1, p.resolve(p.cuts.first?.source ?? "") != nil], [true, true])
    let drawn = NSBitmapImageRep(data: (try? Data(contentsOf: dir.appendingPathComponent(c.file(wide)))) ?? Data())
    expectSame("cards: drawn in the frame of the cut", [drawn?.pixelsWide ?? 0, drawn?.pixelsHigh ?? 0], [320, 180])
    expectSame("cards: and can be written again", p.card(p.cuts.first?.uid), c)
    var other = c; other.text = "let b = 2"
    step { p.putCard(other, changing: p.cuts[0].uid, at: 0) }
    expectSame("cards: changed in place", [p.cuts.count == 1, p.card(p.cuts[0].uid) == other], [true, true])
    undo.undo()
    expectSame("cards: one undo brings the old card back", p.card(p.cuts[0].uid), c)
    step { p.putCard(CardSpec(.title, "mid"), at: 1) }
    expectSame("cards: at the playhead, the clip split around it", p.cuts.map(\.length), [1, 3, 2])
    expectSame("cards: unknown fields stay", p.whole["own"] as? Int, 7)

    // Cuts made of cards.
    let log = "# Log\n## Unreleased\n\n## 1.2.0 - 2026-01-02\n- **New** [thing](http://x) with `code`,\n  on two lines\n- more\n## 1.1.0\n- old\n"
    let found = CardCuts.changelog(log)
    expectSame("cards: the newest section with points", [found?.heading ?? ""] + (found?.points ?? []), ["1.2.0 - 2026-01-02", "New thing with code, on two lines", "more"])
    expectSame("cards: no points, no video", CardCuts.changelog("## 1.0\ntext") == nil, true)
    let waiting = try? JSONDecoder().decode(CardCuts.Waiting.self, from: Data(#"{"project":"shop","groups":[{"title":"Features","items":[{"text":"cart","sha":"1"}]},{"title":"Fixes","items":[{"text":"tax"}]}],"bots":[]}"#.utf8))
    expectSame("cards: the points of what waits", waiting?.points ?? [], ["cart", "tax"])
    let news = CardCuts.news("shop", "1.2.0", ["a", "b"])
    expectSame("cards: title, a card per point, end", news.map(\.kind), [.title, .text, .text, .title])
    expectSame("cards: the week without rollbacks", CardCuts.week(deploys: 3, failed: 1, rollbacks: 0, busiest: nil, projects: []).count, 4)
    let made = dir.appendingPathComponent("made"), json = made.appendingPathComponent("edit_decisions.json")
    try! FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    try! CardCuts.write(news + [news[0]], wide, to: json)
    let n = VideoProject(path: json.path)
    expectSame("cards: the made cut opens with all its cards", [n.cuts.count, n.cuts.compactMap { n.resolve($0.source) }.count, Set(n.cuts.map(\.id)).count], [5, 5, 5])
    expectSame("cards: in its frame, editable", [n.cardSize == wide, n.card(n.cuts[1].uid) == news[1]], [true, true])

    // Recording: the part drawn on the small picture, on the screen.
    expectSame("cards: a drawn part in screen points", RecordMath.area(CGRect(x: 10, y: 20, width: 100, height: 50), shown: CGSize(width: 500, height: 300), content: CGSize(width: 1000, height: 600)), CGRect(x: 20, y: 40, width: 200, height: 100))
    expectSame("cards: outside is nothing", RecordMath.area(CGRect(x: 600, y: 0, width: 5, height: 5), shown: CGSize(width: 500, height: 300), content: wide), CGRect.zero)
    expectSame("cards: even pixels, not above 3840", "\(RecordMath.pixels(CGSize(width: 3000, height: 1001), scale: 2)) \(RecordMath.pixels(CGSize(width: 101, height: 51), scale: 1))", "(3840, 1280) (100, 50)")

    // Covered areas.
    let turned = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
    expectSame("cover: a turned picture", CoverMath.natural(CGRect(x: 0, y: 0, width: 0.5, height: 0.25), size: CGSize(width: 1920, height: 1080), turn: turned), CGRect(x: 0, y: 0.5, width: 0.25, height: 0.5))
    let area = CoverArea(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), from: 1, to: 2)
    expectSame("cover: reads what it wrote", CoverArea(area.written), area)
    expectSame("cover: its seconds, a picture always", [area.covers(0.5, still: false), area.covers(1.5, still: false), area.covers(2.5, still: false), area.covers(9, still: true)], [false, true, false, true])
    let kinds = CoverMath.secrets("mail a.b@example.com key sk-abc123def456 call +49 170 1234567 see shop.example.com/x").map(\.kind).sorted()
    expectSame("cover: finds mail, key, phone, domain", kinds, ["domain", "key", "mail", "phone"])
    expectSame("cover: plain words are left", CoverMath.secrets("Deploy the newest version today").count, 0)
    var read: [CoverMath.Found] = []
    CoverMath.merge(&read, kind: "mail", text: "a@example.com", rect: CGRect(x: 0, y: 0, width: 0.2, height: 0.1), at: 1)
    CoverMath.merge(&read, kind: "mail", text: "a@example.com", rect: CGRect(x: 0, y: 0.5, width: 0.2, height: 0.1), at: 3)
    expectSame("cover: the same text grows over place and time", [read.count == 1, read[0].first == 1, read[0].last == 3, read[0].rect.height > 0.5], [true, true, true, true])
    // A cut of a project.
    step { p.assign("vercel/shop") }
    p.save()
    expectSame("cards: the project's cuts, each once", VideoProject.cuts(of: "vercel/shop", among: [file.path, file.path, json.path]), [file.path])
    step { p.assign("") }
    expectSame("cards: and no project again", [p.assignedProject, p.whole["own"].map { "\($0)" } ?? ""], ["", "7"])
    UserDefaults.standard.removeObject(forKey: VideoProject.assignedKey)

    // Text recognition on a picture with something to find: what, and where from the top.
    let page = CardDraw.png(CardSpec(.code, "", "a.b@example.com\n\n\n\nnothing to see here"), CGSize(width: 1280, height: 720), folder: dir)
    var seenThere: [CoverMath.Found] = []
    if let image = page.flatMap({ NSBitmapImageRep(data: $0)?.cgImage }) { CoverMath.read(image, at: 0, into: &seenThere) }
    expectSame("cover: the mail address is offered", seenThere.map(\.kind), ["mail"])
    expectSame("cover: in the upper half, where it is", seenThere.first.map { $0.rect.midY < 0.5 && $0.rect.minX < 0.2 }, true)
    var done = false
    Task { @MainActor in await coverPixels(dir); done = true }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

private func solidPicture(_ u: URL, _ colour: NSColor) {
    let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(colour.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: u)
}
/// Red, green and blue at a point of the frame (from the top left), each 0 or 1.
@MainActor private func coverPixel(_ movie: URL, at seconds: Double, _ x: Double, _ y: Double) async -> [Int] {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    guard let img = try? await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image,
          let c = NSBitmapImageRep(cgImage: img).colorAt(x: Int(x * Double(img.width - 1)), y: Int(y * Double(img.height - 1)))?.usingColorSpace(.deviceRGB) else { return [] }
    return [c.redComponent, c.greenComponent, c.blueComponent].map { $0 > 0.3 ? 1 : 0 }
}

/// The export itself: what is covered is not in it, as a clip, in a transition, as an overlay or as a copy.
@MainActor private func coverPixels(_ dir: URL) async {
    solidPicture(dir.appendingPathComponent("red.png"), NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1))
    solidPicture(dir.appendingPathComponent("blue.png"), NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))
    let file = dir.appendingPathComponent("covered.json"), out = dir.appendingPathComponent("covered.mp4")
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"r","source":"red.png","in_seconds":0,"out_seconds":1},{"id":"b","source":"blue.png","in_seconds":0,"out_seconds":1}]}"#.utf8).write(to: file)
    let p = VideoProject(path: file.path), middle = CoverArea(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    p.setCovers("red.png", [middle])
    func render(_ url: URL = out) async { await p.rebuild(); expectSame("cover: export", await p.write(to: url, .best), .done) }
    await render()
    let inside = await coverPixel(out, at: 0.3, 0.5, 0.5), corner = await coverPixel(out, at: 0.3, 0.1, 0.1), low = await coverPixel(out, at: 0.3, 0.5, 0.9)
    expectSame("cover: covered in the export, the rest as it was", [inside, corner, low], [[0, 0, 0], [1, 0, 0], [1, 0, 0]])
    for kind in [TransitionKind.cross, .slide] {
        p.setTransition(p.cuts[1].uid, out: false, kind, seconds: 0.8)
        await render()
        var reds: [Int] = []
        // Sliding, the covered middle of the first clip moves left and is soon off the screen.
        for (t, x) in kind == .slide ? [(0.7, 0.375), (0.9, 0.125)] : [(0.7, 0.5), (0.9, 0.5), (1.1, 0.5), (1.3, 0.5)] { reds.append(await coverPixel(out, at: t, x, 0.5)[0]) }
        expectSame("cover: covered through a \(kind)", reds.allSatisfy { $0 == 0 }, true)
        // The clip coming in, before the boundary: covered there too.
        p.setCovers("blue.png", [middle])
        await render()
        let coming = await coverPixel(out, at: 0.95, kind == .slide ? 0.9 : 0.5, 0.5)
        expectSame("cover: the incoming clip of a \(kind)", coming.last, 0)
        p.setCovers("blue.png", [])
    }
    // The same file as a copy and over the video.
    p.setTransition(p.cuts[1].uid, out: false, nil, seconds: 0)
    p.duplicate(p.cuts[0].uid)
    p.showAsOverlay(p.cuts[1].uid)
    await render()
    let shown = p.overlays.first
    expectSame("cover: an overlay of the file", shown != nil, true)
    var seen: [[Int]] = []
    for t in [0.3, (shown?.start ?? 0) + 0.3] { seen.append(await coverPixel(out, at: t, 0.5, 0.5)) }
    expectSame("cover: and there", seen.map { $0[0] }, [0, 0])
    // A movie: only in its seconds.
    let movie = dir.appendingPathComponent("red.mp4")
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"r","source":"red.png","in_seconds":0,"out_seconds":2}]}"#.utf8).write(to: file)
    p.load(); await render(movie)
    try! Data(#"{"version":"1.0","metadata":{"resolution":"320x320"},"cuts":[{"id":"m","source":"red.mp4","in_seconds":0,"out_seconds":2,"speed":2}]}"#.utf8).write(to: file)
    p.load()
    p.setCovers("red.mp4", [CoverArea(middle.rect, from: 1, to: 2)])
    await render()
    let early = await coverPixel(out, at: 0.2, 0.5, 0.5), late = await coverPixel(out, at: 0.8, 0.5, 0.5)
    expectSame("cover: in seconds of the file, speed counted", [early, late], [[1, 0, 0], [0, 0, 0]])
    let board = NSPasteboard(name: NSPasteboard.Name("dc-cover-test-\(UUID().uuidString)"))
    p.copy(p.cuts[0].uid, to: board)
    let other = dir.appendingPathComponent("other.json")
    try! Data(#"{"version":"1.0","cuts":[]}"#.utf8).write(to: other)
    let q = VideoProject(path: other.path)
    expectSame("cover: pasted into another cut, covered there", [q.paste(after: nil, from: board), q.covers(of: movie).count == 1, q.cuts.first?.raw["covers"] == nil], [true, true, true])
    board.releaseGlobally()
}
