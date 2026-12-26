// Deploy Center for iPhone — "Talk": the phone in the pocket, headphones on. A press on play/pause records, the words go signed
// to the Mac, its chat answers, and the phone reads the answer and every update out (docs/REMOTE.md, "Talk").
//
// The microphone stays open while this is on, because iOS does not let an app start recording in the background. What it
// hears is dropped at once unless the person has pressed the button.
import AVFoundation
import AppIntents
import CryptoKit
import MediaPlayer
import Speech
import SwiftUI

/// The recording that wants the sound right now, if any. The sound comes on a thread of its own.
private final class TalkTap: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    func use(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { request = r } }
    func take(_ b: AVAudioPCMBuffer) { lock.withLock { request?.append(b) } }
    /// Outside the main actor, or the closure would belong to it.
    nonisolated func install(on node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 2048, format: node.outputFormat(forBus: 0)) { [self] b, _ in take(b) }
    }
}

@MainActor
final class TalkMode: ObservableObject {
    static let shared = TalkMode()
    static let languageKey = "talkLanguage", musicKey = "talkMusic", micKey = "talkHeadsetMic"
    enum Phase { case off, connecting, ready, listening, sending }

    @Published private(set) var phase = Phase.off
    @Published private(set) var problem: String?
    @Published private(set) var lines: [TalkFeed.Line] = []
    @Published private(set) var said: String?

    /// Made anew for each session and only ever in memory.
    private var key: P256.Signing.PrivateKey?
    private var session: String?
    private var n = 0, lastLine = 0
    private var until = Date.distantPast
    private var loop: Task<Void, Never>?
    private var recording: Task<Void, Never>?
    private var engine = AVAudioEngine()
    private let tap = TalkTap()
    private var silence: AVAudioPlayer?
    private let voice = AVSpeechSynthesizer()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var observers: [NSObjectProtocol] = []
    private var stopAsked = false
    private var lastPress = Date.distantPast

    var language: String { UserDefaults.standard.string(forKey: Self.languageKey) ?? L("en-US", "de-DE") }
    private func t(_ en: String, _ de: String) -> String { language.hasPrefix("de") ? de : en }
    private var music: Bool { UserDefaults.standard.bool(forKey: Self.musicKey) }

    // MARK: on and off

    func start() async {
        guard phase == .off else { return }
        problem = nil; phase = .connecting
        guard await AVAudioApplication.requestRecordPermission(), await Self.speechAllowed() else {
            fail(L("Allow the microphone and speech recognition for Deploy Center in the iPhone's settings.",
                   "Erlaube Deploy Center in den iPhone-Einstellungen Mikrofon und Spracherkennung.")); return
        }
        let k = P256.Signing.PrivateKey(), box = RemoteOutbox.shared
        // Face ID is asked in here, once for the whole session.
        guard let id = await box.send("talk.open", ["key": TalkSay.text(k.publicKey)], title: L("Talk", "Sprechen")) else {
            fail(box.problem ?? L("The Mac could not be asked.", "Der Mac konnte nicht gefragt werden.")); return
        }
        do { try startSound() } catch { fail(error.localizedDescription); return }
        key = k; session = id; n = 0; lastLine = 0; lines = []; said = nil
        until = Date().addingTimeInterval(Double(TalkSay.maxHours) * 3600)
        loop = Task { await follow(id, asked: Date()) }
    }

