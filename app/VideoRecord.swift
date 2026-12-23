// Deploy Center — records a window, a screen or a part of a screen into the video editor's (VideoEditor.swift) cut.
// The person picks what is recorded in macOS's own picker (SCContentSharingPicker), on the click and every time:
// the app sees that and nothing else, and needs no Screen Recording permission for it. No sound.

import SwiftUI
import AppKit
import ScreenCaptureKit

enum RecordMath {
    /// A rectangle drawn on a picture shown in `shown` points, in the points of the screen of `content` size.
    static func area(_ drawn: CGRect, shown: CGSize, content: CGSize) -> CGRect {
        guard shown.width > 0, shown.height > 0 else { return .zero }
        let r = drawn.standardized.intersection(CGRect(origin: .zero, size: shown))
        if r.isNull { return .zero }
        let s = content.width / shown.width, t = content.height / shown.height
        return CGRect(x: r.minX * s, y: r.minY * t, width: r.width * s, height: r.height * t).integral
    }
    /// The pixels of the movie: as on the screen, at most 3840 on the long side, both even.
    static func pixels(_ points: CGSize, scale: CGFloat) -> (Int, Int) {
        let long = max(points.width, points.height) * scale
        let s = long > 3840 ? scale * 3840 / long : scale
        return (max(2, Int(points.width * s) / 2 * 2), max(2, Int(points.height * s) / 2 * 2))
    }
}

@MainActor final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()

    /// A screen whose part is still to be drawn.
    struct Framing: Identifiable { let id = UUID(); let picture: CGImage; let filter: SCContentFilter }
    @Published var framing: Framing?
    /// Since when it records.
    @Published private(set) var since: Date?
    /// From the click until the file is there.
    @Published private(set) var busy = false
    @Published var error = ""
    /// The cut it was started from: only its window asks for the part and shows what went wrong.
    private(set) var owner: URL?

    private var area = false
    private var stream: SCStream?
    private var file: URL?
    private var done: ((URL) -> Void)?

    /// Opens the picker; what is picked is recorded into `recordings` beside `cut`, and `done` gets the file after Stop.
    func start(area: Bool, for cut: URL, done: @escaping (URL) -> Void) {
        guard !busy else { return }
        let name = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        self.area = area; self.done = done; owner = cut; error = ""; busy = true
        file = cut.deletingLastPathComponent().appendingPathComponent("recordings/screen-\(name).mp4")
        let picker = SCContentSharingPicker.shared
        var c = SCContentSharingPickerConfiguration()
        c.allowedPickerModes = area ? [.singleDisplay] : [.singleWindow, .singleDisplay]
        picker.defaultConfiguration = c
        picker.add(self); picker.isActive = true
        picker.present()
    }
    /// The cut's window was opened again: the file goes to what it shows now.
    func hand(to cut: URL, _ done: @escaping (URL) -> Void) {
        if busy, owner == cut { self.done = done }
    }
    private func closePicker() {
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive = false
    }
    private func reset() { busy = false; since = nil; stream = nil; file = nil; done = nil; framing = nil }
    private func failed(_ e: Error) {
        let running = stream
        error = e.localizedDescription; reset()
        Task { try? await running?.stopCapture() }
    }
    func cancel() { reset() }

    private func picked(_ filter: SCContentFilter) {
        closePicker()
        guard busy, stream == nil else { return }
        guard area else { record(filter, nil); return }
        let c = SCStreamConfiguration()
        (c.width, c.height) = RecordMath.pixels(filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
        Task {
            do { framing = Framing(picture: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c), filter: filter) }
            catch { failed(error) }
        }
    }

    /// `part` in the points of the screen; nil is all that was picked.
    func record(_ filter: SCContentFilter, _ part: CGRect?) {
        framing = nil
        guard let file else { return reset() }
        let c = SCStreamConfiguration()
        if let part { c.sourceRect = part }
        (c.width, c.height) = RecordMath.pixels(part?.size ?? filter.contentRect.size, scale: CGFloat(filter.pointPixelScale))
        c.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let s = SCStream(filter: filter, configuration: c, delegate: self)
        let out = SCRecordingOutputConfiguration()
        out.outputURL = file; out.outputFileType = .mp4; out.videoCodecType = .h264
        stream = s
        Task {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try s.addRecordingOutput(SCRecordingOutput(configuration: out, delegate: self))
                try await s.startCapture()
                since = Date()
            } catch { failed(error) }
        }
    }

    func stop() {
        guard let stream else { return reset() }
        since = nil
        Task { do { try await stream.stopCapture() } catch { finished() } }
    }
    /// The file is written; once, however the recording ended.
    private func finished() {
        guard let file, let done else { return }
        let there = FileManager.default.fileExists(atPath: file.path)
        reset()
        if there { done(file) }
    }
}

