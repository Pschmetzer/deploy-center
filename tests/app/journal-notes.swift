// App tests: comment templates and the link in a comment. Called from tests/app/main.swift.

import Foundation

@MainActor func suite_journal_notes() {
    expect("note link: an https address", JournalNotes.firstLink(in: "Hotfix for ticket https://example.com/t/12.")?.absoluteString, "https://example.com/t/12")
    expect("note link: trailing punctuation left out", JournalNotes.firstLink(in: "see (http://example.com/pr/3),")?.absoluteString, "http://example.com/pr/3")
    expect("note link: none in plain text", JournalNotes.firstLink(in: "Hotfix for ticket 12") == nil, true)
    expect("note link: other schemes never", JournalNotes.firstLink(in: "javascript:alert(1) file:///etc/passwd") == nil, true)
    expect("note link: no host, no link", JournalNotes.firstLink(in: "https://") == nil, true)
    let t = JournalNotes.templates[0]
    expect("note template: put in front", JournalNotes.apply(t, to: "PROJ-1", german: false), "Hotfix for ticket PROJ-1")
    expect("note template: only once", JournalNotes.apply(t, to: "Hotfix for ticket PROJ-1", german: false), "Hotfix for ticket PROJ-1")
    expect("note template: German", JournalNotes.apply(t, to: "", german: true), "Hotfix für Ticket ")
}
