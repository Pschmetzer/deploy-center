// Companion check (CompanionSync.swift, `deploys companion-sync`): reading the list and the headline.
import Foundation

func suite_companion_sync() {
    let json = #"[{"repo":"acme/app","number":4,"title":"Nothing","url":"u","state":"OPEN"}]"#
    let l = CompanionSync.parse(Data(json.utf8)) ?? []
    expect("companion: one read", l.map(\.id), ["acme/app#4"])
    expect("companion: headline", CompanionSync.summary(2), L("2 pull requests have no companion.", "2 Pull Requests haben kein Gegenstück."))
    expect("companion: none", CompanionSync.summary(0), L("Every pull request has its companion or a section for it.", "Jeder Pull Request hat sein Gegenstück oder einen Abschnitt dafür."))
    expect("companion: text answer is nil", CompanionSync.parse(Data("companion-sync: nothing configured".utf8)) == nil, true)
}
