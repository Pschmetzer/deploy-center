// Deploy Center for iPhone — Limits and age of the keys, from what the app has read so far. Reads nothing new.

import SwiftUI

struct KeyHealthView: View {
    @ObservedObject var store: PhoneStore
    private let hosts = [("GitHub", "api.github.com"), ("Vercel", "api.vercel.com"), ("Render", "api.render.com")]

    var body: some View {
        List {
            Section(L("API calls left", "Übrige API-Aufrufe")) {
                ForEach(hosts, id: \.1) { h in
                    let name: String = h.0
                    if let l = KeyHealth.limit(host: h.1) {
                        LabeledContent(name) {
                            let t = L("\(l.remaining) of \(l.limit) left", "\(l.remaining) von \(l.limit) übrig")
                            Text(t).foregroundStyle(KeyHealth.low(l) ? Color.warningText : Color.secondary)
                        }
                    } else { LabeledContent(LocalizedStringKey(name), value: L("no answer read yet", "noch keine Antwort gelesen")) }
                }
            }
            Section {
                ForEach(PhoneStore.TokenKey.allCases.filter { $0 != .vercelTeam }, id: \.rawValue) { k in
                    if store.ownToken(k) != nil {
                        LabeledContent(k == .github ? "GitHub" : k.rawValue.capitalized) {
                            let d = KeyHealth.ageDays(savedAt: KeyHealth.savedAt(k.rawValue))
                            Text(d.map { (n: Int) -> String in n < 1 ? L("saved today", "heute gespeichert") : n == 1 ? L("saved yesterday", "gestern gespeichert") : L("saved \(n) days ago", "vor \(n) Tagen gespeichert") } ?? L("saved before this was tracked", "gespeichert, bevor das Alter gemerkt wurde"))
                                .foregroundStyle((d ?? 0) >= KeyHealth.rotateAfterDays ? Color.warningText : .secondary)
                        }
                    }
                }
                if let e = KeyHealth.expires(host: "api.github.com") {
                    switch KeyHealth.expiry(of: e) {
                    case .over: Label(L("The GitHub token has expired.", "Das GitHub-Token ist abgelaufen."), systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText)
                    case .soon(let d): Label(L("The GitHub token ends in ", "Das GitHub-Token endet in ") + plural(d, ("day.", "Tag."), ("days.", "Tagen.")), systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText)
                    case .ok(let d): LabeledContent(L("GitHub token ends", "GitHub-Token endet"), value: "in " + plural(d, ("day", "Tag"), ("days", "Tagen")))
                    }
                }
            } header: { Text(L("Keys", "Schlüssel")) } footer: { Text(L("A key older than \(KeyHealth.rotateAfterDays) days is worth replacing.", "Einen Schlüssel, der älter als \(KeyHealth.rotateAfterDays) Tage ist, erneuerst du besser.")) }
        }
        .navigationTitle(L("Limits and keys", "Limits und Schlüssel"))
    }
}
