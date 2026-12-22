// Deploy Center — "Cleaner speech" of the video editor: a clip's sound without its background noise, by Apple's
// sound isolation audio unit, rendered offline into a file of its own (like the levelled copy in VideoSpeech.swift).
// The original stays as it is.

@preconcurrency import AVFoundation
import SwiftUI

enum SoundCleaning {
    /// The sound of the whole file, cleaned, as a new file with the same seconds. False when there is no sound.
    static func clean(_ file: URL, to out: URL) async throws -> Bool {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return false }
        let cut = FileManager.default.temporaryDirectory.appendingPathComponent("dc-cut-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: cut) }
        let rate = 48_000.0
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true) else { return false }
        do {   // closed, and so whole, at the end of this block
            let writer = try AVAudioFile(forWriting: cut, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: true)
            // Sound that begins late in the file begins late in the copy too.
            var lead = Int(try await track.load(.timeRange).start.seconds * rate)
            while lead > 0, let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) {
                quiet.frameLength = AVAudioFrameCount(min(lead, 4096)); lead -= 4096
                for b in UnsafeMutableAudioBufferListPointer(quiet.mutableAudioBufferList) { memset(b.mData, 0, Int(b.mDataByteSize)) }
                try writer.write(from: quiet)
            }
            guard try await SpeechAudio.read(asset, rate: rate, channels: 2, { samples in
                let frames = AVAudioFrameCount(samples.count / 2)
                guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let data = buffer.floatChannelData else { return }
                buffer.frameLength = frames
                samples.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: Int(frames) * 2) }
                try writer.write(from: buffer)
            }) else { return false }
        }
        try isolate(cut, to: out)
        return true
    }

    /// `file` through the isolation unit into `out`, as long as `file`.
    static func isolate(_ file: URL, to out: URL) throws {
        let kind = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        // Asked first: making a unit this Mac does not have would end the app.
        guard !AVAudioUnitComponentManager.shared().components(matching: kind).isEmpty else { throw CocoaError(.featureUnsupported) }
        let source = try AVAudioFile(forReading: file), format = source.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), unit = AVAudioUnitEffect(audioComponentDescription: kind)
        engine.attach(player); engine.attach(unit)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.connect(player, to: unit, format: format)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { player.stop(); engine.stop() }
        player.scheduleFile(source, at: nil)
        player.play()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096) else { throw CocoaError(.fileWriteUnknown) }
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false   // a file holds the channels side by side
        let writer = try AVAudioFile(forWriting: out, settings: settings)
        // What the unit puts out comes late by its latency: that much more is rendered and the start of it left out.
        var late = AVAudioFramePosition((unit.auAudioUnit.latency * format.sampleRate).rounded()), left = source.length
        while left > 0 {
            try Task.checkCancellation()
            let want = AVAudioFrameCount(min(4096, late > 0 ? late : left))
            guard try engine.renderOffline(want, to: buffer) == .success, buffer.frameLength > 0 else { throw CocoaError(.fileWriteUnknown) }
            if late > 0 { late -= AVAudioFramePosition(buffer.frameLength); continue }
            try writer.write(from: buffer)
            left -= AVAudioFramePosition(buffer.frameLength)
        }
    }
}

extension VideoCut {
    /// In `metadata.look` by the cut's id, so it goes along with split, duplicate and copy (VideoLook.swift).
    var cleansSound: Bool {
        get { extra["clean_sound"] as? Bool ?? false }
        set { extra["clean_sound"] = newValue ? true : nil }
    }
}

extension VideoProject {
    /// One cleaning of each source, for every trim of it.
    private static var cleaned: [String: Task<URL?, Error>] = [:]

    /// The cleaned copy of all of a file's sound; nil when it has none. It goes on when the rebuild that asked
    /// for it is cancelled by the next change: started again each time, a long file would never be done.
    private func cleanedSound(_ file: URL) async throws -> URL? {
        let day = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(file.path)|\(day)"
        if let made = Self.cleaned[key] {
            let copy = try await made.value
            if copy.map({ FileManager.default.fileExists(atPath: $0.path) }) ?? true { return copy }
        }
        let task = Task.detached { () -> URL? in
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("dc-clean-\(UUID().uuidString).caf")
            do { return try await SoundCleaning.clean(file, to: out) ? out : nil }
            catch { try? FileManager.default.removeItem(at: out); throw error }
        }
        Self.cleaned[key] = task
        do { return try await task.value } catch { Self.cleaned[key] = nil; throw error }
    }

    /// The sound a clip is heard with when it is not the clip's own: a file, and the part of it to take.
    func clipSound(_ file: URL, _ range: CMTimeRange, clean: Bool) async -> (file: URL, part: CMTimeRange)? {
        var copy: URL?
        if clean {
            do { copy = try await cleanedSound(file) }
            catch { if !Task.isCancelled { note = L("The noise could not be removed: ", "Die Geräusche ließen sich nicht entfernen: ") + error.localizedDescription } }
        }
        // A levelled copy starts with the clip, the cleaned one has the file's own seconds.
        if let level = await levelledSound(copy ?? file, range) { return (level, CMTimeRange(start: .zero, duration: range.duration)) }
        return copy.map { ($0, range) }
    }

    var cleansAll: Binding<Bool> {
        Binding(get: { !self.cuts.isEmpty && self.cuts.filter(\.primary).allSatisfy(\.cleansSound) },
                set: { on in self.edit { for i in self.cuts.indices where self.cuts[i].primary { self.cuts[i].cleansSound = on } } })
    }
}

/// In the popover of a clip's sound (VideoSound.swift).
struct CleanSoundToggle: View {
    let p: VideoProject
    let cut: VideoCut
    var body: some View {
        Toggle(L("Remove background noise", "Hintergrundgeräusche entfernen"), isOn: Binding(get: { cut.cleansSound }, set: { on in p.look(cut.uid) { $0.cleansSound = on } }))
            .help(L("Keeps the voice and takes away what is behind it; music in the clip goes too. The file stays as it is.", "Behält die Stimme und nimmt weg, was dahinter liegt; auch Musik im Clip. Die Datei bleibt, wie sie ist."))
    }
}
