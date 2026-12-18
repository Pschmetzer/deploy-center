// Tidy-up suggestion (SessionCleanup.swift): the finished sessions and the headline.
import Foundation

func suite_session_cleanup() {
    expect("cleanup: none", SessionCleanup.summary(0), L("No finished session to tidy up.", "Keine fertige Sitzung zum Aufräumen."))
    expect("cleanup: one", SessionCleanup.summary(1), L("1 session has all its pull requests merged.", "1 Sitzung hat alle Pull Requests gemergt."))
    expect("cleanup: many", SessionCleanup.summary(3), L("3 sessions have all their pull requests merged.", "3 Sitzungen haben alle Pull Requests gemergt."))
    expect("cleanup: no snapshot", SessionCleanup.finished(nil).count, 0)
}
