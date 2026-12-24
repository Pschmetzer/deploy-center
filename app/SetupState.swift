// Deploy Center — what "connected" means, and the words around a missing connection. Pure logic, so the
// main window's setup screens, tab marks and footer agree and tests can check them without a window.

import Foundation

enum Connection {
    /// Whether the platform's list can be read: Vercel needs a CLI with `vercel api` and a login, Render a key.
    static func isConnected(_ p: Platform, _ d: Doctor) -> Bool {
        switch p {
        case .vercel: return d.vercelCli && d.vercelApi && d.vercelLoggedIn
        case .render: return d.renderKey
        }
    }

    /// Unknown (no doctor answer yet) counts as connected: nothing is flagged before it is known.
    static func isConnected(_ p: Platform, _ d: Doctor?) -> Bool { d.map { isConnected(p, $0) } ?? true }

    /// The setup screen a window request asks for: "connect-render" names it, plain "connect" means the first not connected.
    static func setupTarget(_ kind: String, _ platforms: [Platform], _ d: Doctor?) -> Platform? {
        platforms.first { kind.hasSuffix("-" + $0.cli) } ?? platforms.first { !isConnected($0, d) }
    }

    static func connectedCount(_ d: Doctor?, _ platforms: [Platform]) -> Int {
        platforms.filter { isConnected($0, d) }.count
    }

    /// Platforms are on, the tools are there (jq), and not one of them is connected.
    static func nothingConnected(_ d: Doctor?, _ platforms: [Platform]) -> Bool {
        guard let d, d.jq, !platforms.isEmpty else { return false }
        return platforms.allSatisfy { !isConnected($0, d) }
    }

    /// The count in a tab: "–" with a warning sign while the platform is not connected, instead of "0".
    static func tabCount(_ p: Platform, _ d: Doctor?, count: String) -> String {
        isConnected(p, d) ? count : "– ⚠︎"
    }

    static func tabSpoken(_ p: Platform, _ d: Doctor?, connected spoken: String) -> String {
        isConnected(p, d) ? spoken : L("\(p.rawValue), not connected", "\(p.rawValue), nicht verbunden")
    }

    /// The footer's line while there is nothing to deploy to.
    static var footerHint: String { L("Connect a platform first", "Erst eine Plattform verbinden") }

    /// A 401/403 or a login that was refused: the answer is "connect again", not "reload".
    static func needsReconnect(_ raw: String) -> Bool {
        let m = raw.lowercased()
        let code = { (n: String) in m.contains("http \(n)") || m.contains("status \(n)") || m.contains("code \(n)") || m.contains(" \(n) ") || m.hasPrefix("\(n) ") }
        return code("401") || code("403") || m.contains("unauthorized") || m.contains("forbidden") || m.contains("not logged in")
    }

    /// The Vercel/Render setup screen a reconnect should open.
    static func reconnectHelp(_ p: Platform) -> String {
        switch p {
        case .vercel: return L("Log in again with `vercel login`.", "Melde dich erneut mit `vercel login` an.")
        case .render: return L("Paste a new Render API key.", "Füge einen neuen Render-API-Key ein.")
        }
    }
}

/// Why saving a Render key failed, told apart: a wrong key, no network, a locked keychain.
enum KeyProblem: Equatable {
    case wrong, offline, keychainLocked, other

    static func classify(_ raw: String) -> KeyProblem {
        let m = raw.lowercased()
        if m.contains("keychain") || m.contains("schlüsselbund") || m.contains("user interaction is not allowed") || m.contains("errsecinteractionnotallowed") { return .keychainLocked }
        if m.contains("could not resolve") || m.contains("network is unreachable") || m.contains("offline") || m.contains("timed out") || m.contains("connection refused") { return .offline }
        if m.contains("401") || m.contains("403") || m.contains("unauthorized") || m.contains("invalid") || m.contains("rejected") || m.contains("not accepted") { return .wrong }
        return .other
    }

    var text: String {
        switch self {
        case .wrong: return L("Render did not accept this key. Check that you copied all of it (it starts with rnd_) and that it is not revoked.",
                              "Render hat den Key nicht angenommen. Prüfe, ob du ihn ganz kopiert hast (er beginnt mit rnd_) und ob er nicht widerrufen wurde.")
        case .offline: return L("Could not reach Render. Is the Mac online? The key was not checked.", "Render ist nicht erreichbar. Ist der Mac online? Der Key wurde nicht geprüft.")
        case .keychainLocked: return L("The macOS keychain is locked or refused access. Unlock it (Keychain Access) and save again.",
                                       "Der macOS-Schlüsselbund ist gesperrt oder hat den Zugriff verweigert. Entsperre ihn (Schlüsselbundverwaltung) und speichere nochmal.")
        case .other: return L("The key could not be saved.", "Der Key konnte nicht gespeichert werden.")
        }
    }

    static let guideURL = URL(string: "https://render.com/docs/api#1-create-an-api-key")!
}

/// "Checking access …" that takes too long says so, with a way out.
enum SlowCheck {
    static let after: TimeInterval = 15
    static func isSlow(since: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(since) >= after }
}

/// The result line under "Done – check again".
enum RecheckResult {
    static func text(stillMissing: Bool) -> String {
        stillMissing ? L("Checked – still not connected. Did the command finish?", "Geprüft – noch nicht verbunden. Ist der Befehl durchgelaufen?")
                     : L("Checked – connected.", "Geprüft – verbunden.")
    }
}

/// Words for the "what happens when I connect" notes, one place for the window and the first start.
enum ConnectNotes {
    static var readOnly: String {
        L("Deploy Center only reads until you click and confirm; it changes nothing by itself.",
          "Deploy Center liest nur und ändert nichts, bis du klickst und bestätigst.")
    }
    static var whatHappens: String {
        L("Vercel: you log in once in Terminal with `vercel login`; the app uses that login and stores nothing. Render: you paste an API key; it goes into your macOS keychain only. Then the project lists load. Nothing is deployed.",
          "Vercel: Du meldest dich einmal im Terminal mit `vercel login` an; die App nutzt diese Anmeldung und speichert nichts. Render: Du fügst einen API-Key ein; er landet nur im macOS-Schlüsselbund. Danach laden die Projektlisten. Es wird nichts deployt.")
    }
}

/// Whether a "Live" label or a deploy button should say "go live" in one word everywhere.
enum Wording {
    static var goLive: String { L("Go live", "Live schalten") }
    static var goLiveEllipsis: String { goLive + " …" }
}
