// Deploy Center — Which voice the Mac speaks with and how fast. With VoiceOver on, VoiceOver's own
// settings count and these are not used.

import AVFoundation
import SwiftUI

enum SpeechPrefs {
    static let voiceKey = "speechVoice", rateKey = "speechRate"

    /// The system's rate for "not set"; anything else stays inside what the synthesizer takes. Pure.
    static func rate(_ stored: Double) -> Float {
        guard stored > 0 else { return AVSpeechUtteranceDefaultSpeechRate }
        return min(max(Float(stored), AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    /// The picked voice when it is still installed and speaks this language, else the most natural one installed for it.
    static func voice(language: String, _ d: UserDefaults = .standard) -> AVSpeechSynthesisVoice? {
        if let id = d.string(forKey: voiceKey), let v = AVSpeechSynthesisVoice(identifier: id), v.language.hasPrefix(language.prefix(2)) { return v }
        return TalkVoice.best(language) ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }
}

struct SpeechSettings: View {
    @AppStorage(SpeechPrefs.voiceKey) private var voice = ""
    @AppStorage(SpeechPrefs.rateKey) private var rate = 0.0
    /// Asked once: listing the voices is not free.
    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        Picker(L("Voice", "Stimme"), selection: $voice) {
            Text(L("System voice", "Systemstimme")).tag("")
            ForEach(voices, id: \.identifier) { v in
                Text(v.quality == .default ? v.name : v.name + " (" + (v.quality == .premium ? L("premium", "Premium") : L("enhanced", "erweitert")) + ")")
                    .tag(v.identifier)
            }
        }
        .task {
            let lang = isGerman ? "de" : "en"
            voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }
                .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
        }
        Slider(value: Binding(get: { Double(SpeechPrefs.rate(rate)) }, set: { rate = $0 }),
               in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)) {
            Text(L("Speed", "Tempo"))
        }
        Button(L("Try the voice", "Stimme testen")) { Speech.say(L("The deploy of shop is live.", "Der Deploy von shop ist live.")) }
            .buttonStyle(.link)
        Text(L("Esc stops the Mac's voice.", "Esc stoppt die Stimme des Macs.")).font(.caption).foregroundStyle(.secondary)
    }
}
