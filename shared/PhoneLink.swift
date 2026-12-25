// Deploy Center — The link between the Mac app and the iPhone app. Shared by both.
//
// The Mac app puts the keys it already uses into one iCloud Keychain item, in a keychain group of
// the developer team ("<TEAMID>.app.deploycenter.shared"). iCloud Keychain carries it, end-to-end
// encrypted, to every device signed in with the same Apple ID, and the iPhone app reads it there.
// There is no server of ours: the person's Apple ID is the account.
// The other way, without iCloud: the Mac shows the same keys as a QR code for a minute.

import CommonCrypto
import CryptoKit
import Foundation
import Security

struct LinkedKeys: Codable, Equatable {
    var vercel = ""
    var vercelTeam = ""
    var render = ""
    var github = ""
    var updated = Date()
    /// What turning auto-deploy off saves a month, in USD, as the Mac app works it out; nil when
    /// not known. Older apps on either side leave it out.
    var savingPerMonth: Double? = nil
    /// QR code only: a fresh id per code, so a phone can refuse a code it has used before.
    var once: String? = nil
    /// Every Vercel team the Mac reads (team_…), when there is more than the one in `vercelTeam` (ideas 74 A21).
    /// Last and optional: older apps on either side leave it out and still decode.
    var vercelTeams: [String]? = nil
    /// QR code only: the name of the Mac that shows it, so the iPhone says where the keys come from (IDEEN-74 F475).
    /// Last and optional, like the two above.
    var from: String? = nil
    /// The format of the iCloud item; nil is the first one. A later, incompatible format counts up, and this app
    /// then leaves the item alone instead of reading it wrong. The QR text carries its own (`:1:`).
    var version: Int? = nil
    /// Which Mac wrote the item (a hash, never the hardware id itself). Last and optional: older Macs send none.
    var macID: String? = nil
    static let schema = 1

    /// The iCloud item's bytes; nil when they are not ours or from a newer format.
    static func item(_ d: Data) -> LinkedKeys? {
        guard let k = try? JSONDecoder().decode(LinkedKeys.self, from: d), (k.version ?? schema) <= schema else { return nil }
        return k
    }

    /// The teams to read: `vercelTeams`, else the one `vercelTeam`; each once, in order.
    var allVercelTeams: [String] {
        var seen = Set<String>()
        return ((vercelTeams ?? []) + [vercelTeam]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    var isEmpty: Bool { vercel.isEmpty && render.isEmpty }
    /// The same keys and figures; when they were written (and a QR code's id) do not count.
    func sameContent(as o: LinkedKeys) -> Bool {
        var a = self, b = o
        a.updated = .distantPast; b.updated = .distantPast; a.once = nil; b.once = nil; a.from = nil; b.from = nil; a.version = nil; b.version = nil; a.macID = nil; b.macID = nil
        // To the cent: a figure that moves in the decimals must not rewrite the item (every write syncs to every device).
        func cents(_ v: Double?) -> Double? { v.map { ($0 * 100).rounded() / 100 } }
        a.savingPerMonth = cents(a.savingPerMonth); b.savingPerMonth = cents(b.savingPerMonth)
        return a == b
    }
}

enum PhoneLink {
    static let service = "app.deploycenter.link"
    static let account = "keys"
    static let qrPrefix = "deploycenter-link:1:"

    /// The keychain group, from the Info.plist key DCKeychainGroup. nil when this build has none
    /// (a build without the team, or the Mac app without its profile): then there is no iCloud link.
    static var group: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "DCKeychainGroup") as? String,
              !g.hasPrefix("."), !g.contains("$("), g.count > ".app.deploycenter.shared".count else { return nil }
        return g
    }

    /// The Mac's autopilot state, in an item of its own so a change never rewrites the keys.
    static let autopilotAccount = "autopilot"

    struct AutopilotState: Codable, Equatable {
        var at: Date
        var autopilot: DeploySnapshot.Autopilot
        /// The Mac's own name ("From Studio"), for more than one Mac. Last and optional: older Macs send none.
        var mac: String? = nil
    }

