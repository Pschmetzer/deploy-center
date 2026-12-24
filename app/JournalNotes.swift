// Deploy Center — journal comments: ready-made starts ("Hotfix for ticket …") and the link in a comment.
// A comment stays free text (500 characters, Journal.setNote); a link in it is shown as a link.

import Foundation

enum JournalNotes {
    struct Template: Equatable { let en: String; let de: String }

    /// Starts a person completes; the cursor goes to the end, the text stays editable.
    static let templates: [Template] = [
        Template(en: "Hotfix for ticket ", de: "Hotfix für Ticket "),
        Template(en: "Customer approval from ", de: "Kundenfreigabe von "),
        Template(en: "Rollout of PR ", de: "Ausrollen von PR "),
        Template(en: "Planned release, ticket ", de: "Geplantes Release, Ticket "),
    ]

    /// The first http(s) address in a comment, without the punctuation around it; nil when there is none.
    /// Other schemes (javascript:, file:, x-apple…) are never turned into a link.
    static func firstLink(in text: String) -> URL? {
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            var s = String(word.drop { "([<\"'".contains($0) })
            let w = s.lowercased()
            guard w.hasPrefix("https://") || w.hasPrefix("http://") else { continue }
            while let l = s.last, ".,;:!?)]>\"'".contains(l) { s.removeLast() }
            if let u = URL(string: s), let host = u.host, !host.isEmpty { return u }
        }
        return nil
    }

    /// The template put in front of what is written already, once: a text that starts with it is left alone.
    static func apply(_ t: Template, to text: String, german: Bool) -> String {
        let start = german ? t.de : t.en
        return text.hasPrefix(start) ? text : start + text
    }
}
