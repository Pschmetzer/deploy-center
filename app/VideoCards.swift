// Deploy Center — title, text and code cards for the video editor (VideoEditor.swift): drawn by the app as a PNG
// in the frame of the cut and added as a picture clip. What a card says stays in `metadata.cards`, keyed by its
// file, so it can be written again. A changed card is a new file: ⌘Z brings the old one back, and its picture too.

import SwiftUI
import AppKit

struct CardSpec: Equatable {
    enum Kind: String, CaseIterable { case title, text, code, shot }
    enum Style: String, CaseIterable { case dark, light, blue }
    var kind = Kind.title, style = Style.dark
    var title = "", text = ""
    /// The picture of a `shot` card, as a path next to the JSON.
    var picture: String?

    init(_ kind: Kind = .title, _ title: String = "", _ text: String = "", style: Style = .dark, picture: String? = nil) {
        self.kind = kind; self.title = title; self.text = text; self.style = style; self.picture = picture
    }
    init?(_ d: [String: Any]?) {
        guard let d, let kind = (d["kind"] as? String).flatMap(Kind.init) else { return nil }
        self.init(kind, d["title"] as? String ?? "", d["text"] as? String ?? "",
                  style: (d["style"] as? String).flatMap(Style.init) ?? .dark, picture: d["picture"] as? String)
    }
    var written: [String: Any] {
        var d: [String: Any] = ["kind": kind.rawValue, "style": style.rawValue, "title": title, "text": text]
        d["picture"] = picture
        return d
    }
    /// The same card in the same frame has the same file.
    func file(_ size: CGSize) -> String {
        var h: UInt64 = 0xcbf29ce484222325   // FNV-1a
        for b in [kind.rawValue, style.rawValue, title, text, picture ?? "", "\(Int(size.width))x\(Int(size.height))"].joined(separator: "\u{1}").utf8 {
            h = (h ^ UInt64(b)) &* 0x100000001b3
        }
        return "cards/card-\(String(h, radix: 16)).png"
    }
}

enum CardCode {
    enum Colour: Equatable { case plain, keyword, string, number, comment }
    private static let words: Set<String> = [
        "actor", "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "def", "default", "defer", "do", "elif", "else",
        "enum", "export", "extension", "false", "fi", "final", "fn", "for", "from", "func", "function", "guard", "if", "impl", "import", "in",
        "init", "interface", "let", "match", "mut", "new", "nil", "none", "null", "private", "protocol", "pub", "public", "return", "self",
        "static", "struct", "super", "switch", "then", "this", "throw", "throws", "true", "try", "type", "use", "var", "void", "where", "while", "with", "yield"]
    private static let pattern = try! NSRegularExpression(pattern: #"(//.*|(?<![^\s])#.*)|("(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'|`[^`]*`)|(\b\d[\d_.xXa-fA-F]*\b)|([A-Za-z_]\w*)"#)

    /// One line in pieces of one colour each. A block comment over several lines is not followed.
    static func pieces(_ line: String) -> [(String, Colour)] {
        let s = line as NSString
        var out: [(String, Colour)] = [], at = 0
        func add(_ t: String, _ c: Colour) {
            if let last = out.last, last.1 == c { out[out.count - 1].0 += t } else if !t.isEmpty { out.append((t, c)) }
        }
        for m in pattern.matches(in: line, range: NSRange(location: 0, length: s.length)) {
            add(s.substring(with: NSRange(location: at, length: m.range.location - at)), .plain)
            let t = s.substring(with: m.range)
            let c: Colour = m.range(at: 1).location != NSNotFound ? .comment : m.range(at: 2).location != NSNotFound ? .string
                : m.range(at: 3).location != NSNotFound ? .number : words.contains(t) ? .keyword : .plain
            add(t, c)
            at = NSMaxRange(m.range)
        }
        add(s.substring(from: at), .plain)
        return out
    }
}

private struct CardView: View {
    let card: CardSpec, size: CGSize, picture: NSImage?

