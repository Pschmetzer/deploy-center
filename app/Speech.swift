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

@MainActor
enum Speech {
    static let resultsKey = "speakResults"
    private static let synth = AVSpeechSynthesizer()

    private static var queue = SpeechQueue()
    private static var current: SpeechQueue.Priority?
    private final class Finisher: NSObject, AVSpeechSynthesizerDelegate {
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in Speech.next() } }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in Speech.next() } }
    }
    private static let finisher: Finisher = { let f = Finisher(); synth.delegate = f; return f }()

    /// `priority`: a failure is `.high` and cuts off a lower line; the rest waits its turn (never more than a few lines).
    static func say(_ text: String, priority: SpeechQueue.Priority = .normal) {
        if NSWorkspace.shared.isVoiceOverEnabled {
            // High priority: a long summary is not cut off by the next announcement (IDEEN-11 200).
            var a = AttributedString(text)
            a.accessibilitySpeechAnnouncementPriority = priority == .low ? .low : .high
            AccessibilityNotification.Announcement(a).post()
            return
        }
        _ = finisher
        queue.push(text, priority)
        if let c = current, synth.isSpeaking {
            // Said now: only a failure over a lower line cuts in; it then speaks first (`next` skips the cancelled one).
            if SpeechQueue.interrupts(priority, current: c) { synth.stopSpeaking(at: .immediate) }
            return
        }
        next()
    }

    private static func next() {
        guard !synth.isSpeaking, let item = queue.pop() else { if !synth.isSpeaking { current = nil }; return }
        let u = AVSpeechUtterance(string: item.text)
        u.voice = AVSpeechSynthesisVoice(language: isGerman ? "de-DE" : "en-US") ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        current = item.priority
        synth.speak(u)
    }

    /// "3 projects wait, 1 failed, 2 running" – only the parts that are not zero.
    nonisolated static func summary(waiting: Int, failed: Int, running: Int, caveat: String? = nil) -> String {
        var parts: [String] = []
        if waiting > 0 { parts.append(waiting == 1 ? L("1 project waits", "1 Projekt wartet") : L("\(waiting) projects wait", "\(waiting) Projekte warten")) }
        if failed > 0 { parts.append(L("\(failed) failed", "\(failed) fehlgeschlagen")) }
        if running > 0 { parts.append(running == 1 ? L("1 running", "1 läuft") : L("\(running) running", "\(running) laufen")) }
        return parts.isEmpty ? caveat.map { $0 + "." } ?? L("Nothing waits, nothing failed.", "Nichts wartet, nichts ist fehlgeschlagen.") : parts.joined(separator: ", ") + "."
    }
}
