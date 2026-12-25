// Deploy Center — What the platforms call a deploy's state, in words. One table for the row
// ("build failed") and for the running label ("going live").

import Foundation

/// The state words the platforms send, written once: a `switch` over them cannot carry a typo.
/// Vercel sends capitals, Render and others small letters; `init(_:)` takes both.
enum DeployWord: String, CaseIterable {
    case ready, live, succeeded, error, blocked, staged, canceled, cancelled, deactivated, triggered
    case queued, created, initializing, building
    case buildInProgress = "build_in_progress", updateInProgress = "update_in_progress", preDeployInProgress = "pre_deploy_in_progress"
    case buildFailed = "build_failed", updateFailed = "update_failed", preDeployFailed = "pre_deploy_failed"

    init?(_ raw: String?) {
        guard let raw else { return nil }
        self.init(rawValue: raw.lowercased())
    }

    /// Render's ways of saying a deploy failed.
    static let renderFailures: Set<DeployWord> = [.buildFailed, .updateFailed, .preDeployFailed]
    /// The states of a deploy that is still on its way.
    static let inProgress: Set<DeployWord> = [.queued, .created, .initializing, .building, .buildInProgress, .updateInProgress, .preDeployInProgress]
}

enum DeployState {
    /// States the app knows by name while a deploy runs; any other is shown as the platform sent it.
    static let known: Set<String> = Set(DeployWord.inProgress.map(\.rawValue)).union([""])

    /// "oom (exit 134)" / "crash (exit 1)" / "health-check (timed out)" from `deploys list` in words; nil when there is none.
    static func startFailure(_ raw: String?) -> String? {
        guard let r = raw, !r.isEmpty else { return nil }
        let detail = r.firstIndex(of: "(").map { " " + r[$0...] } ?? ""
        switch r.split(separator: " ").first.map(String.init) ?? "" {
        case "oom", "evicted": return L("Start crash: out of memory", "Start-Crash: Heap OOM") + detail
        case "health-check": return L("Start failed: health check", "Start fehlgeschlagen: Health-Check") + detail
        default: return L("Start crash", "Start-Crash") + detail
        }
    }

    /// A finished or running state in words ("build_failed" → "build failed").
    static func text(_ raw: String) -> String {
        guard let word = DeployWord(raw) else {
            if raw.isEmpty { return L("unknown", "unbekannt") }
            if raw.lowercased().hasPrefix("trigger failed") {
                return L("trigger failed", "Auslösen fehlgeschlagen") + String(raw.dropFirst("trigger failed".count))
            }
            return raw.replacingOccurrences(of: "_", with: " ")
        }
        switch word {
        case .ready, .live, .succeeded: return L("live", "live")
        case .error: return L("failed", "fehlgeschlagen")
        case .blocked: return L("blocked by Vercel", "von Vercel blockiert")
        case .staged: return raw.replacingOccurrences(of: "_", with: " ")
        case .buildFailed: return L("build failed", "Build fehlgeschlagen")
        case .updateFailed: return L("update failed", "Update fehlgeschlagen")
        case .preDeployFailed: return L("pre-deploy step failed", "Pre-Deploy-Schritt fehlgeschlagen")
        case .canceled, .cancelled: return L("cancelled", "abgebrochen")
        case .deactivated: return L("deactivated", "deaktiviert")
        case .building, .buildInProgress: return L("building", "baut")
        case .updateInProgress: return L("updating", "wird aktualisiert")
        case .preDeployInProgress: return L("pre-deploy step running", "Pre-Deploy-Schritt läuft")
        case .queued, .created: return L("queued", "wartet")
        case .triggered: return L("triggered", "ausgelöst")
        case .initializing: return L("starting", "startet")
        }
    }

    /// The label while a deploy is on its way ("building", "going live").
    static func running(_ s: String) -> String {
        switch DeployWord(rawValue: s) {
        case .queued, .created, .initializing: return L("queued", "wartet")
        case .building, .buildInProgress: return L("building", "baut")
        case .updateInProgress: return L("going live", "geht live")
        case .preDeployInProgress: return L("pre-deploy step", "Pre-Deploy-Schritt")
        default: return s.isEmpty ? L("running", "läuft") : s.replacingOccurrences(of: "_", with: " ")
        }
    }
}
