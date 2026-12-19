// Deploy Center for iPhone — GitHub's device flow as a state machine (IDEEN-74 G 538–540): sign in on github.com with a
// short code instead of copying a token. The app asks for a code (ClientDeviceFlow.swift sends the two requests to
// github.com/login/…), shows it, and asks again every `interval` seconds until GitHub answers with a token, says
// `slow_down` (wait 5 s longer), `access_denied` or `expired_token`. Pure logic: answers in, the next step out; the token
// is handed to the caller once and never kept here.
//
// The flow needs the client id of an OAuth app (public, not a secret). The MDM key `githubOAuthClientId` lets a company
// use its own OAuth app, which its organization approves once; without it the flow is not offered.

import Foundation

struct DeviceFlow: Equatable {
    enum State: Equatable {
        case idle
        /// Show `userCode` and open `verifyURL`; ask again after `interval` seconds until `expires`.
        case waiting(userCode: String, verifyURL: URL, interval: Int, expires: Date)
        case done
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var deviceCode: String?

    /// Asked for with an OAuth app's client id. Recommended is a GitHub App's client id (Iv1./Iv23…): then the scopes are
    /// ignored and the token has exactly the app's read permissions, which the company sets once (docs/KEYS.md).
    static let scopes = "read:org"

    /// The answer to the code request (JSON of /login/device/code).
    mutating func started(_ json: [String: Any], now: Date) {
        guard let dc = json["device_code"] as? String, let uc = json["user_code"] as? String,
              let v = (json["verification_uri"] as? String).flatMap(GitHubSSO.safeLink) else {
            state = .failed(L("GitHub did not give a sign-in code.", "GitHub hat keinen Anmelde-Code gegeben.")); return
        }
        deviceCode = dc
        let interval = max(5, (json["interval"] as? Int) ?? 5)
        let ttl = (json["expires_in"] as? Int) ?? 900
        state = .waiting(userCode: uc, verifyURL: v, interval: interval, expires: now.addingTimeInterval(TimeInterval(ttl)))
    }

    /// The answer to one poll (JSON of /login/oauth/access_token). Returns the token once, when it came.
    mutating func polled(_ json: [String: Any], now: Date) -> String? {
        guard case .waiting(let uc, let url, let interval, let expires) = state else { return nil }
        if now >= expires { finish(.failed(Self.expiredText)); return nil }
        if let t = json["access_token"] as? String, !t.isEmpty { finish(.done); return t }
        switch json["error"] as? String ?? "" {
        case "authorization_pending": return nil
        case "slow_down":
            let next = (json["interval"] as? Int).map { max($0, interval + 5) } ?? interval + 5
            state = .waiting(userCode: uc, verifyURL: url, interval: next, expires: expires)
        case "expired_token": finish(.failed(Self.expiredText))
        case "access_denied": finish(.failed(L("Sign-in was cancelled on GitHub.", "Die Anmeldung wurde bei GitHub abgebrochen.")))
        default: finish(.failed(L("GitHub refused the sign-in.", "GitHub hat die Anmeldung abgelehnt.")))
        }
        return nil
    }

    mutating func cancel() { finish(.idle) }
    /// A request failed (timeout, unreadable answer): the reason stays, the device code goes.
    mutating func fail(_ reason: String) { finish(.failed(reason)) }

    /// Seconds to wait before the next poll; nil when not waiting.
    var nextPoll: Int? { if case .waiting(_, _, let i, _) = state { return i }; return nil }

    private mutating func finish(_ s: State) { state = s; deviceCode = nil }

    static let expiredText = L("The code expired. Start the sign-in again.", "Der Code ist abgelaufen. Anmeldung neu starten.")

    /// A client id as GitHub issues them (Iv1.…, Ov23…): letters, digits and dots, 1 to 40.
    static func validClientId(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 40 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }
    }
}
