// Deploy Center — tidying a cut by its sound and words: silences, fillers and repeats. What is found is offered in a list to tick, and
// cutting the ticked ones is one step to undo.

import SwiftUI
@preconcurrency import AVFoundation

/// Something that could be cut out, in timeline seconds.
struct SpeechOffer: Identifiable {
    let id = UUID()
    var span: SpeechSpan, label: String
    var on = true
}

extension VideoProject {
    /// The quiet stretches of the clips with sound. Stills and clips without sound are never offered.
    func silenceOffers(below: Float = -40, least: Double = 0.7) async -> [SpeechOffer] {
        let places = speechPlacements
        var quiet: [String: [SpeechSpan]] = [:]
        for source in Set(places.filter { $0.cut != nil }.map(\.source)) {
            guard let file = resolve(source), !Self.isStill(file), let levels = try? await SpeechAudio.levels(file) else { continue }
            quiet[source] = SpeechSpan.silences(levels: levels, window: 0.05, below: below, least: least)
        }
        return SpeechSpan.timelineSilences(places, quiet).map { s in
            SpeechOffer(span: s, label: String(format: "%.1f s ", s.length) + L("of silence", "Stille"))
        }
    }

    /// Fillers and repeats in what the clips say; it needs the subtitles.
    func stumbleOffers(language: String) -> [SpeechOffer] {
        SpeechText.stumbles(SpeechText.timelineWords(shownSubtitles), language: language).map { s in
            SpeechOffer(span: s.span, label: (s.repeated ? L("twice: ", "doppelt: ") : L("filler: ", "Füllwort: ")) + s.text)
        }
    }

    /// Takes these stretches out of the clips; narration that starts later moves up with the picture.
    func cutOut(_ gone: [SpeechSpan]) {
        guard !gone.isEmpty else { return }
        var places: [Int: SpeechPlacement] = [:]
        for p in speechPlacements { if let i = p.cut { places[i] = p } }
        var taken = Set(cuts.map(\.id)), out: [VideoCut] = []
        for (i, c) in cuts.enumerated() {
            guard let p = places[i] else { out.append(c); continue }
            let keep = SpeechSpan.pieces(of: p, without: gone)
            if keep.count == 1, abs(keep[0].start - c.inS) + abs(keep[0].end - c.outS) < 0.005 { out.append(c); continue }
            for (n, k) in keep.enumerated() {
                // The first piece is the clip itself; the others are clips of their own.
                var piece = n == 0 ? c : VideoCut(raw: c.raw)
                if n > 0 { piece.raw["id"] = Self.freeID("\(c.id)-\(n + 1)", taken); taken.insert(piece.id) }
                piece.inS = k.start; piece.outS = k.end
                // As at a split: the way in belongs to the first piece, the way out to the last, a slow zoom goes on.
                if n > 0 { piece.raw["transition_in"] = nil; piece.raw["fade_in_seconds"] = nil }
                if n < keep.count - 1 { piece.raw["transition_out"] = nil; piece.raw["fade_out_seconds"] = nil }
                let r = c.ramp
                if r.from != r.to, c.outS > c.inS {
                    func zoom(_ s: Double) -> Double { r.from + (r.to - r.from) * (s - c.inS) / (c.outS - c.inS) }
                    piece.ramp = (zoom(k.start), zoom(k.end))
                }
                out.append(piece)
            }
        }
        let before = snapshot
        cuts = out
        follow(before.cuts)
        // What went is known exactly, so the narration moves by that and not also as `follow` would.
        if var audio = before.doc["audio"] as? [String: Any], var narration = audio["narration"] as? [String: Any],
           let segments = narration["segments"] as? [[String: Any]] {
            narration["segments"] = segments.map { s in
                var s = s
                for key in ["start_seconds", "end_seconds"] where s[key] != nil {
                    s[key] = SpeechText.rounded(SpeechSpan.shifted(SpeechText.number(s[key]), without: gone))
                }
                return s
            }
            audio["narration"] = narration; doc["audio"] = audio
        }
        committed(from: before)
    }
}