    func stop() {
        loop?.cancel(); recording?.cancel(); tap.use(nil)
        loop = nil; recording = nil; key = nil; session = nil; phase = .off
        voice.stopSpeaking(at: .immediate); silence?.stop()
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        for (c, t) in targets { c.removeTarget(t) }
        for o in observers { NotificationCenter.default.removeObserver(o) }
        targets = []; observers = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    private func fail(_ why: String) { stop(); problem = why }

    /// Looks at what the Mac wrote every two seconds. The first line of this session says that the Mac listens.
    private func follow(_ id: String, asked: Date) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if phase == .connecting {
                RemoteOutbox.shared.refresh()
                if let e = RemoteOutbox.shared.log.entries.first(where: { $0.id == id }), e.state.finished, e.state != .done {
                    fail(RemoteRow.label(e, silent: false)); return
                }
                if Date().timeIntervalSince(asked) > 180 {
                    fail(L("The Mac does not answer. Is it awake, with Deploy Center open and this iPhone paired?",
                           "Der Mac antwortet nicht. Ist er wach, Deploy Center offen und dieses iPhone gekoppelt?")); return
                }
            }
            if Date() > until { say(t("The session has ended. Start it again.", "Die Sitzung ist beendet. Starte sie neu.")); fail(L("Ended after \(TalkSay.maxHours) hours.", "Nach \(TalkSay.maxHours) Stunden beendet.")); return }
            guard phase != .listening, let d = PhoneLink.readItem(TalkFeed.item), let f = try? JSONDecoder().decode(TalkFeed.self, from: d), f.session == id else { continue }
            let new = f.new(after: lastLine)
            guard let last = new.last else { continue }
            lastLine = last.n
            if phase == .connecting || (phase == .sending && new.contains(where: \.answer)) { phase = .ready }
            lines = Array((lines + new).suffix(20))
            for l in new { say(l.text, in: l.lang) }
        }
    }

    // MARK: sound

    private func startSound() throws {
        let s = AVAudioSession.sharedInstance()
        var o: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .defaultToSpeaker]
        // The headset's microphone makes everything sound like a phone call; without it the iPhone's own one listens.
        if UserDefaults.standard.object(forKey: Self.micKey) as? Bool ?? true { o.insert(.allowBluetoothHFP) }
        if music { o.formUnion([.mixWithOthers, .duckOthers]) }
        try s.setCategory(.playAndRecord, mode: .default, options: o)
        try s.setActive(true)
        try startEngine()
        if targets.isEmpty {
            let c = MPRemoteCommandCenter.shared()
            targets = [c.togglePlayPauseCommand, c.playCommand, c.pauseCommand].map { ($0, Self.target($0)) }
        }
        let center = NotificationCenter.default
        // Headphones came or went, or a call ended: the engine stands still until it is started again.
        observers = [(.AVAudioEngineConfigurationChange, nil), (AVAudioSession.interruptionNotification, nil)].map { (name: Notification.Name, object: Any?) in
            center.addObserver(forName: name, object: object, queue: .main) { _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    TalkMode.shared.resume()
                }
            }
        }
    }

    private func startEngine() throws {
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        engine = AVAudioEngine()   // a new one knows the microphone that is there now
        let f = engine.inputNode.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw NSError(domain: "talk", code: 1, userInfo: [NSLocalizedDescriptionKey: L("No microphone found.", "Kein Mikrofon gefunden.")]) }
        tap.install(on: engine.inputNode)
        engine.prepare(); try engine.start()
        // Plays without end: this makes the button ours and keeps the app running in the background.
        silence = try AVAudioPlayer(data: TalkText.silence)
        silence?.numberOfLoops = -1; silence?.play()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: L("Talk to Claude", "Mit Claude sprechen"), MPNowPlayingInfoPropertyPlaybackRate: 1.0]
    }
    private func resume() {
        guard phase != .off, !engine.isRunning else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try startEngine(); problem = nil } catch { problem = error.localizedDescription }
    }

    private nonisolated static func target(_ c: MPRemoteCommand) -> Any {
        c.isEnabled = true
        return c.addTarget { _ in Task { @MainActor in TalkMode.shared.pressed() }; return .success }
    }
    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    private func say(_ text: String, in lang: String? = nil) {
        let u = AVSpeechUtterance(string: text)
        u.voice = TalkVoice.best(lang ?? language)
        voice.speak(u)
    }

    // MARK: talking

    func pressed() {
        // One press can arrive as two commands.
        guard Date().timeIntervalSince(lastPress) > 0.5 else { return }
        lastPress = Date()
        switch phase {
        case .ready, .sending:
            voice.stopSpeaking(at: .immediate); phase = .listening
            recording = Task { await record() }
        case .listening: stopAsked = true
        case .off, .connecting: break
        }
    }

    /// Ends with the button, after three seconds without a new word, or after ten when nothing is said.
    private func record() async {
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: language)), rec.isAvailable, engine.isRunning else {
            phase = .ready; say(t("I cannot listen right now.", "Ich kann gerade nicht zuhören.")); return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true; r.addsPunctuation = true; r.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        var heard = TalkText.Heard(), lastWord = Date(), over = false
        stopAsked = false
        let words = AsyncStream<String?> { c in
            let task = rec.recognitionTask(with: r) { result, error in
                if let s = result?.bestTranscription.formattedString, !s.isEmpty { c.yield(s) }
                if error != nil || result?.isFinal == true { c.yield(nil); c.finish() }
            }
            c.onTermination = { [task = UncheckedBox(task)] _ in task.value.cancel() }
        }
        let reader = Task { @MainActor in
            for await w in words {
                guard let w else { over = true; break }
                heard.take(w, pause: Date().timeIntervalSince(lastWord)); lastWord = Date()
            }
        }
        tap.use(r)
        AudioServicesPlaySystemSound(1113)   // the system's "begin recording"
        while !stopAsked, !over, !Task.isCancelled, Date().timeIntervalSince(lastWord) < (heard.text.isEmpty ? 10 : 3) { try? await Task.sleep(for: .milliseconds(200)) }
        tap.use(nil); r.endAudio()
        AudioServicesPlaySystemSound(1114)   // "end recording"
        try? await Task.sleep(for: .seconds(1))   // the last words come late
        reader.cancel()
        guard !Task.isCancelled, phase == .listening else { return }
        guard !heard.text.isEmpty else { phase = .ready; say(t("I heard nothing.", "Ich habe nichts gehört.")); return }
        send(heard.text)
    }

    private func send(_ text: String) {
        guard let key, let session else { return }
        said = text; n += 1
        let s = TalkSay(session: session, n: n, at: Int(Date().timeIntervalSince1970), text: String(text.prefix(2000)), lang: language)
        guard let d = try? s.envelope(key), PhoneLink.writeItem(TalkSay.prefix + UUID().uuidString.lowercased(), d, label: "Deploy Center: said on the iPhone") == errSecSuccess else {
            phase = .ready; say(t("That could not be sent.", "Das konnte nicht gesendet werden.")); return
        }
        phase = .sending
        say(t("Sent.", "Gesendet."))
    }
}

private struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

struct TalkView: View {
    @ObservedObject private var talk = TalkMode.shared
    @AppStorage(TalkMode.languageKey) private var language = L("en-US", "de-DE")
    @AppStorage(TalkMode.musicKey) private var music = false
    @AppStorage(TalkMode.micKey) private var headset = true

    private var status: String {
        switch talk.phase {
        case .off: return L("Off", "Aus")
        case .connecting: return L("Connecting to the Mac …", "Verbinde mit dem Mac …")
        case .ready: return L("Ready. Press the button and speak.", "Bereit. Taste drücken und sprechen.")
        case .listening: return L("Listening …", "Höre zu …")
        case .sending: return L("The Mac is thinking …", "Der Mac überlegt …")
        }
    }

    var body: some View {
        List {
            Section {
                Text(status).font(.headline)
                if talk.phase == .off {
                    Button(L("Start talking", "Sprechen starten")) { Task { await talk.start() } }
                } else {
                    if talk.phase != .connecting {
                        Button { talk.pressed() } label: { Label(talk.phase == .listening ? L("Send", "Senden") : L("Speak", "Sprechen"), systemImage: "mic.fill") }
                    }
                    Button(L("End", "Beenden"), role: .destructive) { talk.stop() }
                }
                if let p = talk.problem { Text(p).foregroundStyle(Color.errorText) }
            } footer: {
                Text(L("Start it, put the iPhone away: the play button of your headphones records, the chat on your Mac answers aloud, and updates about sessions and deploys are read out. Lasts up to 6 hours. The microphone stays open meanwhile, and only what you say after a press is used.",
                       "Starten, iPhone wegstecken: Die Play-Taste deiner Kopfhörer nimmt auf, der Chat auf deinem Mac antwortet laut, und Neues zu Sitzungen und Deploys wird vorgelesen. Hält bis zu 6 Stunden. Das Mikrofon bleibt solange offen; verwendet wird nur, was du nach einem Druck sagst."))
            }
            Section {
                Picker(L("I speak", "Ich spreche"), selection: $language) {
                    Text(verbatim: "English").tag("en-US")
                    Text(verbatim: "Deutsch").tag("de-DE")
                }
                Toggle(L("Microphone of the headphones", "Mikrofon der Kopfhörer"), isOn: $headset).disabled(talk.phase != .off)
                Toggle(L("Keep my music playing", "Meine Musik weiterspielen"), isOn: $music).disabled(talk.phase != .off)
            } footer: {
                Text(L("With music the play button stays with the music: speak with the button here or with the shortcut \"Talk to Claude\" (Siri, action button). Music sounds better with the iPhone's own microphone.",
                       "Mit Musik bleibt die Play-Taste bei der Musik: Sprich über die Taste hier oder den Kurzbefehl „Mit Claude sprechen“ (Siri, Aktionstaste). Musik klingt mit dem Mikrofon des iPhones besser."))
            }
            if let s = talk.said { Section(L("You said", "Du hast gesagt")) { Text(s) } }
            if !talk.lines.isEmpty {
                Section(L("Read out", "Vorgelesen")) { ForEach(talk.lines.reversed(), id: \.n) { Text($0.text) } }
            }
        }
        .navigationTitle(L("Talk", "Sprechen"))
    }
}

/// For Siri, the action button and Shortcuts: starts the session, or speaks when it is running.
struct TalkToClaudeIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Claude"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let t = TalkMode.shared
        if t.phase == .off { await t.start() } else { t.pressed() }
        return .result()
    }
}
