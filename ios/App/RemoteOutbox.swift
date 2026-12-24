// Deploy Center for iPhone — the remote channel (docs/REMOTE.md): the Secure Enclave key, pairing, sending a signed command to the Mac
// through iCloud Keychain and reading its answer. The key never leaves this device; Face ID is asked before a command of the class
// session, ops or live is signed. No secret goes into a command.
import Foundation
import CryptoKit
import LocalAuthentication
import Security

/// The device's signing key: made in the Secure Enclave when there is one (a simulator has none: a software key, for tests).
enum RemoteIdentity {
    private static let service = "app.deploycenter.remote.key"
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    private static func load(_ account: String) -> Data? {
        var q = query(account); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    @discardableResult private static func save(_ account: String, _ d: Data) -> Bool {
        var q = query(account)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    /// The id the Mac knows this phone by: letters, digits and dashes.
    static var deviceID: String {
        if let d = load("device"), let s = String(data: d, encoding: .utf8) { return s }
        let s = "phone-" + UUID().uuidString.prefix(8).lowercased()
        save("device", Data(s.utf8)); return s
    }

    /// Signs the bytes (ECDSA P-256, DER). Creates the key on first use.
    static func sign(_ message: Data) throws -> Data {
        if SecureEnclave.isAvailable {
            if let d = load("se"), let k = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: d) { return try k.signature(for: message).derRepresentation }
            let k = try SecureEnclave.P256.Signing.PrivateKey()
            save("se", k.dataRepresentation); save("kind", Data("se".utf8))
            return try k.signature(for: message).derRepresentation
        }
        let k = try softKey()
        return try k.signature(for: message).derRepresentation
    }
    private static func softKey() throws -> P256.Signing.PrivateKey {
        if let d = load("soft"), let k = try? P256.Signing.PrivateKey(rawRepresentation: d) { return k }
        let k = P256.Signing.PrivateKey()
        save("soft", k.rawRepresentation); return k
    }
    static func publicKeyPEM() throws -> String {
        if SecureEnclave.isAvailable {
            if let d = load("se"), let k = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: d) { return k.publicKey.pemRepresentation }
            let k = try SecureEnclave.P256.Signing.PrivateKey(); save("se", k.dataRepresentation); return k.publicKey.pemRepresentation
        }
        return try softKey().publicKey.pemRepresentation
    }
    static func lastSeq() -> Int { load("seq").flatMap { String(data: $0, encoding: .utf8) }.flatMap(Int.init) ?? 0 }
    static func keepSeq(_ n: Int) { save("seq", Data(String(n).utf8)) }
}

@MainActor
final class RemoteOutbox: ObservableObject {
    static let shared = RemoteOutbox()
    @Published private(set) var log: RemoteLog
    @Published private(set) var macSeen: Date?
    @Published private(set) var macClasses: [String: Bool] = [:]
    /// What the Mac told us to wake it with (Wake-on-LAN); nil until it said.
    @Published private(set) var wakeTarget: RemoteWake.Target?
    /// The Mac's recent video cuts; nil while it does not share them.
    @Published private(set) var videos: [RemoteVideo]?
    @Published var problem: String?
    @Published private(set) var pairingFingerprint: String?
    private static let storeKey = "remoteLog"
    private var watching: Task<Void, Never>?

    init() {
        log = (UserDefaults.standard.data(forKey: Self.storeKey).flatMap { try? JSONDecoder().decode(RemoteLog.self, from: $0) }) ?? RemoteLog()
    }
    var available: Bool { PhoneLink.group != nil }
    var deviceID: String { RemoteIdentity.deviceID }

    private func persist() { if let d = try? JSONEncoder().encode(log) { UserDefaults.standard.set(d, forKey: Self.storeKey) } }