extension ScreenRecorder: SCContentSharingPickerObserver, SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter
        Task { @MainActor in picked(filter) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in closePicker(); reset() }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ e: Error) {
        Task { @MainActor in closePicker(); failed(e) }
    }
    nonisolated func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) {
        Task { @MainActor in finished() }
    }
    nonisolated func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: Error) {
        Task { @MainActor in failed(e) }
    }
    /// Also when the person ends it from the menu bar; the file may still be closing then.
    nonisolated func stream(_ s: SCStream, didStopWithError e: Error) {
        let ended = ObjectIdentifier(s)
        Task { @MainActor in
            since = nil
            try? await Task.sleep(for: .seconds(2))
            if stream.map(ObjectIdentifier.init) == ended { finished() }
        }
    }
}

extension VideoProject {
    /// A finished recording as a clip at the playhead.
    func addRecording(_ file: URL, at t: Double) async {
        guard var c = await Self.newCuts([file], taken: Set(cuts.map(\.id))).first else {
            note = L("The recording cannot be read.", "Die Aufnahme ist nicht lesbar."); return
        }
        c.raw["source"] = "recordings/" + file.lastPathComponent
        edit { cuts = Self.spliced(cuts, c, at: t) }
    }
}

/// Record and Stop below the preview.
struct VideoRecordButton: View {
    @ObservedObject var p: VideoProject
    @ObservedObject private var recorder = ScreenRecorder.shared

    var body: some View {
        Group {
            if let since = recorder.since {
                Button { recorder.stop() } label: {
                    HStack(spacing: 4) { Image(systemName: "stop.circle.fill").foregroundStyle(.red); Text(since, style: .timer).monospacedDigit() }
                }.help(L("Stops the recording and adds it at the playhead", "Beendet die Aufnahme und setzt sie am Abspielkopf ein"))
            } else {
                Menu(L("Record", "Aufnehmen")) {
                    Button(L("A window or a screen …", "Ein Fenster oder einen Bildschirm …")) { start(area: false) }
                    Button(L("A part of a screen …", "Einen Bildschirmausschnitt …")) { start(area: true) }
                    if !recorder.error.isEmpty { Text(recorder.error) }
                }.fixedSize().disabled(!p.readable || recorder.busy)
            }
        }
        .sheet(item: Binding(get: { recorder.owner == p.url ? recorder.framing : nil }, set: { if $0 == nil, recorder.framing != nil { recorder.cancel() } })) { AreaSheet(framing: $0) }
        .onAppear { recorder.hand(to: p.url, add) }
        .onChange(of: recorder.error) { if recorder.owner == p.url, !recorder.error.isEmpty { p.note = recorder.error } }
    }

    private func start(area: Bool) {
        recorder.start(area: area, for: p.url, done: add)
    }
    private func add(_ file: URL) { Task { await p.addRecording(file, at: p.playhead) } }
}

/// The picked screen: drag over the part to record.
private struct AreaSheet: View {
    let framing: ScreenRecorder.Framing
    @State private var drawn = CGRect.zero
    @State private var shown = CGSize.zero

    var body: some View {
        VStack(spacing: 10) {
            Text(L("Drag over the part to record", "Ziehe über den Ausschnitt, der aufgenommen werden soll")).font(.headline)
            Image(decorative: framing.picture, scale: 1).resizable().scaledToFit()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { shown = $0 }
                .overlay(alignment: .topLeading) {
                    Rectangle().strokeBorder(.red, lineWidth: 2).frame(width: drawn.width, height: drawn.height).offset(x: drawn.minX, y: drawn.minY)
                }
                .gesture(DragGesture(minimumDistance: 2).onChanged {
                    drawn = CGRect(origin: $0.startLocation, size: $0.translation).standardized
                })
                .frame(maxWidth: 760, maxHeight: 480)
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen")) { ScreenRecorder.shared.cancel() }.keyboardShortcut(.cancelAction)
                Button(L("Record", "Aufnehmen")) {
                    ScreenRecorder.shared.record(framing.filter, RecordMath.area(drawn, shown: shown, content: framing.filter.contentRect.size))
                }.keyboardShortcut(.defaultAction).disabled(drawn.width < 16 || drawn.height < 16)
            }
        }
        .padding(16).frame(width: 800)
        .interactiveDismissDisabled()
    }
}