    private var unit: CGFloat { min(size.width, size.height) / 1080 }
    private var back: Color { switch card.style { case .dark: Color(red: 0.07, green: 0.08, blue: 0.11); case .light: Color(white: 0.96); case .blue: Color(red: 0.07, green: 0.2, blue: 0.45) } }
    private var ink: Color { card.style == .light ? Color(white: 0.08) : .white }
    private func colour(_ c: CardCode.Colour) -> Color {
        let light = card.style == .light
        return switch c {
        case .plain: ink
        case .keyword: light ? Color(red: 0.66, green: 0.1, blue: 0.5) : Color(red: 1, green: 0.48, blue: 0.7)
        case .string: light ? Color(red: 0.7, green: 0.2, blue: 0.1) : Color(red: 1, green: 0.67, blue: 0.45)
        case .number: light ? Color(red: 0.15, green: 0.3, blue: 0.8) : Color(red: 0.55, green: 0.75, blue: 1)
        case .comment: ink.opacity(0.5)
        }
    }

    private func coloured(_ line: String) -> AttributedString {
        CardCode.pieces(line).reduce(into: AttributedString()) { out, piece in
            var part = AttributedString(piece.0); part.foregroundColor = colour(piece.1); out += part
        }
    }

    var body: some View {
        ZStack {
            back
            content.padding(80 * unit)
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder private var content: some View {
        switch card.kind {
        case .title:
            VStack(spacing: 36 * unit) {
                Text(card.title).font(.system(size: 110 * unit, weight: .bold))
                if !card.text.isEmpty { Text(card.text).font(.system(size: 52 * unit)).opacity(0.75) }
            }
            .foregroundStyle(ink).multilineTextAlignment(.center).minimumScaleFactor(0.3)
        case .text:
            VStack(alignment: .leading, spacing: 48 * unit) {
                if !card.title.isEmpty { Text(card.title).font(.system(size: 72 * unit, weight: .bold)) }
                Text(card.text).font(.system(size: 60 * unit)).lineSpacing(12 * unit)
            }
            .foregroundStyle(ink).minimumScaleFactor(0.3).frame(maxWidth: .infinity, alignment: .leading)
        case .code:
            let lines = card.text.replacingOccurrences(of: "\t", with: "    ").components(separatedBy: "\n")
            // As large as the longest line and the number of lines allow.
            let room = (width: size.width - 160 * unit, height: size.height - 320 * unit)
            let point = min(48 * unit, room.width / CGFloat(max(1, lines.map(\.count).max() ?? 1)) / 0.63, room.height / CGFloat(max(1, lines.count)) / 1.35)
            VStack(alignment: .leading, spacing: 40 * unit) {
                if !card.title.isEmpty { Text(card.title).font(.system(size: 52 * unit, weight: .semibold)).foregroundStyle(ink.opacity(0.7)) }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(coloured(line.isEmpty ? " " : line)).lineLimit(1)
                    }
                }.font(.system(size: point, design: .monospaced))
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .shot:
            VStack(spacing: 40 * unit) {
                Text(card.title).font(.system(size: 72 * unit, weight: .bold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.3)
                if let picture { Image(nsImage: picture).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity) }
                if !card.text.isEmpty { Text(card.text).font(.system(size: 40 * unit)).foregroundStyle(ink.opacity(0.7)).lineLimit(2) }
            }
        }
    }
}

enum CardDraw {
    @MainActor static func png(_ card: CardSpec, _ size: CGSize, folder: URL) -> Data? {
        let picture = card.picture.flatMap { NSImage(contentsOf: URL(fileURLWithPath: $0, relativeTo: folder)) }
        let r = ImageRenderer(content: CardView(card: card, size: size, picture: picture))
        r.scale = 1; r.isOpaque = true
        return r.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
    /// Draws the card into the cut's folder and gives its path there.
    @MainActor static func write(_ card: CardSpec, _ size: CGSize, folder: URL) throws -> String {
        let name = card.file(size), url = folder.appendingPathComponent(name)
        guard let data = png(card, size, folder: folder) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return name
    }
}

extension VideoProject {
    var cards: [String: Any] { (doc["metadata"] as? [String: Any])?["cards"] as? [String: Any] ?? [:] }
    func card(_ uid: UUID?) -> CardSpec? {
        cuts.first { $0.uid == uid }.flatMap { CardSpec(cards[$0.source] as? [String: Any]) }
    }
    /// The frame of the cut: what it says, else what the preview draws.
    var cardSize: CGSize { Self.frame(doc) ?? built?.1?.renderSize ?? CGSize(width: 1920, height: 1080) }