    /// Asks the Mac to pair: the public key goes out as `pair.<device>`; the person compares the fingerprint on both screens.
    func requestPairing(name: String) {
        do {
            let pem = try RemoteIdentity.publicKeyPEM()
            pairingFingerprint = try RemoteKey.fingerprint(pem: pem)
            let o: [String: String] = ["dev": deviceID, "name": name, "pem": pem]
            let s = PhoneLink.writeItem("pair." + deviceID, try JSONSerialization.data(withJSONObject: o), label: "Deploy Center: pairing request")
            problem = s == errSecSuccess ? nil : L("iCloud Keychain refused the request (error \(s)).", "Der iCloud-Schlüsselbund hat die Anfrage abgelehnt (Fehler \(s)).")
        } catch { problem = L("The key could not be made.", "Der Schlüssel konnte nicht erzeugt werden.") }
    }

    /// Signs and writes a command. Face ID first for a class from `session` on.
    @discardableResult
    func send(_ verb: String, _ args: [String: String] = [:], pin: RemotePin? = nil, title: String? = nil) async -> String? {
        guard available else { problem = L("No iCloud Keychain link in this build.", "Kein iCloud-Schlüsselbund in diesem Build."); return nil }
        guard let v = RemoteVerb.named(verb) else { problem = "?"; return nil }
        if v.cls.needsFaceID {
            let ok = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("Send a command to your Mac", "Einen Befehl an deinen Mac senden"))) == true
            guard ok else { problem = L("Face ID was not confirmed.", "Face ID wurde nicht bestätigt."); return nil }
        }
        do {
            let seq = RemoteLog.nextSeq(last: RemoteIdentity.lastSeq(), now: Date())
            let c = try RemoteCommand.make(dev: deviceID, seq: seq, now: Int(Date().timeIntervalSince1970), verb: verb, args: args, pin: pin)
            let env = try c.envelope(sign: RemoteIdentity.sign)
            let s = PhoneLink.writeItem(c.itemName, env, label: "Deploy Center: command for the Mac")
            guard s == errSecSuccess else { problem = L("iCloud Keychain refused the command (error \(s)).", "Der iCloud-Schlüsselbund hat den Befehl abgelehnt (Fehler \(s))."); return nil }
            RemoteIdentity.keepSeq(seq)
            log.add(RemoteEntry(id: c.id, verb: verb, title: title ?? verb, sentAt: Date())); persist(); problem = nil
            watch()
            return c.id
        } catch { problem = L("The command could not be built.", "Der Befehl konnte nicht gebaut werden."); return nil }
    }

    /// Reads the answers of the open commands, and when the Mac was last there; every 3 s while something is open.
    func refresh() {
        for id in log.open {
            if let d = PhoneLink.readItem("ack." + id), let a = try? JSONDecoder().decode(RemoteAck.self, from: d) { log.apply(a) }
        }
        persist()
        if let seen = RemoteLog.macSeen(PhoneLink.readItem("remote.state")) { macSeen = seen.at; macClasses = seen.classes }
        videos = RemoteVideo.list(PhoneLink.readItem("remote.state"))
        wakeTarget = RemoteWake.target(PhoneLink.readItem("remote.state")) ?? wakeTarget
    }
    /// Wake-on-LAN: the magic packet to the network's broadcast address, port 9 (and 7). Works on the same network as the Mac;
    /// over Tailscale a sleeping Mac cannot be woken this way (docs/REMOTE.md). No Face ID: the packet carries no command.
    @discardableResult
    func wake() -> Bool {
        guard let t = wakeTarget else { problem = L("The Mac has not told its address yet; it does once Deploy Center ran there.", "Der Mac hat seine Adresse noch nicht gemeldet; das tut er, sobald Deploy Center dort lief."); return false }
        if let why = RemoteWake.send(RemoteWake.packet(t.mac), to: t.broadcast) {
            problem = L("The wake packet could not be sent: \(why). iOS allows a broadcast only with Apple's multicast permission, which this build does not have.",
                        "Das Weck-Paket ließ sich nicht senden: \(why). iOS erlaubt einen Broadcast nur mit Apples Multicast-Recht, das dieser Build nicht hat.")
            return false
        }
        problem = nil
        return true
    }
    func watch() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            var rounds = 0
            while let s = self, !Task.isCancelled, !s.log.open.isEmpty, rounds < 100 {
                s.refresh(); rounds += 1
                try? await Task.sleep(for: .seconds(3))
            }
            self?.watching = nil
        }
    }
}
