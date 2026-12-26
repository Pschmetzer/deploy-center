// Deploy Center — "Broken since when?" in a project's details: a time, and what went live before it
// (`deploys since-incident`, lib/x-since-incident.sh, from the journal). Reads only; the button opens the usual
// rollback question, nothing is rolled back without it.

import SwiftUI

struct SinceIncidentReport: Decodable, Equatable {
    struct PR: Decodable, Equatable { let n: Int; let title: String }
    struct Commit: Decodable, Equatable { let sha: String; let title: String }
    struct Deploy: Decodable, Equatable {
        let platform: String
        let project: String
        let at: String
        let kind: String
        let minutesBefore: Int
        let sha: String?
        let prs: [PR]
        let commits: [Commit]

        /// The pull requests, else the commits since the deploy before it.
        var took: [String] { prs.isEmpty ? commits.map { "\($0.sha) \($0.title)" } : prs.map { "#\($0.n) \($0.title)" } }
    }
    let hours: Int
    let deploys: [Deploy]

    static func parse(_ data: Data) -> SinceIncidentReport? { try? JSONDecoder().decode(SinceIncidentReport.self, from: data) }

    /// The deploys of this project on this host (the journal writes the host's name).
    func of(host: String) -> [Deploy] { deploys.filter { $0.platform.lowercased() == host.lowercased() } }

    /// "45 min", "3 h", "2 d" before the report.
    static func before(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes < 48 * 60 ? "\(minutes / 60) h" : "\(minutes / 1440) d"
    }

    /// The time as the CLI reads it: local, to the minute.
    static func argument(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }
}

struct SinceBrokenSection: View {
    let item: Item
    /// Nil where rolling back is not offered (observer, a host without it): the list still shows.
    var rollBack: (() -> Void)? = nil
    @State private var when = Date()
    @State private var open = false
    @State private var busy = false
    @State private var deploys: [SinceIncidentReport.Deploy]?
    @State private var problem: String?

    var body: some View {
        DisclosureGroup(L("Something is broken since …", "Etwas ist kaputt seit …"), isExpanded: $open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    DatePicker(L("Since", "Seit"), selection: $when, in: ...Date()).fixedSize()
                    Button(L("What went live before?", "Was ging davor live?")) { load() }.disabled(busy)
                    if busy { ProgressView().controlSize(.small) }
                }
                if let problem { Text(verbatim: problem).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                if let deploys {
                    if deploys.isEmpty {
                        Text(L("Nothing went live here in the 48 hours before that (as far as the journal knows).",
                               "In den 48 Stunden davor ging hier nichts live (soweit das Journal es weiß)."))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(deploys.enumerated()), id: \.offset) { _, d in row(d) }
                        if let rollBack {
                            Button(L("Roll back production …", "Live zurückrollen …"), action: rollBack)
                                .help(L("Back to the deploy before the one that is live now. It asks first.",
                                        "Zurück auf den Stand vor dem, der jetzt live ist. Vorher wird gefragt."))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 8)
        // An answer belongs to the time it was asked for.
        .onChange(of: when) { _, _ in deploys = nil; problem = nil }
    }

    private func row(_ d: SinceIncidentReport.Deploy) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: L("\(SinceIncidentReport.before(d.minutesBefore)) before", "\(SinceIncidentReport.before(d.minutesBefore)) davor")
                 + " · " + (d.kind == "rollback" ? L("rollback", "Rollback") : L("deploy", "Deploy"))
                 + (d.sha.map { " · " + String($0.prefix(7)) } ?? ""))
                .font(.caption.weight(.semibold))
            ForEach(Array(d.took.prefix(8).enumerated()), id: \.offset) { _, line in
                Text(verbatim: Demo.scrub(line, items: [item])).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(Demo.scrub(line, items: [item]))
            }
        }
    }

    private func load() {
        busy = true
        let name = item.name, host = item.platform.rawValue, asked = when, at = SinceIncidentReport.argument(when)
        Task {
            defer { busy = false }
            do {
                let data = try await Tool.run(["since-incident", at, "--project", name, "--json"], timeout: 60)
                guard asked == when else { return }
                guard let r = SinceIncidentReport.parse(data) else {
                    deploys = nil; problem = L("The answer could not be read.", "Die Antwort ließ sich nicht lesen."); return
                }
                problem = nil
                deploys = r.of(host: host)
            } catch {
                guard asked == when else { return }
                deploys = nil
                problem = LogTools.maskSecrets(error.localizedDescription)
            }
        }
    }
}
