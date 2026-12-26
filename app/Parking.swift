// Deploy Center — "Not live yet": commits marked with `deploys park`, shown in the commit list and in the deploy question.
// A mark holds nothing back; it only warns. All of it is local (parked.json); GitHub is asked only when something is marked.

import SwiftUI

struct ParkedCommit: Decodable, Equatable {
    let project: String
    let sha: String
    var reason: String? = nil
}

enum Parking {
    struct Reply: Decodable { let parked: [ParkedCommit] }
    /// GitHub's comparison lists no more commits than this: past it, a mark that is not in the list proves nothing.
    static let listed = 250

    static func load() async -> [ParkedCommit] {
        (try? await Tool.json(["park", "--json"], as: Reply.self, timeout: 30))?.parked ?? []
    }

    /// The command's name for a project: the platform in front, as the same name can be on two.
    static func key(platform: String, name: String) -> String { "\(platform):\(name)" }

    /// The marks of one project, also those made with the bare name (as the command matches them).
    static func marks(_ all: [ParkedCommit], platform: String, name: String) -> [ParkedCommit] {
        all.filter { $0.project == name || $0.project == key(platform: platform, name: name) }
    }

    static func mark(_ marks: [ParkedCommit], on full: String) -> ParkedCommit? {
        marks.first { !$0.sha.isEmpty && full.hasPrefix($0.sha) }
    }

    struct Check: Equatable {
        /// Marked commits this deploy takes along, newest first.
        var taken: [ParkedCommit] = []
        /// The newest commit that leaves every mark out; nil when the oldest waiting commit is marked.
        var before: String? = nil
        /// The list could not answer (commit unknown, or the list is cut short).
        var unknown = false
    }

    /// `commits` are the waiting ones, newest first; `upTo` is the commit that goes live (nil: the newest).
    static func check(_ commits: [Details.Commit], upTo: String?, marks: [ParkedCommit]) -> Check {
        guard !marks.isEmpty else { return Check() }
        var from = 0
        if let upTo {
            guard let i = commits.firstIndex(where: { $0.full == upTo }) else { return Check(unknown: true) }
            from = i
        }
        let hits = commits.indices.filter { $0 >= from && mark(marks, on: commits[$0].full ?? commits[$0].sha) != nil }
        guard let oldest = hits.last else { return Check(unknown: commits.count >= listed) }
        return Check(taken: hits.compactMap { mark(marks, on: commits[$0].full ?? commits[$0].sha) },
                     before: oldest + 1 < commits.count ? commits[oldest + 1].sha : nil)
    }

    static func text(_ check: Check, project: String) -> String? {
        if check.unknown {
            return L("\(project): a commit is marked \"not live yet\", and it could not be checked whether this deploy takes it.",
                     "\(project): Ein Commit ist als „noch nicht live“ markiert, und ob dieser Deploy ihn mitnimmt, ließ sich nicht prüfen.")
        }
        guard !check.taken.isEmpty else { return nil }
        let list = check.taken.map { c in
            String(c.sha.prefix(7)) + ((c.reason ?? "").isEmpty ? "" : " (\(c.reason ?? ""))")
        }.joined(separator: ", ")
        let head = L("\(project): this deploy takes a commit marked \"not live yet\": \(list).",
                     "\(project): Dieser Deploy nimmt einen als „noch nicht live“ markierten Commit mit: \(list).")
        guard let before = check.before else {
            return head + " " + L("Nothing older is waiting.", "Ein älterer wartet nicht.")
        }
        return head + " " + L("\"Deploy up to this commit\" at \(before) leaves it out.", "„Bis zu diesem Commit deployen“ bei \(before) lässt ihn aus.")
    }
}

/// In the deploy question: says so when a marked commit would go live with it.
struct ParkedHint: View {
    let items: [Item]
    /// The one commit that goes live; nil: the newest of each branch.
    var upTo: String? = nil
    @State private var lines: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "pause.circle.fill").font(.callout).foregroundStyle(Color.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: items.map(Store.key).joined(separator: ",") + "|" + (upTo ?? "")) {
            lines = []
            guard !Demo.on else { return }
            let all = await Parking.load()
            var found: [String] = []
            for i in items {
                let marks = Parking.marks(all, platform: i.platform.cli, name: i.name)
                guard !marks.isEmpty else { continue }
                if let line = Parking.text(await Self.check(i, upTo: upTo, marks: marks), project: i.name) { found.append(line) }
            }
            if !Task.isCancelled { lines = found }
        }
    }

    private static func check(_ i: Item, upTo: String?, marks: [ParkedCommit]) async -> Parking.Check {
        guard let repo = i.repo, let live = i.lastSha, !live.isEmpty else { return Parking.Check(unknown: true) }
        let ref = i.ref ?? i.headSha ?? "main"
        var details = DetailsCache.hit("\(repo)|\(live)|\(ref)")
        if details == nil { details = try? await Tool.json(["details", repo, live, ref], as: Details.self, timeout: 60) }
        guard let d = details, d.compareError == nil else { return Parking.Check(unknown: true) }
        return Parking.check(d.commits, upTo: upTo, marks: marks)
    }
}
