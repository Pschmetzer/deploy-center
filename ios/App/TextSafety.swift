// Deploy Center for iPhone — Text from the hosts (project names, commit titles, branch names) shown as it reads: no
// bidirectional controls that turn "shop‮lper‬" around, no invisible characters that make two names look alike.
// The zero-width joiner stays (emoji sequences need it). Pure logic, tested in ios/Tests.

import Foundation

enum TextSafety {
    /// U+200B–200F (zero width space, joiners' neighbours, marks), U+202A–202E (embeddings, overrides), U+2066–2069
    /// (isolates), U+FEFF (byte order mark), U+061C (Arabic letter mark), U+2060–2064 (word joiner, invisible operators).
    static func isHidden(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x200B, 0x200C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0x061C, 0x2060...0x2064: return true
        default: return false
        }
    }

    /// <s> without hidden characters (and without control characters other than tab).
    static func clean(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: { isHidden($0) || isControl($0) }) else { return s }
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s.unicodeScalars.filter { !isHidden($0) && !isControl($0) })
        return String(out)
    }

    /// Whether <s> had something to hide: worth a note ("this name held invisible characters").
    static func hadTricks(_ s: String) -> Bool { s.unicodeScalars.contains { isHidden($0) || isControl($0) } }

    private static func isControl(_ u: Unicode.Scalar) -> Bool { (u.value < 0x20 && u.value != 0x09 && u.value != 0x0A) || (0x7F...0x9F).contains(u.value) }
}
