// Deploy Center — the commands the iPhone may send to the Mac (docs/REMOTE.md). Shared by the iPhone app (builds and signs)
// and the Mac app (reads, checks and hands to `deploys remote exec`). No UIKit, no Keychain: ios/test.sh compiles it on a Mac.
// The bytes that are signed are the canonical text of the command: keys sorted, no spaces, `/` not escaped, UTF-8.
import Foundation
import CryptoKit

/// A class of verbs; the Mac switches each on or off. `live` is off until the person switches it on.
public enum RemoteClass: String, CaseIterable, Codable, Sendable {
    case read, session, ops, live, shell, screen, control, mac, power, files, panic
    /// From `session` on the phone asks for Face ID before it signs.
    public var needsFaceID: Bool { self != .read }
    public var onByDefault: Bool { ![.live, .shell, .screen, .control, .mac, .power, .files].contains(self) }
}

/// One verb: the class, the arguments by name. The table is the Mac's (`deploys remote verbs --json`, fixture remote-verbs-v1.json).
public struct RemoteVerb: Equatable, Sendable {
    public let name: String
    public let cls: RemoteClass
    public let args: [String]
    public static let all: [RemoteVerb] = ([
        ("status", .read, []), ("list", .read, []), ("changed", .read, []), ("prs", .read, []), ("speed.status", .read, []),
        ("freeze.status", .read, []), ("phone-feed", .read, []), ("jobs", .read, []), ("deploy-at.list", .read, []),
        ("doctor", .read, []), ("perf.status", .read, []), ("failing", .read, []), ("sim.status", .read, []), ("local-sessions", .read, []),
        ("remote.journal", .read, []), ("diagnose", .read, []),
        ("why", .read, ["project"]), ("explain", .read, ["project"]), ("error-kind", .read, ["project"]), ("logs", .read, ["project", "lines"]),
        ("session.list", .session, []), ("session.show", .session, ["session"]), ("session.send", .session, ["session", "text"]),
        ("snippets.list", .session, []),
        ("session.stop", .session, ["session"]), ("session.stopall", .session, []), ("talk.open", .session, ["key"]), ("talk.close", .session, []),
        ("prs.run", .ops, []), ("speed.on", .ops, []), ("speed.off", .ops, []), ("sim.test", .ops, []), ("feed.refresh", .ops, []),
        ("control.abort", .ops, ["session"]),
        ("autofix.dismiss", .ops, ["platform", "project"]), ("deploy-at.cancel", .ops, ["project"]), ("jobs.set", .ops, ["name", "state"]),
        ("shell.run", .shell, ["command"]),
        ("screen.open", .screen, []), ("screen.close", .screen, []),
        ("deploy", .live, ["project", "sha"]), ("rollback", .live, ["project", "id"]),
        ("app.list", .mac, []), ("app.open", .mac, ["app"]), ("app.front", .mac, ["app"]), ("app.quit", .mac, ["app"]),
        ("volume.set", .mac, ["level"]), ("brightness.set", .mac, ["level"]), ("dnd.set", .mac, ["state"]), ("awake.set", .mac, ["state"]),
        ("awake.status", .mac, []),
        ("clip.get", .mac, []), ("clip.set", .mac, ["text"]), ("sys.stats", .mac, []), ("proc.kill", .mac, ["pid"]),
        ("shortcut.list", .mac, []), ("shortcut.run", .mac, ["shortcut"]),
        ("file.find", .files, ["query"]), ("file.get", .files, ["path"]), ("file.put", .files, ["path", "data"]),
        ("video.export", .files, ["cut"]),
        ("screenshot", .screen, []), ("panic", .panic, []),
        ("mac.lock", .power, []), ("mac.sleep", .power, []), ("mac.restart", .power, []), ("mac.shutdown", .power, []),
    ] as [(String, RemoteClass, [String])]).map { RemoteVerb(name: $0.0, cls: $0.1, args: $0.2) }
    public static func named(_ n: String) -> RemoteVerb? { all.first { $0.name == n } }
    /// Jobs `jobs.set` may switch: never an auto-deploy job.
    public static let jobs = ["prs", "prs-cloud", "autofix", "autofix-persist", "guard", "loadguard", "tasks", "nightly", "morning", "evening"]
}

