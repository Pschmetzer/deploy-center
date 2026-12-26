// Deploy Center — `deploys promise` in the app: the due day on the project's row and a notification the day before.
// Only reads <config>/promises.json; promises are added and ticked off with the CLI. Nothing is deployed.

import Foundation

/// One line of promises.json (lib/x-promise.sh).
struct PromiseEntry: Codable, Equatable {
    var id: Int
    var project: String
    var due: String
    var text: String = ""
}

enum Promises {
    static var url: URL {
        let dir = ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
        return dir.appendingPathComponent("promises.json")
    }

    /// Empty without the file, or with one that is not the CLI's.
    static func parse(_ data: Data) -> [PromiseEntry] { (try? JSONDecoder().decode([PromiseEntry].self, from: data)) ?? [] }

    /// Read at most every 30 seconds: every row asks while the list draws.
    @MainActor private static var cache: (read: Date, list: [PromiseEntry]) = (.distantPast, [])
    @MainActor static func current(now: Date = Date()) -> [PromiseEntry] {
        if now.timeIntervalSince(cache.read) >= 30 { cache = (now, (try? Data(contentsOf: url)).map(parse) ?? []) }
        return cache.list
    }

    /// The project's promise that is due first.
    static func next(_ project: String, in list: [PromiseEntry]) -> PromiseEntry? {
        list.filter { $0.project == project }.min { ($0.due, $0.id) < ($1.due, $1.id) }
    }

    /// Due tomorrow and not told yet. `told` holds "id|due": a promise moved to another day is told again.
    static func toRemind(_ list: [PromiseEntry], told: Set<String>, now: Date, calendar: Calendar = .current) -> [PromiseEntry] {
        guard calendar.component(.hour, from: now) >= 9 else { return [] }   // not in the middle of the night
        return list.filter { PromiseDue.days($0.due, now: now, calendar: calendar) == 1 && !told.contains(mark($0)) }
    }
    static func mark(_ p: PromiseEntry) -> String { "\(p.id)|\(p.due)" }
}

@MainActor
extension Store {
    /// "due Friday" for the row, with what was promised for the tooltip. Nil in demo mode.
    func promise(_ project: String) -> (words: String, text: String)? {
        guard !Demo.on, let p = Promises.next(project, in: Promises.current()),
              let words = PromiseDue.words(p.due, now: Date(), german: isGerman) else { return nil }
        return (words, p.text)
    }

    /// The day before a promise is due: one notification each. It only tells.
    func remindPromisesIfDue(now: Date = Date()) {
        guard !Demo.on else { return }
        let d = UserDefaults.standard
        let told = Set(d.stringArray(forKey: "promisesReminded") ?? [])
        for p in Promises.toRemind(Promises.current(now: now), told: told, now: now) {
            Notify.remind(L("Promised for tomorrow: \(p.project)", "Für morgen versprochen: \(p.project)"), p.text,
                          id: "promise-\(p.id)") { sent in
                guard sent else { return }
                let all = (d.stringArray(forKey: "promisesReminded") ?? []) + [Promises.mark(p)]
                d.set(Array(all.suffix(100)), forKey: "promisesReminded")
            }
        }
    }
}
