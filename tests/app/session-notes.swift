// Which session notes are taken back from the Notification Center (SessionControl.swift, noteIds / staleNoteIds).
import Foundation

func suite_session_notes() {
    let asks = controlSession20("a", extra: #","asking":{"kind":"permission","since":1}"#)
    let waits = controlSession20("b", state: "waiting")
    let works = controlSession20("c")
    let now = SessionControlText.noteIds([asks, waits, works])
    expect("session notes: asking and waiting hold", now.sorted(), ["control-asking-a", "control-wait-b"])
    let delivered = ["control-asking-a", "control-wait-b", "control-asking-c", "control-stuck-c:runs for # min", "control-wait-gone", "control-ended-gone", "control-test", "live-batch"]
    expect("session notes: only answered ones go", SessionControlText.staleNoteIds(delivered, current: now),
           ["control-asking-c", "control-stuck-c:runs for # min", "control-wait-gone"])
    expect("session notes: an ended session holds none", SessionControlText.noteIds([controlSession20("d", state: "ended")]), Set<String>())
}
