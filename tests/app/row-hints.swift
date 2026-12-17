// Row hints: the Live text (RowHints.swift).
import Foundation

func suite_row_hints() {
    expect("row: live without time", RowHints.liveText(since: nil), "Live")
    expect("row: live with time", RowHints.liveText(since: Date()).hasPrefix(L("Live since ", "Live seit ")), true)
}
