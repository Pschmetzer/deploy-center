// "I'm leaving" (Leaving.swift): the note.
import Foundation

func suite_leaving() {
    let none = Leaving.note(questions: [], waiting: [], stuck: [], left: [])
    expect("leaving: nothing waits", none.contains(L("Open questions: none", "Offene Fragen: keine")), true)
    let note = Leaving.note(questions: nil, waiting: [Leaving.Waiting(folder: "/tmp/shop", kind: "permission", waitingMin: 4)],
                            stuck: (1...8).map { "s\($0)" }, left: [])
    expect("leaving: unread is said, not called empty", note.contains(L("Open questions: could not be read", "Offene Fragen: nicht lesbar")), true)
    expect("leaving: the folder's name, not its path", note.contains("- shop (4 min)") && !note.contains("/tmp/"), true)
    expect("leaving: long parts are cut", note.contains(L("- and 2 more", "- und 2 weitere")) && !note.contains("- s7"), true)
}
