// Deploy Center — spoken words: the summary on request (FEA-127, Deploy menu) and, opt-in, the
// end of a deploy (FEA-065). With VoiceOver on, VoiceOver says it; otherwise the Mac's voice.

import AppKit
import AVFoundation
import SwiftUI

/// What waits to be spoken. A failure (`high`) goes before a summary (`normal`), which goes before a
/// result line (`low`); equal priority keeps its order. At most `limit` wait; a full queue drops its
/// lowest and oldest first, and a text already waiting is not queued twice. Pure.
struct SpeechQueue: Equatable {
    enum Priority: Int, Comparable { case low = 0, normal = 1, high = 2
        static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue } }
    struct Item: Equatable { let text: String; let priority: Priority }
    private(set) var items: [Item] = []
    var limit = 4

    mutating func push(_ text: String, _ p: Priority) {
        guard !items.contains(where: { $0.text == text }) else { return }
        // Behind everything of its own priority or higher.
        let at = items.lastIndex(where: { $0.priority >= p }).map { $0 + 1 } ?? 0
        items.insert(Item(text: text, priority: p), at: at)
        while items.count > limit {
            // The lowest priority goes, the newest of those (the oldest has waited longest).
            let low = items.map(\.priority).min() ?? .low
            if let i = items.lastIndex(where: { $0.priority == low }) { items.remove(at: i) }
        }
    }
    mutating func pop() -> Item? { items.isEmpty ? nil : items.removeFirst() }
    /// Whether speaking `p` should cut off what is being said now (`current`): only a failure cuts a lower line.
    static func interrupts(_ p: Priority, current: Priority) -> Bool { p == .high && current < .high }
}

/// Who speaks: the Mac, or a stand-in in the tests.
@MainActor protocol Voice: AnyObject {
    var voiceOver: Bool { get }
    var speaking: Bool { get }
    func announce(_ text: AttributedString)
    /// Calls `Speech.next()` once it has ended or was cut off.
    func speak(_ text: String, language: String)
    func cutOff()
}

@MainActor final class MacVoice: NSObject, Voice, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    var voiceOver: Bool { NSWorkspace.shared.isVoiceOverEnabled }
    var speaking: Bool { synth.isSpeaking }
    func announce(_ text: AttributedString) { AccessibilityNotification.Announcement(text).post() }
    func speak(_ text: String, language: String) {
        synth.delegate = self
        let u = AVSpeechUtterance(string: text)
        u.voice = SpeechPrefs.voice(language: language)
        u.rate = SpeechPrefs.rate(UserDefaults.standard.double(forKey: SpeechPrefs.rateKey))
        stopOnEscape()
        synth.speak(u)
    }
    func cutOff() { synth.stopSpeaking(at: .immediate) }

    private var escape: Any?
    /// While the Mac speaks, Esc in one of the app's windows ends it; the key still does what it did.
    private func stopOnEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { MainActor.assumeIsolated { Speech.stop() } }
            return event
        }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in Speech.next() } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in Speech.next() } }
}

@MainActor
enum Speech {
    static let resultsKey = "speakResults"
    static var voice: any Voice = MacVoice()

    private static var queue = SpeechQueue()
    private static var current: SpeechQueue.Priority?

    /// `priority`: a failure is `.high` and cuts off a lower line; the rest waits its turn (never more than a few lines).
    static func say(_ text: String, priority: SpeechQueue.Priority = .normal) {
        if voice.voiceOver {
            // High priority: a long summary is not cut off by the next announcement (IDEEN-11 200).
            var a = AttributedString(text)
            a.accessibilitySpeechAnnouncementPriority = priority == .low ? .low : .high
            voice.announce(a)
            return
        }
        queue.push(text, priority)
        if let c = current, voice.speaking {
            // Said now: only a failure over a lower line cuts in; it then speaks first (`next` skips the cancelled one).
            if SpeechQueue.interrupts(priority, current: c) { voice.cutOff() }
            return
        }
        next()
    }

    /// Silence now: nothing that waited is said afterwards.
    static func stop() {
        queue = SpeechQueue()
        if voice.speaking { voice.cutOff() }
    }

    static func next() {
        guard !voice.speaking, let item = queue.pop() else { if !voice.speaking { current = nil }; return }
        current = item.priority
        voice.speak(item.text, language: isGerman ? "de-DE" : "en-US")
    }

    /// "3 projects wait, 1 failed, 2 running" – only the parts that are not zero.
    nonisolated static func summary(waiting: Int, failed: Int, running: Int, doubt: String? = nil) -> String {
        var parts: [String] = []
        if waiting > 0 { parts.append(waiting == 1 ? L("1 project waits", "1 Projekt wartet") : L("\(waiting) projects wait", "\(waiting) Projekte warten")) }
        if failed > 0 { parts.append(L("\(failed) failed", "\(failed) fehlgeschlagen")) }
        if running > 0 { parts.append(running == 1 ? L("1 running", "1 läuft") : L("\(running) running", "\(running) laufen")) }
        return parts.isEmpty ? doubt.map { $0 + "." } ?? L("Nothing waits, nothing failed.", "Nichts wartet, nichts ist fehlgeschlagen.") : parts.joined(separator: ", ") + "."
    }
}
