// Deploy Center — Check words for the QR code that hands the keys from the Mac to the iPhone: four words from the
// SHA-256 of the code's text, shown on the Mac next to the code and on the iPhone after the scan. Equal words: the phone
// read the code the Mac shows, not one someone held in front of it. The words read the same in English and German, so a
// Mac in one language and an iPhone in the other show the same. Both sides hash with SHA-256 (CryptoKit on the Mac,
// ios/App/SHA256.swift on the phone) and hand the digest in here.

import Foundation

enum CheckWords {
    /// 64 words: six bits each, four words are 24 bits — enough to see a swapped code, not a secret.
    static let list = [
        "alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliett", "kilo", "lima",
        "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango", "uniform", "victor", "whiskey", "xray",
        "yankee", "zulu", "radio", "piano", "banana", "taxi", "pizza", "robot", "sofa", "tiger", "zebra", "lotus",
        "panda", "koala", "cobra", "kiwi", "mango", "motor", "opera", "salsa", "sushi", "yoga", "jazz", "disco",
        "laser", "sonar", "radar", "polka", "atlas", "fjord", "kayak", "lasso", "orbit", "pilot", "rodeo", "safari",
        "tempo", "vanilla", "wolf", "yeti",
    ]

    /// The first three bytes of <digest> as four words.
    static func words(digest: [UInt8]) -> [String] {
        guard digest.count >= 3 else { return [] }
        let bits = (UInt32(digest[0]) << 16) | (UInt32(digest[1]) << 8) | UInt32(digest[2])
        return (0..<4).map { i in list[Int((bits >> UInt32(18 - 6 * i)) & 0x3F)] }
    }

    static func text(digest: [UInt8]) -> String { words(digest: digest).joined(separator: " · ") }
}
