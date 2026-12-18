// Deploy Center — Part of the picture of the configurable widget: only projects whose name contains a text.
// Kept apart from DeploySnapshot.swift, which has its size limit.

import Foundation

extension DeploySnapshot {
    /// Rows whose name contains `text` (case and accents ignored). Empty or nil text keeps everything.
    /// The numbers stay those of the whole picture: the widget shows rows, not a new total.
    /// Only the projects that wait for a deploy; the numbers stay those of the whole picture.
    func onlyWaiting() -> DeploySnapshot {
        var s = self
        s.projects = projects.filter { $0.status == .waiting }
        return s
    }

    func matching(_ text: String?) -> DeploySnapshot {
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return self }
        var s = self
        s.projects = projects.filter { $0.name.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return s
    }
}