    private func keep(_ card: CardSpec, as name: String) {
        var meta = doc["metadata"] as? [String: Any] ?? [:]
        var all = cards; all[name] = card.written
        meta["cards"] = all; doc["metadata"] = meta
    }
    /// A new card at the playhead (a clip running there is split around it), or `uid` drawn anew.
    func putCard(_ card: CardSpec, changing uid: UUID? = nil, at t: Double) {
        do {
            let name = try CardDraw.write(card, cardSize, folder: url.deletingLastPathComponent())
            if let i = cuts.firstIndex(where: { $0.uid == uid }) {
                edit { keep(card, as: name); cuts[i].raw["source"] = name }
            } else {
                let new = VideoCut(raw: ["id": Self.freeID("card", Set(cuts.map(\.id))), "source": name, "in_seconds": 0.0, "out_seconds": 3.0])
                edit { keep(card, as: name); cuts = Self.spliced(cuts, new, at: t) }
            }
        } catch { note = error.localizedDescription }
    }
}

/// "Cards" below the preview: a new one at the playhead, or the chosen one again.
struct VideoCardsMenu: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    @State private var writing: Writing?

    private struct Writing: Identifiable { let id = UUID(); var card: CardSpec; var changing: UUID? }

    var body: some View {
        Menu(L("Cards", "Karten")) {
            Button(L("Title card …", "Titelkarte …")) { writing = Writing(card: CardSpec(.title)) }
            Button(L("Text card …", "Textkarte …")) { writing = Writing(card: CardSpec(.text)) }
            Button(L("Code card …", "Codekarte …")) { writing = Writing(card: CardSpec(.code)) }
            if let c = p.card(selected) {
                Divider()
                Button(L("Edit the chosen card …", "Gewählte Karte bearbeiten …")) { writing = Writing(card: c, changing: selected) }
            }
            Divider()
            VideoProjectPicker(p: p)
        }
        .fixedSize().disabled(!p.readable)
        .sheet(item: $writing) { w in
            CardSheet(card: w.card, size: p.cardSize, folder: p.url.deletingLastPathComponent()) { p.putCard($0, changing: w.changing, at: p.playhead) }
        }
    }
}

private struct CardSheet: View {
    @State var card: CardSpec
    let size: CGSize, folder: URL
    let done: (CardSpec) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardView(card: card, size: size, picture: card.picture.flatMap { NSImage(contentsOf: URL(fileURLWithPath: $0, relativeTo: folder)) })
                .scaleEffect(min(480 / size.width, 300 / size.height))
                .frame(width: size.width * min(480 / size.width, 300 / size.height), height: size.height * min(480 / size.width, 300 / size.height))
                .frame(maxWidth: .infinity)
            TextField(L("Heading", "Überschrift"), text: $card.title)
            TextEditor(text: $card.text).font(card.kind == .code ? .body.monospaced() : .body).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator).allowsHitTesting(false))
                .accessibilityLabel(L("Text", "Text"))
            Picker(L("Style", "Stil"), selection: $card.style) {
                Text(L("Dark", "Dunkel")).tag(CardSpec.Style.dark)
                Text(L("Light", "Hell")).tag(CardSpec.Style.light)
                Text(L("Blue", "Blau")).tag(CardSpec.Style.blue)
            }.pickerStyle(.segmented)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Done", "Fertig")) { done(card); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(card.kind != .shot && card.title.isEmpty && card.text.isEmpty)
            }
        }
        .padding(16).frame(width: 520)
    }
}
