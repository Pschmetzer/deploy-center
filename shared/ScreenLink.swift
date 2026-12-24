// Deploy Center — the Mac screen on the iPhone (docs/REMOTE.md, package 7): the pure parts the Mac and the phone share and the tests
// check: how a frame travels, what the phone signs to open a session, which addresses may connect and what a touch may become.
// The listener, the screen capture and the viewer are in app/RemoteScreen.swift and ios/App/RemoteScreenView.swift.

import Foundation
import CryptoKit

/// One message on the TLS stream: 4 bytes length (big endian, of type + payload), 1 byte type, the payload.
public enum ScreenMsg: UInt8, Sendable {
    case challenge = 1   // Mac → phone: 16 random bytes
    case auth = 2        // phone → Mac: JSON {dev, token, sig}
    case ready = 3       // Mac → phone: JSON {w, h, control}
    case frame = 4       // Mac → phone: a JPEG
    case input = 5       // phone → Mac: JSON, see `ScreenInput`
    case bye = 9         // either side: JSON {reason}

    public static let maxPayload = 4_000_000

    public static func encode(_ type: ScreenMsg, _ payload: Data) -> Data {
        var n = UInt32(payload.count + 1).bigEndian
        var d = Data(bytes: &n, count: 4)
        d.append(type.rawValue); d.append(payload)
        return d
    }

    /// Takes whole messages off the front of `buffer`. A length that is zero or too big ends the stream (nil).
    public static func decode(_ buffer: inout Data) -> [(ScreenMsg, Data)]? {
        var out: [(ScreenMsg, Data)] = []
        while buffer.count >= 5 {
            let b = [UInt8](buffer.prefix(4))
            let n = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if n < 1 || n > maxPayload + 1 { return nil }
            if buffer.count < 4 + n { break }
            guard let t = ScreenMsg(rawValue: buffer[buffer.startIndex + 4]) else { return nil }
            out.append((t, Data(buffer[(buffer.startIndex + 5)..<(buffer.startIndex + 4 + n)])))
            buffer = Data(buffer.dropFirst(4 + n))
        }
        return out
    }
}

/// What the Mac does with a connection that has not signed in yet. Before the sign-in only one thing counts: a single `auth`
/// message, small. Anything else (another type, a second message, bytes that are no message, more than `maxBytes`) closes this
/// connection, never the session: a stranger on the same network cannot end it or hold its place.
public enum ScreenGate: Equatable {
    case wait            // not a whole message yet
    case auth(Data)      // the sign-in to check
    case close           // close this connection only

    public static let maxBytes = 16_384
    public static let maxPending = 4       // connections waiting for their sign-in at the same time
    public static let answerSeconds = 15.0 // for each connection, from its challenge

    public static func beforeSignIn(_ buffer: inout Data) -> ScreenGate {
        if buffer.count > maxBytes { return .close }
        guard let msgs = ScreenMsg.decode(&buffer) else { return .close }
        if msgs.isEmpty { return .wait }
        guard msgs.count == 1, msgs[0].0 == .auth, buffer.isEmpty else { return .close }
        return .auth(msgs[0].1)
    }
}