/// The tab of the speech panel that looks for things to cut.
struct SpeechTidy: View {
    @ObservedObject var p: VideoProject
    @State private var offers: [SpeechOffer] = []
    @State private var looked: String?
    @State private var busy = false
    @AppStorage(SpeechJob.languageKey) private var language = isGerman ? "de-DE" : "en-US"
    /// What counts as silence: at least this long and quieter than this; a loud room needs a higher limit.
    @AppStorage("videoSilenceLeast") private var least = 0.7
    @AppStorage("videoSilenceBelow") private var below = -40.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Same loudness for all clips", "Alle Clips gleich laut"), isOn: p.levelsVoice)
                .help(L("Brings the speech of every clip to one level, in the preview and the export", "Bringt die Sprache jedes Clips auf eine Lautstärke, in der Vorschau und im Export"))
            Toggle(L("Remove background noise in all clips", "Hintergrundgeräusche in allen Clips entfernen"), isOn: p.cleansAll)
                .help(L("Keeps the voices and takes away what is behind them, in the preview and the export", "Behält die Stimmen und nimmt weg, was dahinter liegt, in der Vorschau und im Export"))
            VStack(alignment: .leading) {
                Slider(value: $least, in: 0.3...3, step: 0.1) { Text(L("From \(uiNumber(least, digits: 1...1)) s long", "Ab \(uiNumber(least, digits: 1...1)) s Länge")) }
                Slider(value: $below, in: -60 ... -20, step: 2) { Text(L("Quieter than \(Int(below)) dB", "Leiser als \(Int(below)) dB")) }
                Button(L("Find silences", "Stille suchen")) { find { await p.silenceOffers(below: Float(below), least: least) } }
                Button(L("Find fillers and repeats", "Füllwörter und Doppler suchen")) { find { p.stumbleOffers(language: language) } }
                    .disabled(p.subtitleLines.isEmpty).help(L("Needs the subtitles. The recognition leaves out some ums itself.", "Braucht die Untertitel. Manche Ähs lässt schon die Erkennung weg."))
                if busy { ProgressView().controlSize(.small) }
            }
            .disabled(busy || !p.ready)
            if let looked { Text(looked).font(.caption).foregroundStyle(.secondary) }
            List($offers) { $o in
                HStack {
                    Toggle(isOn: $o.on) { Text(TimelineMath.label(o.span.start, digits: 1) + "  " + o.label) }
                    Spacer()
                    Button { p.player.pause(); p.clock.scrub(to: max(0, o.span.start - 0.5)) } label: { Image(systemName: "play.circle") }
                        .buttonStyle(.plain).accessibilityLabel(L("Go there", "Dorthin springen"))
                }
            }
            if !offers.isEmpty {
                let ticked = offers.filter(\.on)
                Button(L("Cut the ticked (\(ticked.count))", "Angehakte schneiden (\(ticked.count))")) { p.cutOut(ticked.map(\.span)) }
                    .buttonStyle(.borderedProminent).disabled(ticked.isEmpty || !p.ready)
            }
        }
        // What was found belongs to the cut as it was.
        .onChange(of: p.version) { offers = []; looked = nil }
    }

    private func find(_ search: @escaping @MainActor () async -> [SpeechOffer]) {
        let version = p.version
        busy = true; looked = nil; offers = []
        Task {
            let found = await search()
            busy = false
            guard version == p.version else { return }
            offers = found
            if found.isEmpty { looked = L("Nothing found.", "Nichts gefunden.") }
        }
    }
}

/// The tab with what is said: deleting a sentence takes that part of the clip out.
struct SpeechTranscript: View {
    @ObservedObject var p: VideoProject
    @State private var selected: Set<Int> = []
    @FocusState private var inList: Bool

    var body: some View {
        let sentences = SpeechText.sentences(SpeechText.timelineWords(p.shownSubtitles))
        VStack(alignment: .leading, spacing: 8) {
            if sentences.isEmpty { Text(L("Make subtitles first: their words are the transcript.", "Erst Untertitel erstellen: ihre Wörter sind das Transkript.")).font(.callout).foregroundStyle(.secondary) }
            List(sentences, selection: $selected) { s in
                HStack(alignment: .firstTextBaseline) {
                    Text(TimelineMath.label(s.start, digits: 1)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Text(s.text).foregroundStyle(s.cuttable ? .primary : .secondary)
                    Spacer()
                    Button { p.player.pause(); p.clock.scrub(to: s.start) } label: { Image(systemName: "play.circle") }
                        .buttonStyle(.plain).accessibilityLabel(L("Go there", "Dorthin springen"))
                }
                .help(s.cuttable ? "" : L("Said by the narration, which cannot be cut", "Sagt der Sprechertext, der sich nicht schneiden lässt"))
            }
            // ⌫ goes to the editor's key monitor, which would take it for the selected clip.
            .focused($inList)
            .onChange(of: inList) { p.deleteKey = inList ? { cut(SpeechText.sentences(SpeechText.timelineWords(p.shownSubtitles))) } : nil }
            // A click on a clip does not take the keyboard from the list, but ⌫ means the clip then.
            .onChange(of: p.picked) { inList = false }
            .onDisappear { p.deleteKey = nil }
            Button(L("Cut the selected out of the video", "Ausgewählte aus dem Video schneiden")) { cut(sentences) }
                .disabled(!p.ready || !sentences.contains { selected.contains($0.id) && $0.cuttable })
        }
        .onChange(of: p.version) { selected = [] }
    }

    private func cut(_ sentences: [SpeechSentence]) {
        guard p.ready else { return }
        p.cutOut(sentences.filter { selected.contains($0.id) && $0.cuttable }.map(\.span))
        selected = []
    }
}
