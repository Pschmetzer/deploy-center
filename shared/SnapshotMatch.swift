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

    /// Only projects with a production domain, and the numbers of those rows.
    func onlyWithDomain() -> DeploySnapshot {
        var s = self
        s.projects = projects.filter { $0.hasDomain == true }
        s.count()
        return s
    }

    private mutating func count() {
        let waiting = projects.filter { $0.status == .waiting }
        waitingProjects = waiting.count
        waitingPRs = waiting.map(\.prs).reduce(0, +)
        waitingCommits = waiting.map(\.commits).reduce(0, +)
        building = projects.filter { $0.status == .building }.count
        failed = projects.filter { $0.status == .failed }.count
        total = nil   // counted from these rows: none twice
    }

    /// Rows whose name contains `text` (case and accents ignored), and the numbers of those rows.
    /// Empty or nil text keeps everything.
    func matching(_ text: String?) -> DeploySnapshot {
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return self }
        var s = self
        s.projects = projects.filter { $0.name.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        s.count()
        return s
    }
}

extension DeploySnapshot {
    /// No waiting PR is known, but the list is not complete (a platform was not read, or the rows were cut): the count
    /// is unknown then, never "0".
    var waitingUnknown: Bool { (notListed || !allRead) && waitingPRs == 0 }
}
