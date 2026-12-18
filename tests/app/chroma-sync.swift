// Companion check (ChromaSync.swift, `deploys chroma-sync`): reading the list and the headline.
import Foundation

func suite_chroma_sync() {
    let json = #"[{"repo":"acme/app","number":4,"title":"Nothing","url":"u","state":"OPEN"}]"#
    let l = ChromaSync.parse(Data(json.utf8)) ?? []
    expect("chroma: one read", l.map(\.id), ["acme/app#4"])
    expect("chroma: headline", ChromaSync.summary(2), L("2 pull requests have no companion.", "2 Pull Requests haben kein Gegenstück."))
    expect("chroma: none", ChromaSync.summary(0), L("Every pull request has its companion or a section for it.", "Jeder Pull Request hat sein Gegenstück oder einen Abschnitt dafür."))
    expect("chroma: text answer is nil", ChromaSync.parse(Data("chroma-sync: nothing configured".utf8)) == nil, true)
}
