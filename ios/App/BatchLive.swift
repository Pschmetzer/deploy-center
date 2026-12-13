// Deploy Center for iPhone — One Live Activity for "Deploy all": "7 of 17 live" instead of one per project.
// Only shows what the deploys report; it starts nothing.

import Foundation

@MainActor
final class BatchLive {
    private var open: Set<String>
    private let total: Int
    private var ok = 0, failed = 0
    private let activity: LiveDeploy

    init(_ projects: [PhoneProject]) {
        open = Set(projects.map(\.key))
        total = open.count
        activity = LiveDeploy.startBatch(count: total)
        activity.update(BatchText.progress(ok: 0, failed: 0, total: total))
    }

    /// Called again and again while a member builds, so the activity does not go stale.
    func tick() { activity.update(BatchText.progress(ok: ok, failed: failed, total: total)) }

    /// The end of one member; only its first report counts.
    func finished(_ key: String, ok good: Bool) {
        guard open.remove(key) != nil else { return }
        if good { ok += 1 } else { failed += 1 }
        let text = BatchText.progress(ok: ok, failed: failed, total: total)
        guard open.isEmpty else { activity.update(text); return }
        activity.finish(failed == 0 ? .live : .failed, text)
    }
}

enum BatchText {
    static func progress(ok: Int, failed: Int, total: Int) -> String {
        L("\(ok) of \(total) live", "\(ok) von \(total) live")
            + (failed > 0 ? L(" · \(failed) not live", " · \(failed) nicht live") : "")
    }
}
