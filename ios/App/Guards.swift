// Deploy Center for iPhone — Guards against slips: a pause after failed Face ID tries, a second question for big batches,
// the scope a 403 lacks, the last green deploy and the build time trend. Pure logic (no UIKit), so ios/Tests can check it.
// Nothing here starts or changes a deploy.

import Foundation

/// Three failed Face ID tries in a row pause deploying from this app for five minutes (an iPhone in a pocket or a
/// stranger's face must not get unlimited tries at a production deploy). Held in memory: a restart is a pause too long to matter.
struct AuthLockout: Equatable {
    static let maxFails = 3, pause: TimeInterval = 300   // five minutes (IDEEN-74 F457)
    private(set) var fails = 0
    private(set) var lockedUntil: Date?

    mutating func failed(now: Date = Date()) {
        fails += 1
        if fails >= Self.maxFails { lockedUntil = now.addingTimeInterval(Self.pause); fails = 0 }
    }
    mutating func succeeded() { fails = 0; lockedUntil = nil }
    /// Seconds left of the pause; nil when none.
    func remaining(now: Date = Date()) -> Int? {
        guard let u = lockedUntil, u > now else { return nil }
        return Int(u.timeIntervalSince(now).rounded(.up))
    }
}

enum BatchGuard {
    static let askTwiceAbove = 5
    /// More than five projects at once get a second question.
    static func needsSecondConfirm(count: Int) -> Bool { count > askTwiceAbove }
}

enum ScopeHint {
    /// What to add to a refused key (403), per host; empty when the message names no scope already.
    static func text(provider: String, message: String) -> String {
        switch provider.lowercased() {
        case "github": return L("A GitHub token needs read access to Contents, Metadata and Pull requests.", "Ein GitHub-Token braucht Lesezugriff auf Contents, Metadata und Pull requests.")
        case "vercel": return L("Check that the token's scope includes this team.", "Prüfe, ob der Geltungsbereich des Tokens dieses Team einschließt.")
        case "render": return L("A Render key acts for the whole account; check the workspace.", "Ein Render-Schlüssel gilt für das ganze Konto; prüfe den Workspace.")
        default: return ""
        }
    }
}

/// The newest good deploy of a history and the build time of the last few finished ones.
enum HistoryTrend {
    private static let ok = ["ready", "live", "deactivated"]
    /// Newest first, as the hosts answer.
    static func lastGreen(_ records: [DeployRecord]) -> DeployRecord? { records.first { ok.contains($0.state.lowercased()) } }

    /// Build seconds, oldest first, of up to `limit` finished good deploys; builds under five seconds are noise.
    static func buildSeconds(_ records: [DeployRecord], limit: Int = 15) -> [Double] {
        let d = records.filter { ok.contains($0.state.lowercased()) }.compactMap { r -> Double? in
            guard let a = r.at, let b = r.finishedAt else { return nil }
            let t = b.timeIntervalSince(a); return t >= 5 ? t : nil
        }
        return Array(d.prefix(limit).reversed())
    }
    /// "slower" / "faster" / nil: the newer half against the older half, by at least 20 %.
    static func direction(_ seconds: [Double]) -> String? {
        guard seconds.count >= 6 else { return nil }
        let h = seconds.count / 2
        let old = seconds.prefix(h).reduce(0, +) / Double(h), new = seconds.suffix(h).reduce(0, +) / Double(h)
        return new >= old * 1.2 ? "slower" : new <= old * 0.8 ? "faster" : nil
    }
}

extension NoteInbox {
    /// Entries whose text contains the search text, case and accents ignored; empty text keeps all.
    func searched(_ text: String, kind: String? = nil) -> [Entry] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = filtered(kind: kind)
        return t.isEmpty ? base : base.filter { $0.text.range(of: t, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// `lostCancelText` for a cancel that may have left the phone. These errors come before any request is sent: then
/// nothing was cancelled, and `explain` has the plain reason (no network, a proxy's certificate).
func cancelLostText(_ error: Error, _ name: String) -> String? {
    let neverSent: Set<URLError.Code> = [.notConnectedToInternet, .dataNotAllowed, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
                                         .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                                         .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected]
    if let u = error as? URLError, neverSent.contains(u.code) { return nil }
    return lostCancelText(error, name)
}
