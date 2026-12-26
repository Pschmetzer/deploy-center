// Deploy Center — "Something wrong?" in a row's menu after a deploy: roll back or fix forward, by the fixed rules of
// `deploys way-back`, with the reasons, the time since the deploy and the button to act. Opening it starts nothing:
// the rollback still asks its own question, and a Claude session starts only on its button.

import SwiftUI

enum SomethingWrong {
    /// How long after a deploy the menu offers it.
    static let window: TimeInterval = 24 * 3600

    @MainActor static func offered(_ i: Item, observer: Bool, now: Date = Date()) -> Bool {
        guard !observer, !i.state.isActive, let at = i.lastAt else { return false }
        return now.timeIntervalSince(at) < window
    }

    struct Fact: Decodable, Equatable {
        let code: String
        var n: Int? = nil
    }
    struct Answer: Decodable, Equatable {
        let suggestion: String
        let facts: [Fact]?
    }

    static func answer(_ data: Data) -> Answer? { try? JSONDecoder().decode(Answer.self, from: data) }

    static func title(_ suggestion: String) -> String {
        switch suggestion {
        case "rollback": return L("Go back first, then fix", "Erst zurückrollen, dann nachbessern")
        case "fix": return L("Fix forward", "Nachbessern")
        default: return L("Look first", "Erst nachsehen")
        }
    }

    /// One fact of `way-back` as a sentence; nil for a code this app does not know.
    static func reason(_ f: Fact) -> String? {
        let n = f.n ?? 0
        switch f.code {
        case "build-failed": return L("The newest build failed, so the version before it is still live: there is nothing to go back from.",
                                      "Der neueste Build ist fehlgeschlagen, die Version davor ist noch live: Es gibt nichts zurückzurollen.")
        case "no-earlier": return L("The history has no earlier deploy with a commit to go back to.",
                                    "Der Verlauf kennt keinen früheren Deploy mit Commit, auf den es zurückgehen kann.")
        case "files-unread": return L("The files of this deploy could not be read: look for database migrations first.",
                                      "Die Dateien dieses Deploys waren nicht lesbar: erst nach Datenbank-Migrationen sehen.")
        case "migrations": return L("Database migrations went live (files: \(n)): the old code would run against the new database.",
                                    "Datenbank-Migrationen sind live gegangen (Dateien: \(n)): Der alte Code liefe gegen die neue Datenbank.")
        case "no-migration": return L("No migration in this deploy, so the version before it still fits the database.",
                                      "Keine Migration in diesem Deploy, die Version davor passt noch zur Datenbank.")
        case "small": return L("The change is small (1 commit, files: \(n)): a fix can follow quickly.",
                               "Die Änderung ist klein (1 Commit, Dateien: \(n)): Ein Fix kann schnell folgen.")
        case "long-live": return L("It has been live for \(n) h: people may have used what is new, look at that first.",
                                   "Es ist seit \(n) Std. live: Vielleicht wurde das Neue schon benutzt, das zuerst ansehen.")
        case "lockfiles": return L("Dependencies changed too, so the cause may not be in your own code.",
                                   "Auch Abhängigkeiten haben sich geändert, die Ursache muss nicht im eigenen Code liegen.")
        default: return nil
        }
    }

    /// "Deployed 3 h ago. This entry stays for 21 more hours."
    static func windowLine(since at: Date, now: Date = Date()) -> String {
        let age = max(0, now.timeIntervalSince(at))
        let ago = age < 3600 ? L("\(Int(age / 60)) min", "\(Int(age / 60)) Min.") : L("\(Int(age / 3600)) h", "\(Int(age / 3600)) Std.")
        let left = max(1, Int((window - age) / 3600))
        return L("Deployed \(ago) ago. This menu entry stays for about \(left) more h; after that, roll back under More.",
                 "Vor \(ago) deployt. Dieser Menüpunkt bleibt noch etwa \(left) Std.; danach unter Mehr zurückrollen.")
    }
}

struct SomethingWrongSheet: View {
    @ObservedObject var store: Store
    let item: Item
    /// Opens the window's own "Roll back production?" question.
    let rollBack: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var answer: SomethingWrong.Answer?
    @State private var failure: String?

    // Written out: the private state above would make the memberwise one private to this file.
    init(store: Store, item: Item, rollBack: @escaping (Item) -> Void) {
        self.store = store
        self.item = item
        self.rollBack = rollBack
    }

    private var canRollBack: Bool {
        item.deployable && !item.state.isActive && !store.observer && (store.provider(item.platform)?.caps.rollback ?? true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Something wrong with \(Demo.mask(item.name))?", "Stimmt was nicht bei \(Demo.mask(item.name))?")).font(.headline)
            if let a = answer {
                Text(SomethingWrong.title(a.suggestion)).font(.title3.bold())
                ForEach((a.facts ?? []).compactMap(SomethingWrong.reason), id: \.self) { Text("• " + $0) }
            } else if let f = failure {
                Text(L("No suggestion: \(f)", "Keine Empfehlung: \(f)"))
            } else {
                ProgressView(L("Looking at the last deploy …", "Der letzte Deploy wird angesehen …")).controlSize(.small)
            }
            if let at = item.lastAt { Text(SomethingWrong.windowLine(since: at)).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(L("Close", "Schließen"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if store.canFixWithClaude(item) {
                    Button(L("Fix with Claude", "Mit Claude beheben")) { dismiss(); Task { await store.fixWithClaude(item) } }
                        .disabled(store.autofixBusy(item))
                } else if item.repo != nil {
                    Button(L("Find bugs with Claude", "Mit Claude nach Bugs suchen")) { dismiss(); Task { await store.scanForBugs(item) } }
                        .disabled(!store.canScan(item))
                }
                if canRollBack {
                    Button(L("Roll back production …", "Live zurückrollen …")) {
                        dismiss()
                        // The question opens once this sheet is gone.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rollBack(item) }
                    }
                }
            }
            .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 460, alignment: .leading)
        .task {
            do {
                let data = try await Tool.run(["way-back", "\(item.platform.cli):\(item.name)", "--json"], timeout: 60)
                if let a = SomethingWrong.answer(data) { answer = a }
                else { failure = L("the answer could not be read.", "die Antwort war nicht lesbar.") }
            } catch {
                failure = Tool.shorten(error.localizedDescription)
            }
        }
    }
}
