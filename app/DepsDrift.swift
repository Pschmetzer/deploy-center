// Deploy Center — Dependency drift (`deploys deps-drift`, lib/x-deps-drift.sh): the npm packages the projects' repos
// use at different major versions. The palette copies it as Markdown and says how many packages drift.

import Foundation

enum DepsDrift {
    struct Report: Decodable, Equatable {
        struct Major: Decodable, Equatable { let major: String; let repos: [String] }
        struct Package: Decodable, Equatable { let package: String; let newest: String; let majors: [Major]; let behind: [String] }
        let packages: [Package]
        let drifting: Int
    }

    /// What `deploys deps-drift --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// The toast after copying. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return L("Dependency drift copied", "Abhängigkeits-Drift kopiert") }
        switch r.drifting {
        case 0: return L("No drift: shared packages are on one major version – copied", "Kein Drift: geteilte Pakete sind auf einer Hauptversion – kopiert")
        case 1: return L("1 package on several major versions (\(r.packages[0].package)) – copied",
                         "1 Paket auf mehreren Hauptversionen (\(r.packages[0].package)) – kopiert")
        default: return L("\(r.drifting) packages on several major versions, most: \(r.packages[0].package) – copied",
                          "\(r.drifting) Pakete auf mehreren Hauptversionen, am meisten: \(r.packages[0].package) – kopiert")
        }
    }

    /// Runs `deploys deps-drift --markdown` and `--json`, copies the Markdown, says the count.
    @MainActor static func copy(_ store: Store) async {
        let a = await Tool.answer(["deps-drift", "--markdown"], timeout: 180)
        guard let md = a.data, let text = String(data: md, encoding: .utf8), !text.isEmpty else {
            store.show(Store.Toast(text: Tool.failure(L("Could not read the dependencies. In the terminal: deploys deps-drift", "Die Abhängigkeiten ließen sich nicht lesen. Im Terminal: deploys deps-drift"), a.why), ok: false))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: line(parse(try? await Tool.run(["deps-drift", "--json"], timeout: 180))), ok: true))
    }
}
