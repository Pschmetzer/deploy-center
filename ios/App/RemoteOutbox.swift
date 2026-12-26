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

    /// Deletes the signing key, the device id and the counter ("Hand the device back"): the Mac has to pair again.
    static func forget() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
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
    private var rounds = 0

    init() {
        log = (UserDefaults.standard.data(forKey: Self.storeKey).flatMap { try? JSONDecoder().decode(RemoteLog.self, from: $0) }) ?? RemoteLog()
    }
    var available: Bool { PhoneLink.group != nil }
    var deviceID: String { RemoteIdentity.deviceID }

    private func persist() { if let d = try? JSONEncoder().encode(log) { UserDefaults.standard.set(d, forKey: Self.storeKey) } }

    static let shellHistoryKey = "remoteShellHistory"
    /// The commands sent, their answers (clipboard or file contents among them) and the terminal's history.
    func clearLog() {
        log = RemoteLog()
        UserDefaults.standard.removeObject(forKey: Self.storeKey)
        UserDefaults.standard.removeObject(forKey: Self.shellHistoryKey)
    }

    /// Asks the Mac to pair: the public key goes out as `pair.<device>`; the person compares the fingerprint on both screens.
    func requestPairing(name: String) {
        if let why = ManagedConfig.current.refusal(.macRemote) { problem = why; return }
        do {
            let pem = try RemoteIdentity.publicKeyPEM()
            pairingFingerprint = try RemoteKey.fingerprint(pem: pem)
            let o: [String: String] = ["dev": deviceID, "name": name, "pem": pem]
            let s = PhoneLink.writeItem("pair." + deviceID, try JSONSerialization.data(withJSONObject: o), label: "Deploy Center: pairing request")
            problem = s == errSecSuccess ? nil : L("iCloud Keychain refused the request (error \(s)).", "Der iCloud-Schlüsselbund hat die Anfrage abgelehnt (Fehler \(s)).")
        } catch { problem = L("The key could not be made.", "Der Schlüssel konnte nicht erzeugt werden.") }
    }

    /// Why this iPhone may not send <v>: the MDM and the role as for a direct deploy; a deploy or rollback only of a
    /// project the phone lists, held to the MDM's hosts, teams and block and the team rules (deploy-center.json).
    /// A refusal goes into the audit log.
    private func remoteRefusal(_ v: RemoteVerb, _ args: [String: String]) async -> String? {
        let store = PhoneStore.shared
        // An id is checked under the listed project's name: the MDM and the team file name projects, not ids.
        let listed = Roles.remoteProjects(args["project"], in: store.projects)
        let named = listed.first?.name ?? args["project"].map { $0.split(separator: ":").last.map(String.init) ?? $0 }
        if let why = Roles.remoteRefusal(v, project: named, Roles.current(), managed: .current) {
            if v.cls == .live || v.cls == .shell { audit(.refused, v, named, "refused by the role or the device management") }
            return why
        }
        guard v.cls == .live else { return nil }
        // The demo's projects are made up, the Mac is real: no rule of a real project can be read here.
        if store.demo {
            audit(.refused, v, named, "refused in the demo mode")
            return L("Leave the demo mode to deploy or roll back through the Mac.", "Beende den Demo-Modus, um über den Mac zu deployen oder zurückzurollen.")
        }
        if let why = Roles.remoteUnlisted(named, listed: listed, allowed: ManagedConfig.current.lists) {
            audit(.refused, v, named, "refused: not a listed project")
            return why
        }
        if let b = PolicyCheck.banner(store.policyViolations.filter { $0.severity == .block }) {
            audit(.refused, v, named, "refused by the device management's rules")
            return b.text
        }
        let kind: Policy.Kind = v.name == "rollback" ? .rollback : .deploy
        for p in listed {
            let sha = args["sha"].map { s in p.headSha.flatMap { $0.hasPrefix(s) ? $0 : nil } ?? s }
            // Another commit than the newest: its ticket is read from its own pull request, not from the newest message.
            if await store.passGate(p, kind, sha: sha, message: sha == p.headSha ? nil : "", quiet: true) == nil {
                return store.gateLocks[p.key].map { DeployGate.message($0, name: p.shownName, kind: kind) }
                    ?? L("The team rules do not allow this.", "Die Team-Regeln erlauben das nicht.")
            }
        }
        return nil
    }

    private func audit(_ event: AuditLog.Event, _ v: RemoteVerb, _ project: String?, _ what: String, sha: String? = nil) {
        AuditTrail.record(.init(at: Date(), event: event, platform: "iPhone", name: project ?? "", detail: "remote \(v.name) \(what)", sha: sha))
    }

    /// Signs and writes a command. Role and MDM first, then Face ID for a class from `session` on.
    @discardableResult
    func send(_ verb: String, _ args: [String: String] = [:], pin: RemotePin? = nil, title: String? = nil) async -> String? {
        guard available else { problem = L("No iCloud Keychain link in this build.", "Kein iCloud-Schlüsselbund in diesem Build."); return nil }
        guard let v = RemoteVerb.named(verb) else { problem = "?"; return nil }
        if let why = await remoteRefusal(v, args) { problem = why; return nil }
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
            // A note: the Mac journals the deploy itself. A free command's text stays out of the log.
            if v.cls == .live || v.cls == .shell { audit(.note, v, args["project"], "sent to the Mac", sha: args["sha"]) }
            watch()
            return c.id
        } catch { problem = L("The command could not be built.", "Der Befehl konnte nicht gebaut werden."); return nil }
    }

    /// Reads the answers of the open commands, and when the Mac was last there; every 3 s while something is open.
    func refresh() {
        for id in log.open {
            if let d = PhoneLink.readItem("ack." + id), let a = try? JSONDecoder().decode(RemoteAck.self, from: d) { log.apply(a) }
        }
        log.expire()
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
        rounds = 0    // each new command gets the whole five minutes, also while an older one is watched
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while let s = self, !Task.isCancelled, !s.log.open.isEmpty, s.rounds < 100 {
                s.refresh(); s.rounds += 1
                try? await Task.sleep(for: .seconds(3))
            }
            self?.watching = nil
        }
    }
}