public struct RemotePin: Equatable, Sendable {
    public let project: String
    public let sha: String
    public init(project: String, sha: String) { self.project = project; self.sha = sha }
}

public enum RemoteError: Error, Equatable {
    case unknownVerb, badArguments(String), pinMissing, pinMismatch, badKey, badSignature, notUTF8
}

/// A command as the phone builds it. Never a secret in it.
public struct RemoteCommand: Equatable, Sendable {
    public static let version = 1
    public static let maxAge = 300
    public var id: String
    public var dev: String
    public var seq: Int
    public var iat: Int
    public var exp: Int
    public var verb: String
    public var args: [String: String]
    public var pin: RemotePin?

    public init(id: String, dev: String, seq: Int, iat: Int, exp: Int, verb: String, args: [String: String] = [:], pin: RemotePin? = nil) {
        self.id = id; self.dev = dev; self.seq = seq; self.iat = iat; self.exp = exp; self.verb = verb; self.args = args; self.pin = pin
    }

    /// Builds a command that is good for `ttl` seconds (at most five minutes) and checks it as the Mac will.
    public static func make(dev: String, seq: Int, now: Int, ttl: Int = 240, verb: String, args: [String: String] = [:],
                            pin: RemotePin? = nil, id: String = UUID().uuidString.lowercased()) throws -> RemoteCommand {
        let c = RemoteCommand(id: id, dev: dev, seq: seq, iat: now, exp: now + min(max(ttl, 1), maxAge), verb: verb, args: args, pin: pin)
        try c.validate()
        return c
    }

    /// The Mac's shapes (lib/x-remote.sh, rm_arg_ok): fixed arguments, none starts with "-", nothing a shell would read.
    public func validate() throws {
        guard let v = RemoteVerb.named(verb) else { throw RemoteError.unknownVerb }
        guard Set(args.keys) == Set(v.args) else { throw RemoteError.badArguments("the arguments do not fit \(verb)") }
        for (k, value) in args where !Self.shapeOK(k, value) { throw RemoteError.badArguments(k) }
        if v.cls == .live {
            guard let p = pin else { throw RemoteError.pinMissing }
            let sha = args["sha"] ?? args["id"] ?? ""
            guard p.project == args["project"], p.sha == sha else { throw RemoteError.pinMismatch }
        }
    }

    static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
    public static func shapeOK(_ name: String, _ value: String) -> Bool {
        switch name {
        case "session": return matches(value, "^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$")
        case "project", "platform": return matches(value, "^[A-Za-z0-9][A-Za-z0-9._:@/-]{0,99}$")
        case "sha": return matches(value, "^[0-9a-f]{7,40}$")
        case "id": return matches(value, "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$")
        case "app": return matches(value, "^[A-Za-z0-9][A-Za-z0-9 ._+&-]{0,59}$")
        case "query", "shortcut": return matches(value, "^[A-Za-z0-9][A-Za-z0-9 ._-]{0,59}$")
        case "path": return matches(value, "^[A-Za-z0-9][A-Za-z0-9 ._-]{0,59}(/[A-Za-z0-9][A-Za-z0-9 ._-]{0,59}){0,8}$")
        case "data": return matches(value, "^[A-Za-z0-9+/=]{1,8000}$")
        case "key": return matches(value, "^[A-Za-z0-9+/]{87}=$")
        case "cut": return matches(value, "^[0-9a-f]{16}$")
        case "pid": return matches(value, "^[1-9][0-9]{2,6}$")
        case "level": return matches(value, "^(100|[1-9]?[0-9])$")
        case "name": return RemoteVerb.jobs.contains(value)
        case "command": return !value.isEmpty && value.unicodeScalars.count <= 500
        case "lines": return ["50", "100", "200"].contains(value)
        case "state": return value == "on" || value == "off"
        case "text": return !value.isEmpty && value.unicodeScalars.count <= 2000
        default: return false
        }
    }