public enum ScreenAuth {
    /// What the phone signs with its Secure Enclave key: bound to the token, this connection's challenge and the certificate it expects.
    public static func message(token: String, nonce: Data, certFingerprint: String) -> Data {
        Data(("dc-screen-v1|" + token + "|" + nonce.map { String(format: "%02x", $0) }.joined() + "|" + certFingerprint).utf8)
    }
    public static func fingerprint(certDER: Data) -> String { CryptoKit.SHA256.hash(data: certDER).map { String(format: "%02x", $0) }.joined() }
    public static func newToken() -> String { (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }

    /// The Mac's check of the answer: the right device, the one token (compared whole), a signature of this phone's key.
    public static func verify(dev: String, token: String, sig: String, nonce: Data, certFingerprint: String, expectDev: String,
                              expectToken: String, key: P256.Signing.PublicKey) -> Bool {
        guard dev == expectDev, token.count == expectToken.count, token == expectToken else { return false }
        return RemoteKey.verify(message: message(token: token, nonce: nonce, certFingerprint: certFingerprint), signatureBase64: sig, key: key)
    }
}

/// Only addresses of the own network may connect: private ranges, link-local, Tailscale (100.64.0.0/10), loopback. Never a public one.
public enum ScreenNet {
    public static func allowed(ipv4 a: [UInt8]) -> Bool {
        guard a.count == 4 else { return false }
        switch (a[0], a[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        case (100, 64...127): return true
        default: return false
        }
    }
    public static func allowed(host: String) -> Bool {
        let p = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        if p == "::1" { return true }
        let l = p.lowercased()
        if l.hasPrefix("fe80:") || l.hasPrefix("fc") || l.hasPrefix("fd") { return true }
        if l.hasPrefix("::ffff:") { return allowed(host: String(l.dropFirst(7))) }
        let parts = p.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 && p.split(separator: ".").count == 4 && allowed(ipv4: parts)
    }
}

/// The keys the phone may press; nothing else of the keyboard.
public enum ScreenKey: String, CaseIterable, Sendable {
    case `return`, delete, escape, tab
    /// The Mac's virtual key code.
    public var code: UInt16 { switch self { case .return: return 36; case .delete: return 51; case .escape: return 53; case .tab: return 48 } }
}

/// What a touch on the phone may ask: positions are fractions of the screen (0...1), text is short, keys are fixed, nothing else.
public enum ScreenInput: Equatable, Sendable {
    case tap(x: Double, y: Double)
    case drag(x: Double, y: Double, x2: Double, y2: Double)
    case scroll(dy: Double)
    case text(String)
    case key(ScreenKey)

    public static func parse(_ d: Data) -> ScreenInput? {
        guard d.count < 2000, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let k = o["k"] as? String else { return nil }
        func n(_ key: String) -> Double? { (o[key] as? Double).flatMap { $0 >= 0 && $0 <= 1 ? $0 : nil } }
        switch k {
        case "tap": if let x = n("x"), let y = n("y") { return .tap(x: x, y: y) }
        case "drag": if let x = n("x"), let y = n("y"), let x2 = n("x2"), let y2 = n("y2") { return .drag(x: x, y: y, x2: x2, y2: y2) }
        case "scroll": if let dy = o["dy"] as? Double, abs(dy) <= 2000 { return .scroll(dy: dy) }
        case "text": if let t = o["t"] as? String, !t.isEmpty, t.count <= 200 { return .text(t) }
        case "key": if let key = (o["key"] as? String).flatMap(ScreenKey.init(rawValue:)) { return .key(key) }
        default: break
        }
        return nil
    }
    public var json: Data {
        let o: [String: Any]
        switch self {
        case let .tap(x, y): o = ["k": "tap", "x": x, "y": y]
        case let .drag(x, y, x2, y2): o = ["k": "drag", "x": x, "y": y, "x2": x2, "y2": y2]
        case let .scroll(dy): o = ["k": "scroll", "dy": dy]
        case let .text(t): o = ["k": "text", "t": t]
        case let .key(key): o = ["k": "key", "key": key.rawValue]
        }
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }
}

/// `screen.info` in the Keychain channel: where the phone connects. The Mac writes it only for a session that was asked for.
public struct ScreenInfo: Codable, Equatable, Sendable {
    public var v = 1
    public var dev: String
    public var hosts: [String]
    public var port: Int
    public var fp: String
    public var token: String
    public var exp: Int
    public var control: Bool
    public init(dev: String, hosts: [String], port: Int, fp: String, token: String, exp: Int, control: Bool) {
        self.dev = dev; self.hosts = hosts; self.port = port; self.fp = fp; self.token = token; self.exp = exp; self.control = control
    }
    /// Still good: not older than its 60 seconds and only addresses of the own network.
    public func usable(now: Int) -> Bool { v == 1 && exp > now && port > 0 && port < 65536 && !hosts.isEmpty && hosts.allSatisfy { ScreenNet.allowed(host: $0) } }
}
