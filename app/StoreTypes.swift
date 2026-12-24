// Deploy Center — Store's value types and pure helpers: the toast and message types, Render's type names,
// the poll timing and the site-check paths. No state; the stored properties stay in Store.swift.

import Foundation

extension Store {
    nonisolated static func typeName(_ t: String) -> String {
        switch t {
        case "web_service": return L("Web Service", "Webdienst")
        case "static_site": return L("Static Site", "Statische Seite")
        case "cron_job": return L("Cron Job", "Cronjob")
        case "background_worker": return L("Worker", "Hintergrunddienst")
        case "private_service": return L("Private Service", "Privater Dienst")
        // A type Render added later: readable words instead of the raw code.
        default: return t.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    /// The end of a deploy: a Mac notification when the app is in the background, a line in the
    /// window in any case (the person may be looking at the other tab).
    struct Toast: Equatable {
        let id = UUID(); let text: String; let ok: Bool
        var undoLabel: String? = nil; var undo: (() -> Void)? = nil
        /// After this the offer is void (the builds run): an expired toast is dropped, not shown late.
        var until: Date? = nil
        /// Shown at once, also over another "Undo" (which comes back afterwards).
        var urgent = false
        /// The row (`key`) the line is about: "Details" opens its build log.
        var project: String? = nil
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    /// At most two plain toasts wait behind "Undo" (older news is in `messages` anyway); every "Undo" waits.
    nonisolated static func queued(_ q: [Toast], _ t: Toast) -> [Toast] {
        var q = q + [t]
        while q.filter({ $0.undo == nil }).count > 2, let k = q.firstIndex(where: { $0.undo == nil }) { q.remove(at: k) }
        return q
    }

    /// The last messages, newest first, so a line that vanished after 5 seconds can still be read.
    /// `project` is the row's `Store.key` when the line is about one project: a click opens its log.
    struct Message: Identifiable, Codable {
        var id = UUID(); let date: Date; let text: String; let ok: Bool; var project: String? = nil
        /// Where the notification of this line led (`NotifyTarget`): the list offers "Open".
        var link: String? = nil
        init(date: Date, text: String, ok: Bool, project: String? = nil) { self.date = date; self.text = text; self.ok = ok; self.project = project }
        private enum CodingKeys: String, CodingKey { case id, date, text, ok, project, link }
        /// Files written before the id was kept get a new one.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            date = try c.decode(Date.self, forKey: .date)
            text = try c.decode(String.self, forKey: .text)
            ok = try c.decode(Bool.self, forKey: .ok)
            project = try c.decodeIfPresent(String.self, forKey: .project)
            link = try c.decodeIfPresent(String.self, forKey: .link)
        }
        /// The list with a note added; nil when it says what a line of the last day already says (a caller repeats a
        /// note until the Mac takes it).
        static func noting(_ m: Message, in list: [Message]) -> [Message]? {
            list.contains { $0.text == m.text && m.date.timeIntervalSince($0.date) < 86400 } ? nil : [m] + list
        }
    }

    /// Seconds between status questions: every 6 s in the first two minutes and from a minute before
    /// the usual build time on (when it most likely ends), every 15 s in between. Each one starts bash and node.
    nonisolated static func pollSeconds(elapsed: TimeInterval, usualMinutes: Int?) -> Int {
        if elapsed < 120 { return 6 }
        if let u = usualMinutes, elapsed >= Double(u - 1) * 60 { return 6 }
        return 15
    }

    /// The wait between two status questions: the usual one, 30 s from the fifth miss in a row, a minute from the tenth.
    nonisolated static func backoffSeconds(base: Int, misses: Int) -> Int {
        misses >= 10 ? max(base, 60) : (misses >= 5 ? max(base, 30) : base)
    }

    /// "/health, api/ping" → ["/health", "/api/ping"]; empty parts and repeats dropped, at most five.
    nonisolated static func cleanPaths(_ text: String) -> [String] { Array(allPaths(text).prefix(5)) }
    /// Every path typed, also past the five that are checked.
    nonisolated static func allPaths(_ text: String) -> [String] {
        var seen: Set<String> = []
        // A comma separates two paths only before a space, a slash, another comma or the end (and a line break always):
        // "/search?q=a,b" is one path.
        let marked = text.replacingOccurrences(of: #"\s*,(?=[\s/,]|$)|\n"#, with: "\u{1}", options: .regularExpression)
        return marked.split(separator: "\u{1}").compactMap { cleanPath(String($0)) }.filter { seen.insert($0).inserted }
    }
    /// The addresses to ask: the site itself when no path is set, else each path on it.
    nonisolated static func checkLinks(_ link: String, _ paths: [String]) -> [String] {
        guard !paths.isEmpty else { return [link] }
        // The paths go on the origin: a link with a path, query or fragment ("https://x.app/de?x=1") must not become "…/de?x=1/health".
        var base = link
        if var c = URLComponents(string: link), c.host != nil { c.path = ""; c.query = nil; c.fragment = nil; base = c.string ?? link }
        if base.hasSuffix("/") { base.removeLast() }
        return paths.map { base + $0 }
    }
}