    /// The signed bytes: sorted keys, no spaces, `/` as it is, `pin` null when there is none.
    public func canonicalBytes() throws -> Data {
        let obj: [String: Any] = [
            "v": Self.version, "id": id, "dev": dev, "seq": seq, "iat": iat, "exp": exp, "verb": verb, "args": args,
            "pin": pin.map { ["project": $0.project, "sha": $0.sha] } ?? NSNull(),
        ]
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// The Keychain item the Mac reads: {"c": the canonical text, "s": the DER signature in base64}. `sign` gets the canonical bytes.
    public func envelope(sign: (Data) throws -> Data) throws -> Data {
        let bytes = try canonicalBytes()
        guard let text = String(data: bytes, encoding: .utf8) else { throw RemoteError.notUTF8 }
        let sig = try sign(bytes)
        return try JSONSerialization.data(withJSONObject: ["c": text, "s": sig.base64EncodedString()], options: [.sortedKeys, .withoutEscapingSlashes])
    }

    public var itemName: String { "cmd." + id }
    public var ackName: String { "ack." + id }
    /// The class the person must confirm with Face ID, or nil for a read.
    public var faceIDClass: RemoteClass? { RemoteVerb.named(verb).flatMap { $0.cls.needsFaceID ? $0.cls : nil } }
}

/// Keys: the SHA-256 fingerprint of the DER public key (what the Mac shows when pairing) and the check of a signature.
public enum RemoteKey {
    /// Hex in groups of four, as `deploys remote fingerprint` prints it.
    public static func fingerprint(spkiDER: Data) -> String {
        let hex = CryptoKit.SHA256.hash(data: spkiDER).map { String(format: "%02x", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { i -> String in
            let a = hex.index(hex.startIndex, offsetBy: i); return String(hex[a..<hex.index(a, offsetBy: 4)])
        }.joined(separator: " ")
    }
    public static func publicKey(pem: String) throws -> P256.Signing.PublicKey {
        do { return try P256.Signing.PublicKey(pemRepresentation: pem) } catch { throw RemoteError.badKey }
    }
    public static func fingerprint(pem: String) throws -> String { fingerprint(spkiDER: try publicKey(pem: pem).derRepresentation) }
    /// True when `der` (base64 of an ECDSA DER signature) is the signature of SHA-256 over `message` under `key`.
    public static func verify(message: Data, signatureBase64: String, key: P256.Signing.PublicKey) -> Bool {
        guard let der = Data(base64Encoded: signatureBase64), let sig = try? P256.Signing.ECDSASignature(derRepresentation: der) else { return false }
        return key.isValidSignature(sig, for: message)
    }
}

/// How the phone shows a command: sent (written), accepted (the Mac took it), done, rejected (with the reason).
public enum RemoteState: Equatable, Sendable {
    case sent, accepted, done, failed(String), rejected(String)
    public var finished: Bool { switch self { case .done, .failed, .rejected: return true; default: return false } }
}

/// The answer item `ack.<uuid>`, as `deploys remote exec --json` prints it (the Mac app may add `accepted` first).
public struct RemoteAck: Codable, Equatable, Sendable {
    public var id: String
    public var state: String
    public var reason: String?
    public var exit: Int?
    public var argv: [String]?
    public var output: String?

    public var remoteState: RemoteState {
        switch state {
        case "accepted", "dry-run": return .accepted
        case "done": return .done
        case "failed": return .failed(reason ?? "")
        case "rejected": return .rejected(reason ?? "")
        default: return .sent
        }
    }
}
