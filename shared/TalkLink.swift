// Deploy Center — talking through headphones (docs/REMOTE.md, "Talk"): the pure parts the Mac and the iPhone share and the
// tests check: the words that were heard and are read out, what the phone sends while it talks, and what the Mac answers.
// Sound and microphone are in app/HeadphoneTalk.swift and ios/App/TalkMode.swift.

import AVFoundation
import CryptoKit
import Foundation
import NaturalLanguage

public enum TalkText {
    /// On-device recognition starts over after a pause and then reports only the new words: the earlier ones are kept.
    public struct Heard: Equatable, Sendable {
        private var kept = "", current = ""
        public init() {}
        public var text: String { [kept, current].filter { !$0.isEmpty }.joined(separator: " ") }

        public mutating func take(_ new: String, pause: TimeInterval) {
            let old = words(current), now = words(new)
            if !kept.isEmpty, now.starts(with: words(kept)) { kept = "" }   // the whole text came after all
            else if now.count * 2 < old.count || (pause > 1.2 && !old.isEmpty && old.first != now.first) { kept = text }
            current = new
        }
    }

    public static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Markdown and addresses are for the eye; a long text ends after a whole sentence or word.
    public static func plain(_ s: String, limit: Int = 700) -> String {
        var t = s
        for (a, b) in [("\\[([^\\]]+)\\]\\([^)]*\\)", "$1"), ("https?://\\S+", ""), ("(?m)^\\s*([-*•#>]+|\\d+\\.)\\s+", ""), ("[*`_|]+", " "), ("[ \\t]+", " ")] {
            t = t.replacingOccurrences(of: a, with: b, options: .regularExpression)
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > limit else { return t }
        let cut = t.prefix(limit)
        if let end = cut.lastIndex(where: { ".!?\n".contains($0) }) { return String(cut[...end]) }
        return String(cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)])
    }

    /// One second of silence as a WAV file (8000 samples, 16 bit, one channel): who plays it gets the headphone button.
    public static let silence: Data = {
        func le(_ v: UInt32, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
        var d = Data("RIFF".utf8); d += le(16036, 4); d += Data("WAVEfmt ".utf8)
        d += le(16, 4); d += le(1, 2); d += le(1, 2); d += le(8000, 4); d += le(16000, 4); d += le(2, 2); d += le(16, 2)
        d += Data("data".utf8); d += le(16000, 4)
        return d + Data(count: 16000)
    }()
}

public enum TalkVoice {
    /// English or German, by the words: a German title read by an English voice cannot be understood. Too short to tell: `other`.
    public static func language(of text: String, otherwise other: String) -> String {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.english, .german]
        r.processString(text)
        guard TalkText.words(text).count > 1, let (l, sure) = r.languageHypotheses(withMaximum: 1).first, sure > 0.7 else { return other }
        return l == .german ? "de-DE" : "en-US"
    }

    /// The most natural installed voice (premium, enhanced, then the built-in one). `AVSpeechSynthesisVoice(language:)` stays
    /// with the built-in one even when a better one was downloaded.
    public static func best(_ language: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && $0.quality != .default }
            .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }
}

/// One thing said on the phone. `talk.open` (signed with the paired key, after Face ID) told the Mac the public half of a key
/// that lives in the phone's memory for this one session, because the paired key cannot be used while the phone is locked.
public struct TalkSay: Codable, Equatable, Sendable {
    public static let prefix = "say."
    public static let maxAge = 300, maxHours = 6
    public var session: String, n: Int, at: Int, text: String, lang: String
    public init(session: String, n: Int, at: Int, text: String, lang: String) {
        self.session = session; self.n = n; self.at = at; self.text = text; self.lang = lang
    }

    /// {"c": the text that is signed, "s": the DER signature in base64}, as for a command.
    public func envelope(_ key: P256.Signing.PrivateKey) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        let c = try e.encode(self)
        return try e.encode(["c": String(decoding: c, as: UTF8.self), "s": key.signature(for: c).derRepresentation.base64EncodedString()])
    }

    /// What was said, when it is of this session, signed with its key, new, and not old.
    public static func open(_ d: Data, session: String, key: P256.Signing.PublicKey, after n: Int, now: Int) -> TalkSay? {
        guard d.count < 16_000, let e = try? JSONDecoder().decode([String: String].self, from: d), let c = e["c"], let s = e["s"],
              RemoteKey.verify(message: Data(c.utf8), signatureBase64: s, key: key),
              let say = try? JSONDecoder().decode(TalkSay.self, from: Data(c.utf8)),
              say.session == session, say.n > n, abs(now - say.at) <= maxAge, !say.text.isEmpty, say.text.count <= 2000 else { return nil }
        return say
    }

    /// The public key as `talk.open` carries it: 65 bytes (X9.63) in base64.
    public static func text(_ k: P256.Signing.PublicKey) -> String { k.x963Representation.base64EncodedString() }
    public static func key(_ text: String) -> P256.Signing.PublicKey? {
        Data(base64Encoded: text).flatMap { try? P256.Signing.PublicKey(x963Representation: $0) }
    }
}

/// What the phone reads out: one item the Mac writes anew each time, so nothing piles up in the keychain.
public struct TalkFeed: Codable, Equatable, Sendable {
    public static let item = "talk.feed"
    public struct Line: Codable, Equatable, Sendable {
        public var n: Int, at: Int, text: String, lang: String
        /// True for the answer to what was said, false for an update.
        public var answer: Bool
    }
    public var session: String
    public var lines: [Line] = []
    public init(session: String) { self.session = session }

    public mutating func add(_ text: String, lang: String, answer: Bool, now: Int) {
        lines.append(Line(n: (lines.last?.n ?? 0) + 1, at: now, text: text, lang: lang, answer: answer))
        lines = Array(lines.suffix(20))
    }
    public func new(after n: Int) -> [Line] { lines.filter { $0.n > n } }
}
