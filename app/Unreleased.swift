// Deploy Center — Unreleased (`deploys unreleased`, lib/x-unreleased.sh): the commits on each repo's default branch
// since its last release or tag. The palette copies it as Markdown; nothing is tagged from here.

import Foundation

enum Unreleased {
    struct Report: Decodable, Equatable {
        struct Release: Decodable, Equatable { let tag: String }
        struct Repo: Decodable, Equatable { let repo: String; let ahead: Int?; let release: Release? }
        let repos: [Repo]
        let unreleased: Int
    }

    /// What `deploys unreleased --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// The toast after copying. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return L("Unreleased commits copied", "Unveröffentlichte Commits kopiert") }
        guard let top = r.repos.first(where: { $0.release != nil && ($0.ahead ?? 0) > 0 }), let n = top.ahead, let tag = top.release?.tag else {
            return L("Every repo is at its last release – copied", "Jedes Repo steht auf seinem letzten Release – kopiert")
        }
        let name = Demo.mask(top.repo)
        return L("\(r.unreleased) repos with unreleased commits, most: \(name) (\(n) since \(tag)) – copied",
                 "\(r.unreleased) Repos mit unveröffentlichten Commits, die meisten: \(name) (\(n) seit \(tag)) – kopiert")
    }

    /// Says at once that it is reading, runs `deploys unreleased --markdown` once (each run asks GitHub for every repo) and copies it.
    @MainActor static func copy(_ store: Store) async {
        store.show(Store.Toast(text: L("Reading releases …", "Lese Releases …"), ok: true))
        let a = await Tool.answer(["unreleased", "--markdown"], timeout: 240)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the releases. In the terminal: deploys unreleased", "Die Releases ließen sich nicht lesen. Im Terminal: deploys unreleased"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: line(nil), ok: true))
    }
}
