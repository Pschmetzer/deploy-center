// Deploy Center — Page weight (`deploys page-weight`, lib/x-page-weight.sh): how many bytes each production home page
// ships (HTML, JS, CSS) and how much it grew since the last measurement. The palette measures and says the biggest
// change; each run is kept in page-weight.json by the CLI.

import Foundation

enum PageWeight {
    struct Report: Decodable, Equatable {
        struct Site: Decodable, Equatable {
            let project: String
            let total: Int
            let js: Int
            let sincePrevious: Int?
            /// Why the site could not be measured properly ("answers 500"): its bytes are no figure then.
            var problem: String? = nil
        }
        let sites: [Site]
    }

    /// What `deploys page-weight --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// "208 KB", "1.4 MB". Pure.
    static func size(_ bytes: Int) -> String {
        let b = Double(abs(bytes))
        if b >= 1_048_576 { return String(format: "%.1f MB", b / 1_048_576) }
        return "\(Int((b / 1024).rounded())) KB"
    }

    /// True while a run is going: a second one would only repeat the wait. Main actor only.
    @MainActor private static var running = false

    /// Only a run that measured a page properly counts as done. Pure.
    static func measured(_ r: Report?) -> Bool { r?.sites.contains { $0.total > 0 && $0.problem == nil } ?? false }

    /// The script's reason in the app's language; one it does not know as it is. Pure.
    static func reason(_ problem: String) -> String {
        if problem == "no answer" { return L("no answer", "keine Antwort") }
        if problem.hasPrefix("answers ") { return L(problem, "antwortet " + String(problem.dropFirst(8))) }
        if let n = problem.split(separator: " ").first.flatMap({ Int($0) }), problem.hasSuffix("did not load") {
            return L(problem, n == 1 ? "1 Datei lud nicht" : "\(n) Dateien luden nicht")
        }
        return problem
    }

    /// " Not measured properly: shop (answers 500)."; empty when every site was. Pure.
    static func problems(_ r: Report) -> String {
        let bad = r.sites.filter { $0.problem != nil }
        guard !bad.isEmpty else { return "" }
        let list = bad.prefix(3).map { "\(Demo.mask($0.project)) (\(reason($0.problem ?? "")))" }.joined(separator: ", ")
            + (bad.count > 3 ? " …" : "")
        return L("Not measured properly: \(list)", "Nicht richtig gemessen: \(list)")
    }

    /// The toast after measuring: the biggest growth since the last run, else the heaviest page. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return figures(nil) }
        let bad = problems(r)
        if bad.isEmpty { return figures(r) }
        return measured(r) ? figures(r) + ". " + bad : bad
    }

    /// The sentence about the sites that were measured properly. Pure.
    private static func figures(_ report: Report?) -> String {
        let r = report.map { Report(sites: $0.sites.filter { $0.problem == nil }) }
        guard let r, let heaviest = r.sites.first(where: { $0.total > 0 }) else {
            return L("Could not measure the pages. In the terminal: deploys page-weight", "Die Seiten ließen sich nicht messen. Im Terminal: deploys page-weight")
        }
        if let grew = r.sites.filter({ ($0.sincePrevious ?? 0) > 0 }).max(by: { ($0.sincePrevious ?? 0) < ($1.sincePrevious ?? 0) }), let d = grew.sincePrevious {
            let name = Demo.mask(grew.project)
            return L("\(name) grew by \(size(d)) since the last measurement (now \(size(grew.total)))",
                     "\(name) ist seit der letzten Messung um \(size(d)) gewachsen (jetzt \(size(grew.total)))")
        }
        let name = Demo.mask(heaviest.project)
        return L("Heaviest: \(name) with \(size(heaviest.total)); nothing grew since the last measurement",
                 "Am schwersten: \(name) mit \(size(heaviest.total)); seit der letzten Messung ist nichts gewachsen")
    }

    /// Runs `deploys page-weight --json` (which keeps the run) and says the result.
    @MainActor static func measure(_ store: Store) async {
        guard !running else {
            store.show(Store.Toast(text: L("Pages are already being measured …", "Die Seiten werden schon gemessen …"), ok: true)); return
        }
        running = true
        defer { running = false }
        store.show(Store.Toast(text: L("Measuring pages …", "Seiten werden gemessen …"), ok: true))
        let a = await Tool.answer(["page-weight", "--json"], timeout: 300)
        let r = parse(a.data)
        store.show(Store.Toast(text: r == nil ? Tool.failure(line(r), a.why) : line(r), ok: measured(r)))
    }
}
