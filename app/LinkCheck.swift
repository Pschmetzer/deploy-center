// Deploy Center — Broken links (`deploys link-check`, lib/x-link-check.sh): the home page's links and the sitemap of
// each production site, asked one by one. The palette copies the broken ones as Markdown.

import Foundation

enum LinkCheck {
    struct Report: Decodable, Equatable {
        struct Link: Decodable, Equatable { let url: String; let status: String }
        struct Site: Decodable, Equatable { let project: String; let checked: Int; let broken: [Link] }
        let sites: [Site]
        let broken: Int
    }

    /// What `deploys link-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> Report? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// The toast after copying. Pure.
    static func line(_ r: Report?) -> String {
        guard let r else { return L("Links copied", "Links kopiert") }
        let checked = r.sites.reduce(0) { $0 + $1.checked }
        if r.broken == 0 { return L("No broken link among \(checked) – copied", "Kein kaputter Link unter \(checked) – kopiert") }
        return L("\(r.broken) broken of \(checked) links – copied", "\(r.broken) von \(checked) Links kaputt – kopiert")
    }

    @MainActor private static var running = false

    /// Runs `deploys link-check --json --exit-zero` once, copies the broken links as Markdown, says the count.
    @MainActor static func copy(_ store: Store) async {
        // It can take ten minutes: say so at once, and no second run meanwhile.
        store.show(Store.Toast(text: L("Checking the links …", "Links werden geprüft …"), ok: true))
        guard !running else { return }
        running = true
        defer { running = false }
        // One run: asking every link twice would be slow and rude to the sites.
        let a = await Tool.answer(["link-check", "--json", "--exit-zero"], timeout: 600)
        guard let data = a.data, let r = parse(data) else {
            store.show(Store.Toast(text: Tool.failure(L("Could not check the links. In the terminal: deploys link-check", "Die Links ließen sich nicht prüfen. Im Terminal: deploys link-check"), a.why), ok: false))
            return
        }
        Pasteboard.copy(markdown(r))
        store.show(Store.Toast(text: line(r), ok: r.broken == 0))
    }

    /// The broken links as a Markdown table, like `deploys link-check --markdown`. Pure.
    static func markdown(_ r: Report) -> String {
        var out = ["## " + L("Broken links", "Kaputte Links"), ""]
        if r.broken == 0 { out.append(L("No broken link on the production sites.", "Kein kaputter Link auf den Produktionsseiten.")); return out.joined(separator: "\n") }
        out += ["| " + L("Site | Link | Status", "Seite | Link | Status") + " |", "| --- | --- | --- |"]
        for s in r.sites { for l in s.broken { out.append("| \(s.project) | \(l.url) | \(l.status == "000" ? L("no answer", "keine Antwort") : l.status) |") } }
        return out.joined(separator: "\n")
    }
}