    private static func base(_ group: String, account: String = PhoneLink.account) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecAttrAccessGroup as String: group]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true   // the only macOS keychain that syncs
        #endif
        return q
    }

    // MARK: One item per Mac
    //
    // Each Mac writes "keys.<id>", "phonefeed.<id>" and "autopilot.<id>", so two Macs never write over each other and
    // the iPhone chooses. The items without an id ("keys" …) are still written for older iPhone apps.

    static func ownAccount(_ account: String, _ id: String) -> String { id.isEmpty ? account : account + "." + id }

    /// A Mac whose keys are in iCloud. `id` is empty for the item of a Mac with an older version.
    struct MacLink: Equatable, Identifiable {
        let id: String
        let name: String
        let keys: LinkedKeys
    }

    /// The Macs to choose from: one per own item, newest first, and the old item when no own item says the same
    /// (a Mac that was not updated yet).
    static func macs(own: [(id: String, keys: LinkedKeys)], legacy: LinkedKeys?) -> [MacLink] {
        var out = own.sorted { ($0.keys.updated, $0.id) > ($1.keys.updated, $1.id) }
            .map { MacLink(id: $0.id, name: $0.keys.from ?? "Mac", keys: $0.keys) }
        if let legacy, !out.contains(where: { $0.id == legacy.macID || $0.keys.sameContent(as: legacy) }) {
            out.append(MacLink(id: legacy.macID ?? "", name: legacy.from ?? "Mac", keys: legacy))
        }
        return out
    }

    /// The person's choice while that Mac is there; else the one that wrote the old item; else the newest.
    static func choose(_ macs: [MacLink], selected: String?, legacy: LinkedKeys?) -> MacLink? {
        macs.first { $0.id == selected } ?? macs.first { !$0.id.isEmpty && $0.id == legacy?.macID } ?? macs.first
    }

    /// Whether the old item is this Mac's: it says so, or it is unmarked and holds what this Mac's own item holds.
    static func ownsLegacy(_ legacy: LinkedKeys, id: String, own: LinkedKeys?) -> Bool {
        if let from = legacy.macID { return from == id }
        return own.map { legacy.sameContent(as: $0) } ?? false
    }

    private static func itemData(_ account: String) -> Data? {
        guard let d = readItem(account), d.count <= maxItemBytes else { return nil }
        return d
    }
    private static func keys(_ account: String) -> LinkedKeys? { itemData(account).flatMap(LinkedKeys.item) }

    /// Every Mac in iCloud Keychain, and the old item without an id.
    static func readMacs() -> (macs: [MacLink], legacy: LinkedKeys?) {
        let prefix = account + "."
        let found = channelItems(prefix: prefix).compactMap { i in keys(i.account).map { (id: String(i.account.dropFirst(prefix.count)), keys: $0) } }
        let legacy = keys(account)
        return (macs(own: found, legacy: legacy), legacy)
    }

    #if os(macOS)
    /// This Mac's id: a hash of its hardware UUID, so a copied user account on another Mac gets another one.
    static let macID: String = {
        var uuid = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 5, tv_nsec: 0)
        let ok = gethostuuid(&uuid, &wait) == 0
        let seed = ok ? Data(uuid) : Data((Host.current().localizedName ?? "Mac").utf8)
        return SHA256.hash(data: seed).prefix(8).map { String(format: "%02x", $0) }.joined()
    }()

    /// This Mac's keys as they are in iCloud, or nil. Before its own item exists: the old one, if it is not another Mac's.
    static func read() -> LinkedKeys? {
        if let k = keys(ownAccount(account, macID)) { return k }
        guard let old = keys(account), old.macID == nil || old.macID == macID else { return nil }
        return old
    }

    /// Writes the keys (Mac): this Mac's own item, then the old one for older iPhone apps.
    /// Unchanged keys write nothing; changed ones are updated in place, so the item never vanishes
    /// from the other devices in between (a delete syncs too) and a failed write keeps the old one.
    @discardableResult
    static func write(_ keys: LinkedKeys) -> OSStatus {
        guard group != nil else { return errSecMissingEntitlement }
        var item = keys
        item.version = LinkedKeys.schema
        item.macID = macID
        item.from = Host.current().localizedName
        guard let d = try? JSONEncoder().encode(item) else { return errSecParam }
        let label = "Deploy Center: keys for the iPhone"
        let mine = ownAccount(account, macID)
        if Self.keys(mine)?.sameContent(as: item) != true {
            let s = writeItem(mine, d, label: label)
            guard s == errSecSuccess else { return s }
        }
        // The old item: written on a change, and once more to mark an unmarked one that holds the same as ours.
        if let old = Self.keys(account), old.macID != nil, old.sameContent(as: item) { return errSecSuccess }
        return writeItem(account, d, label: label)
    }
    #endif

    /// The Mac's phone feed (`deploys phone-feed`): costs, freeze window, on call, budget, domains. Its own item, like the autopilot state.
    static let feedAccount = "phonefeed"

    /// The feed of the Mac with this id; the old item for an empty one.
    static func readFeed(mac id: String) -> PhoneFeed? { itemData(ownAccount(feedAccount, id)).flatMap(PhoneFeed.read) }

    static func readAutopilot(mac id: String) -> AutopilotState? {
        itemData(ownAccount(autopilotAccount, id)).flatMap { try? DeploySnapshot.decoder.decode(AutopilotState.self, from: $0) }
    }

    #if os(macOS)
    /// Writes the feed (Mac): this Mac's item and the old one, each updated in place.
    @discardableResult
    static func writeFeed(_ feed: PhoneFeed) -> OSStatus {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        guard let d = try? enc.encode(feed) else { return errSecParam }
        let label = "Deploy Center: phone feed for the iPhone"
        let s = writeItem(ownAccount(feedAccount, macID), d, label: label)
        return s == errSecSuccess ? writeItem(feedAccount, d, label: label) : s
    }

    @discardableResult
    static func writeAutopilot(_ state: AutopilotState) -> OSStatus {
        guard let d = try? DeploySnapshot.encoder.encode(state) else { return errSecParam }
        let label = "Deploy Center: autopilot state for the iPhone"
        let s = writeItem(ownAccount(autopilotAccount, macID), d, label: label)
        return s == errSecSuccess ? writeItem(autopilotAccount, d, label: label) : s
    }

    /// Removes this Mac's items here and, through iCloud Keychain, on the other devices. Another Mac's stay. The old
    /// items go only when they are this Mac's, or (feed and autopilot) when no other Mac is left.
    @discardableResult
    static func remove() -> OSStatus {
        guard let g = group else { return errSecMissingEntitlement }
        func delete(_ account: String) -> OSStatus {
            var q = base(g, account: account); q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
            return SecItemDelete(q as CFDictionary)
        }
        let mine = ownAccount(account, macID)
        let others = channelItems(prefix: account + ".").contains { $0.account != mine }
        // An unmarked old item with no other Mac around was written by this Mac before it had an id.
        let ours = keys(account).map { ownsLegacy($0, id: macID, own: keys(mine)) || (!others && $0.macID == nil) } ?? false
        _ = delete(ownAccount(autopilotAccount, macID))
        _ = delete(ownAccount(feedAccount, macID))
        var status = delete(mine)
        if ours || !others {
            _ = delete(autopilotAccount)
            _ = delete(feedAccount)
        }
        if ours {
            let s = delete(account)
            if status == errSecSuccess || status == errSecItemNotFound { status = s }
        }
        return status
    }
    #endif

    // MARK: QR code

    static func qrText(_ keys: LinkedKeys) -> String? {
        guard let d = try? JSONEncoder().encode(keys) else { return nil }
        return qrPrefix + d.base64EncodedString()
    }

    // A code locked with a password: "deploycenter-link:2:" + base64(16 bytes salt + AES-GCM box). A photo of the
    // screen then holds no key without the password, which the person types on both sides and no screen shows.
    static let qrLockedPrefix = "deploycenter-link:2:"
    /// Short passwords are refused: a photo of the code can be tried against them without limit.
    static let qrMinPassword = 8
    static let qrRounds: UInt32 = 600_000
    private static let saltBytes = 16

    private static func qrKey(_ password: String, salt: [UInt8]) -> SymmetricKey? {
        var out = [UInt8](repeating: 0, count: 32)
        // The same letters typed on the Mac and the iPhone give the same bytes.
        let pw = password.precomposedStringWithCanonicalMapping
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.utf8.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), qrRounds, &out, out.count)
        return status == Int32(kCCSuccess) ? SymmetricKey(data: out) : nil
    }

    /// The code for these keys, locked with the password; nil when the password is too short.
    static func qrText(_ keys: LinkedKeys, password: String) -> String? {
        guard password.count >= qrMinPassword, let d = try? JSONEncoder().encode(keys) else { return nil }
        var salt = [UInt8](repeating: 0, count: saltBytes)
        guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess,
              let key = qrKey(password, salt: salt), let box = try? AES.GCM.seal(d, using: key).combined else { return nil }
        return qrLockedPrefix + (Data(salt) + box).base64EncodedString()
    }

    /// Opens a locked code: the same answers as `read`, or `wrongPassword`.
    static func unlock(qr: String, password: String, now: Date = Date()) -> QRResult {
        guard qr.hasPrefix(qrLockedPrefix), qr.utf8.count <= maxItemBytes * 2,
              let d = Data(base64Encoded: String(qr.dropFirst(qrLockedPrefix.count))), d.count > saltBytes else { return .notOurs }
        guard let key = qrKey(password, salt: [UInt8](d.prefix(saltBytes))),
              let box = try? AES.GCM.SealedBox(combined: Data(d.dropFirst(saltBytes))),
              let plain = try? AES.GCM.open(box, using: key) else { return .wrongPassword }
        guard let k = try? JSONDecoder().decode(LinkedKeys.self, from: plain) else { return .notOurs }
        return judge(k, now: now)
    }

    enum QRResult: Equatable {
        case keys(LinkedKeys)
        case notOurs        // some other QR code
        case locked         // locked with a password: `unlock` opens it
        case wrongPassword
        case newerVersion   // "deploycenter-link:3:…": the Mac app is newer than this one
        case expired        // made more than qrMaxAge ago: a photo of the screen, not the screen
        case empty          // no Vercel or Render key in it
    }
    /// The Mac shows the code for 60 seconds; the rest is for scanning it and for a little clock difference.
    /// A photo of the screen is therefore good for 90 seconds at most (it was 5 minutes).
    static let qrMaxAge: TimeInterval = 90
    /// A code made "in the future" by this much is a clock that differs (or a made-up time), not a fresh code.
    static let qrMaxAhead: TimeInterval = 30
    /// The largest link item or QR payload that is decoded (1 MB; a real one is a few KB, a feed of many projects more). Only known fields are read
    /// (Codable), and nothing larger is even parsed (IDEEN-74 I719).
    static let maxItemBytes = 1024 * 1024

    static func read(qr: String, now: Date = Date()) -> QRResult {
        let ours = "deploycenter-link:"
        guard qr.hasPrefix(ours) else { return .notOurs }
        if qr.hasPrefix(qrLockedPrefix) { return .locked }
        guard qr.hasPrefix(qrPrefix) else { return .newerVersion }
        guard qr.utf8.count <= maxItemBytes * 2, let d = Data(base64Encoded: String(qr.dropFirst(qrPrefix.count))),
              let k = try? JSONDecoder().decode(LinkedKeys.self, from: d) else { return .notOurs }
        return judge(k, now: now)
    }

    private static func judge(_ k: LinkedKeys, now: Date) -> QRResult {
        // Age and clock difference apart: a code from the future is as wrong as an old one, but allowed a little.
        let age = now.timeIntervalSince(k.updated)
        guard age <= qrMaxAge, age >= -qrMaxAhead else { return .expired }
        return k.isEmpty ? .empty : .keys(k)
    }

    static func parse(qr: String, now: Date = Date()) -> LinkedKeys? {
        if case .keys(let k) = read(qr: qr, now: now) { return k }
        return nil
    }
    // MARK: Remote channel (docs/REMOTE.md): one item each, `cmd.<id>` from the phone, `ack.<id>`, `remote.state` and the cleaning by the Mac

    /// An item of the remote channel and when it was last changed.
    struct ChannelItem: Equatable { let account: String; let modified: Date }

    /// Every item whose account starts with `prefix`, oldest first.
    static func channelItems(prefix: String) -> [ChannelItem] {
        guard let g = group else { return [] }
        var q = base(g); q.removeValue(forKey: kSecAttrAccount as String)
        q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let rows = out as? [[String: Any]] else { return [] }
        return rows.compactMap { r -> ChannelItem? in
            guard let a = r[kSecAttrAccount as String] as? String, a.hasPrefix(prefix) else { return nil }
            return ChannelItem(account: a, modified: (r[kSecAttrModificationDate as String] as? Date) ?? .distantPast)
        }.sorted { $0.modified < $1.modified }
    }

    static func readItem(_ account: String) -> Data? {
        guard let g = group else { return nil }
        var q = base(g, account: account)
        q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    /// Updated in place, added once (a delete syncs too, so the item never vanishes in between).
    @discardableResult
    static func writeItem(_ account: String, _ data: Data, label: String = "Deploy Center: remote channel") -> OSStatus {
        guard let g = group else { return errSecMissingEntitlement }
        var find = base(g, account: account); find[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        let s = SecItemUpdate(find as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard s == errSecItemNotFound else { return s }
        var add = base(g, account: account)
        add[kSecAttrSynchronizable as String] = kCFBooleanTrue
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecAttrLabel as String] = label
        add[kSecValueData as String] = data
        return SecItemAdd(add as CFDictionary, nil)
    }

    static func deleteItem(_ account: String) {
        guard let g = group else { return }
        var q = base(g, account: account); q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        SecItemDelete(q as CFDictionary)
    }
}
