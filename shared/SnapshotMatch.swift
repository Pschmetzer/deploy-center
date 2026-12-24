// Deploy Center — Part of the picture of the configurable widget: only projects whose name contains a text.
// Kept apart from DeploySnapshot.swift, which has its size limit.

import Foundation

extension DeploySnapshot {
    /// Only the projects that wait for a deploy: builds and failures are not counted either.
    func onlyWaiting() -> DeploySnapshot {
        var s = self
        s.projects = projects.filter { $0.status == .waiting }
        s.total = total.map { $0 - building - failed }   // the waiting rows: a broken one with commits is not listed
        s.building = 0; s.failed = 0
        return s
    }

    /// Rows whose name contains `text` (case and accents ignored), and the numbers of those rows.
    /// Empty or nil text keeps everything.
    func matching(_ text: String?) -> DeploySnapshot {
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return self }
        var s = self
        s.projects = projects.filter { $0.name.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let waiting = s.projects.filter { $0.status == .waiting }
        s.waitingProjects = waiting.count
        s.waitingPRs = waiting.map(\.prs).reduce(0, +)
        s.waitingCommits = waiting.map(\.commits).reduce(0, +)
        s.building = s.projects.filter { $0.status == .building }.count
        s.failed = s.projects.filter { $0.status == .failed }.count
        s.total = nil   // counted from these rows: none twice
        return s
    }
}
