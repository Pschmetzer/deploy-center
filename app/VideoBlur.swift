// Deploy Center — areas of the video editor's (VideoEditor.swift) footage covered in the preview and the export: for
// keys, mail addresses and names. A solid fill, so nothing of the original is left, drawn by the compositor
// (VideoLookColor.swift). They belong to the file, not to one clip (`metadata.covers`, by source): a split, a copy,
// a transition or an overlay of the same file is covered too. Text recognition only offers places to tick.

import SwiftUI
import AppKit
import AVFoundation
import CoreImage
import Vision

struct CoverArea: Equatable {
    /// In the picture as it is shown, 0…1 from the top left.
    var rect: CGRect
    /// Seconds of the file; without `to` until its end.
    var from = 0.0, to: Double?
    var what = ""

    init(_ rect: CGRect, from: Double = 0, to: Double? = nil, what: String = "") { self.rect = rect; self.from = from; self.to = to; self.what = what }
    init?(_ d: [String: Any]) {
        func n(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        guard let x = n("x"), let y = n("y"), let w = n("width"), let h = n("height") else { return nil }
        self.init(CGRect(x: x, y: y, width: w, height: h), from: n("from_seconds") ?? 0, to: n("to_seconds"), what: d["what"] as? String ?? "")
    }
    var written: [String: Any] {
        func r(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
        var d: [String: Any] = ["x": r(rect.minX), "y": r(rect.minY), "width": r(rect.width), "height": r(rect.height), "from_seconds": r(from), "what": what]
        d["to_seconds"] = to.map(r)
        return d
    }
    /// A picture has no seconds: there it always covers. The margin is more than one frame.
    func covers(_ second: Double, still: Bool) -> Bool { still || (second >= from - 0.05 && second <= (to ?? .infinity) + 0.05) }
}

enum CoverMath {
    /// A rectangle of the shown picture, in the file's own picture before `turn`; both 0…1 from the top left.
    static func natural(_ shown: CGRect, size: CGSize, turn: CGAffineTransform) -> CGRect {
        let box = CGRect(origin: .zero, size: size).applying(turn)
        guard size.width > 0, size.height > 0, box.width > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }   // unknown: all of it
        let r = CGRect(x: box.minX + shown.minX * box.width, y: box.minY + shown.minY * box.height, width: shown.width * box.width, height: shown.height * box.height)
            .applying(turn.inverted())
        return CGRect(x: r.minX / size.width, y: r.minY / size.height, width: r.width / size.width, height: r.height / size.height)
    }
    /// `image` (Core Image, from the bottom) with the rectangles filled.
    /// `e` is the extent of the file's picture, which the fractions count in.
    static func cover(_ image: CIImage, _ rects: [CGRect], of e: CGRect) -> CIImage {
        return rects.reduce(image) { out, r in
            let box = CGRect(x: e.minX + r.minX * e.width, y: e.minY + (1 - r.maxY) * e.height, width: r.width * e.width, height: r.height * e.height).integral.intersection(e)
            return box.isEmpty ? out : CIImage(color: CIColor(red: 0.08, green: 0.08, blue: 0.09)).cropped(to: box).composited(over: out)
        }
    }

    private static let patterns: [(String, NSRegularExpression)] = [
        ("mail", #"[A-Z0-9._%+-]+ ?@ ?[A-Z0-9.-]+\.[A-Z]{2,}"#),
        ("key", #"(sk|pk|rk)[-_][A-Z0-9_-]{8,}|gh[pousr]_[A-Z0-9]{16,}|github_pat_\w{20,}|AKIA[0-9A-Z]{12,}|xox[abprs]-[A-Z0-9-]{10,}|eyJ[\w-]{8,}\.[\w.-]{8,}"#),
        ("key", #"(?<![\w+/=-])(?=[\w+/=-]*\d)(?=[\w+/=-]*[A-Z])[\w+/=-]{20,}"#),
        ("domain", #"(https?://)?\b([A-Z0-9-]+\.)+(com|net|org|io|dev|app|de|at|ch|co|uk|eu|info|ai|sh|me|cloud|xyz)\b(/\S*)?"#),
        ("phone", #"(?<![\w.])\+?\(?\d(?:[ ()/-]?\d){7,}(?![\w.])"#),
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: .caseInsensitive)) }

    /// Mail addresses, keys, domains and phone numbers in a line; one that lies inside another counts once.
    static func secrets(_ line: String) -> [(kind: String, range: Range<String.Index>)] {
        var out: [(kind: String, range: Range<String.Index>)] = []
        for (kind, p) in patterns {
            for m in p.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let r = Range(m.range, in: line), !out.contains(where: { $0.range.overlaps(r) }) else { continue }
                out.append((kind, r))
            }
        }
        return out
    }

    struct Found: Identifiable, Equatable { let id = UUID(); var kind: String, text: String, rect: CGRect, first: Double, last: Double }
    /// One place more that was read: the same text, or the same spot, makes its rectangle and time grow.
    static func merge(_ all: inout [Found], kind: String, text: String, rect: CGRect, at t: Double) {
        if let i = all.firstIndex(where: { f in
            let both = f.rect.intersection(rect)
            return f.kind == kind && (f.text == text || (!both.isNull && both.width * both.height > 0.5 * rect.width * rect.height))
        }) {
            all[i].rect = all[i].rect.union(rect); all[i].last = max(all[i].last, t); all[i].first = min(all[i].first, t)
        } else {
            all.append(Found(kind: kind, text: text, rect: rect, first: t, last: t))
        }
    }

    static func name(_ kind: String) -> String {
        switch kind {
        case "mail": L("Mail address", "Mailadresse")
        case "key": L("Key", "Schlüssel")
        case "domain": L("Domain", "Domain")
        case "phone": L("Phone number", "Telefonnummer")
        default: L("Area", "Bereich")
        }
    }

    /// What can be read in one picture of the file.
    nonisolated static func read(_ image: CGImage, at t: Double, into all: inout [Found]) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false   // it rewrites keys and addresses into words
        try? VNImageRequestHandler(cgImage: image).perform([request])
        for seen in request.results ?? [] {
            guard let text = seen.topCandidates(1).first else { continue }
            for (kind, range) in secrets(text.string) {
                let b = (try? text.boundingBox(for: range))?.boundingBox ?? seen.boundingBox
                // Vision counts from the bottom; a little wider than the letters.
                let rect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
                    .insetBy(dx: -0.006, dy: -0.006).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                merge(&all, kind: kind, text: String(text.string[range]), rect: rect, at: t)
            }
        }
    }
    /// A picture of the file, turned as it is shown.
    nonisolated static func picture(_ file: URL, still: Bool, at t: Double) async -> CGImage? {
        if still {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2560]
            return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
        }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
}

extension VideoProject {
    private var allCovers: [String: Any] { (doc["metadata"] as? [String: Any])?["covers"] as? [String: Any] ?? [:] }
    func covers(_ source: String) -> [CoverArea] { (allCovers[source] as? [[String: Any]] ?? []).compactMap(CoverArea.init) }
    func storeCovers(_ source: String, _ areas: [CoverArea]) {
        var meta = doc["metadata"] as? [String: Any] ?? [:], all = allCovers
        all[source] = areas.isEmpty ? nil : areas.map(\.written)
        meta["covers"] = all.isEmpty ? nil : all
        doc["metadata"] = meta.isEmpty ? nil : meta
    }
    func setCovers(_ source: String, _ areas: [CoverArea]) {
        guard areas != covers(source) else { return }
        edit { storeCovers(source, areas) }
    }

    /// Every covered area of a file, however this entry or another names the file.
    func covers(of file: URL) -> [CoverArea] {
        let path = file.standardizedFileURL.path
        return allCovers.keys.sorted().filter { resolve($0)?.standardizedFileURL.path == path }.flatMap { covers($0) }
    }

    /// What a layer of `file` hides at a second of the timeline, for `LookLayer.cover`; nil when nothing.
    func coverAt(_ file: URL?, natural: CGSize, turn: CGAffineTransform, still: Bool, second: @escaping (Double) -> Double) -> ((Double) -> [CGRect])? {
        let areas = file.map { covers(of: $0) } ?? []
        guard !areas.isEmpty else { return nil }
        let placed = areas.map { (area: $0, rect: CoverMath.natural($0.rect, size: natural, turn: turn)) }
        return { t in let s = second(t); return placed.filter { $0.area.covers(s, still: still) }.map(\.rect) }
    }

    var coverRemarks: [String] {
        allCovers.isEmpty ? [] : [L("Covered areas are only in this editor’s preview and export: OpenMontage and Final Cut show the original.",
                                    "Abgedeckte Bereiche gibt es nur in Vorschau und Export dieses Editors: OpenMontage und Final Cut zeigen das Original.")]
    }
}

/// "Cover" below the preview, for the chosen clip.
struct VideoCoverButton: View {
    @ObservedObject var p: VideoProject
    let selected: UUID?
    @State private var clip: Clip?

    private struct Clip: Identifiable { let id = UUID(); let cut: VideoCut; let file: URL }

    var body: some View {
        Button(L("Cover …", "Abdecken …")) {
            if let cut = p.cuts.first(where: { $0.uid == selected }), let file = p.resolve(cut.source) { clip = Clip(cut: cut, file: file) }
        }
        .disabled(!p.readable || selected == nil)
        .help(L("Hides keys, mail addresses or names in the chosen clip", "Verdeckt Schlüssel, Mailadressen oder Namen im gewählten Clip"))
        .sheet(item: $clip) { CoverSheet(p: p, cut: $0.cut, file: $0.file) }
    }
}

private struct CoverSheet: View {
    @ObservedObject var p: VideoProject
    let cut: VideoCut, file: URL
    @Environment(\.dismiss) private var dismiss
    @State private var second = 0.0
    @State private var picture: CGImage?
    @State private var drawn: CGRect?
    @State private var shown = CGSize.zero
    @State private var found: [CoverMath.Found] = []
    @State private var ticked: Set<UUID> = []
    @State private var looking: Task<Void, Never>?
    @State private var looked = false

    private var still: Bool { VideoProject.isStill(file) }
    private var areas: [CoverArea] { p.covers(cut.source) }

    private func place(_ r: CGRect) -> CGRect { CGRect(x: r.minX * shown.width, y: r.minY * shown.height, width: r.width * shown.width, height: r.height * shown.height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Drag over what must not be seen", "Ziehe über das, was nicht zu sehen sein darf")).font(.headline)
            Group {
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit() } else { Color.secondary.opacity(0.15).aspectRatio(16 / 9, contentMode: .fit) }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { shown = $0 }
            .overlay(alignment: .topLeading) {
                ForEach(Array(areas.enumerated()), id: \.offset) { _, a in
                    let r = place(a.rect)
                    if a.covers(second, still: still) { Rectangle().fill(.black).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY) }
                }
            }
            .overlay(alignment: .topLeading) {
                if let drawn { Rectangle().strokeBorder(.red, lineWidth: 2).frame(width: drawn.width, height: drawn.height).offset(x: drawn.minX, y: drawn.minY) }
            }
            .gesture(DragGesture(minimumDistance: 2).onChanged {
                drawn = CGRect(origin: $0.startLocation, size: $0.translation).standardized.intersection(CGRect(origin: .zero, size: shown))
            }.onEnded { _ in
                if let d = drawn, d.width > 4, d.height > 4, shown.width > 0, shown.height > 0, picture != nil {
                    p.setCovers(cut.source, areas + [CoverArea(CGRect(x: d.minX / shown.width, y: d.minY / shown.height, width: d.width / shown.width, height: d.height / shown.height))])
                }
                drawn = nil
            })
            .frame(maxWidth: .infinity, maxHeight: 340)
            if !still, cut.outS > cut.inS {
                Slider(value: $second, in: cut.inS...cut.outS) { Text(L("Second", "Sekunde")) }
            }
            List {
                ForEach(Array(areas.enumerated()), id: \.offset) { i, a in row(i, a) }
                if !found.isEmpty {
                    Section(L("Found – tick what to cover", "Gefunden – ankreuzen, was abgedeckt wird")) {
                        ForEach(found) { f in
                            Toggle(isOn: Binding(get: { ticked.contains(f.id) }, set: { if $0 { ticked.insert(f.id) } else { ticked.remove(f.id) } })) {
                                HStack {
                                    Text(CoverMath.name(f.kind)).bold()
                                    Text(f.text).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if !still { Text(String(format: "%.1f–%.1f s", f.first, f.last)).monospacedDigit().foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }.frame(height: 170)
            Text(L("Text recognition looks at a few pictures and may miss some; it does not find names. Watch the export before you share it.",
                   "Die Texterkennung sieht sich nur einige Bilder an und kann etwas übersehen; Namen findet sie nicht. Sieh dir den Export an, bevor du ihn teilst."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Look for addresses, keys and numbers", "Adressen, Schlüssel und Nummern suchen")) { look() }.disabled(looking != nil)
                if looking != nil { ProgressView().controlSize(.small) }
                else if looked, found.isEmpty { Text(L("Nothing found.", "Nichts gefunden.")).foregroundStyle(.secondary) }
                Spacer()
                Button(L("Add an area", "Bereich hinzufügen")) { p.setCovers(cut.source, areas + [CoverArea(CGRect(x: 0.3, y: 0.4, width: 0.4, height: 0.2))]) }
                if !found.isEmpty { Button(L("Cover the ticked ones", "Angekreuzte abdecken")) { add() }.disabled(ticked.isEmpty) }
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 680)
        .onAppear { second = cut.inS }
        .onDisappear { looking?.cancel() }
        .task(id: second) { picture = await CoverMath.picture(file, still: still, at: second) ?? picture }
    }

    /// One area; it covers the whole file unless its seconds are narrowed.
    private func row(_ i: Int, _ a: CoverArea) -> some View {
        func change(_ edit: (inout CoverArea) -> Void) {
            var all = areas
            guard all.indices.contains(i) else { return }
            edit(&all[i]); p.setCovers(cut.source, all)
        }
        // In percent of the picture, so an area can be placed without the mouse; it stays inside the picture.
        func percent(_ name: String, _ get: CGFloat, _ set: @escaping (inout CGRect, CGFloat) -> Void) -> AnyView {
            let value = Binding<Double>(get: { Double(get) * 100 }, set: { v in change { (a: inout CoverArea) in
                set(&a.rect, CGFloat(min(100, max(0, v)) / 100))
                a.rect.origin.x = min(a.rect.origin.x, 1 - a.rect.width); a.rect.origin.y = min(a.rect.origin.y, 1 - a.rect.height)
            } })
            return AnyView(TextField(name, value: value, format: .number.precision(.fractionLength(0))).frame(width: 110))
        }
        let box = HStack {
            percent(L("Left %", "Links %"), a.rect.minX) { $0.origin.x = $1 }
            percent(L("Top %", "Oben %"), a.rect.minY) { $0.origin.y = $1 }
            percent(L("Width %", "Breite %"), a.rect.width) { $0.size.width = max(0.01, $1) }
            percent(L("Height %", "Höhe %"), a.rect.height) { $0.size.height = max(0.01, $1) }
        }.font(.caption)
        let head = HStack {
            Text(CoverMath.name(a.what) + " \(i + 1)")
            Spacer()
            if !still {
                Toggle(L("Always", "Immer"), isOn: Binding(get: { a.from == 0 && a.to == nil }, set: { on in change { $0.from = on ? 0 : second; $0.to = on ? nil : cut.outS } }))
                if a.from != 0 || a.to != nil {
                    TextField(L("From", "Von"), value: Binding(get: { a.from }, set: { v in change { $0.from = max(0, v) } }), format: .number.precision(.fractionLength(0...2))).frame(width: 56)
                    TextField(L("To", "Bis"), value: Binding(get: { a.to ?? cut.outS }, set: { v in change { $0.to = max($0.from, v) } }), format: .number.precision(.fractionLength(0...2))).frame(width: 56)
                }
            }
            Button { var all = areas; if all.indices.contains(i) { all.remove(at: i); p.setCovers(cut.source, all) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).accessibilityLabel(L("Remove area", "Bereich entfernen"))
        }
        return VStack(alignment: .leading, spacing: 4) { head; box }
    }

    private func look() {
        found = []; ticked = []; looked = false
        let file = file, still = still, from = cut.inS, to = cut.outS
        looking = Task {
            var all: [CoverMath.Found] = []
            // Every half second, at most 60 pictures.
            let step = max(0.5, (to - from) / 60)
            for t in still ? [0] : Array(stride(from: from, to: max(to, from + 0.01), by: step)) {
                if Task.isCancelled { return }
                guard let image = await CoverMath.picture(file, still: still, at: t) else { continue }
                let before = all
                all = await Task.detached { var a = before; CoverMath.read(image, at: t, into: &a); return a }.value
            }
            found = all; looked = true; looking = nil
        }
    }
    private func add() {
        p.setCovers(cut.source, areas + found.filter { ticked.contains($0.id) }.map { CoverArea($0.rect, what: $0.kind) })
        found.removeAll { ticked.contains($0.id) }; ticked = []
    }
}
