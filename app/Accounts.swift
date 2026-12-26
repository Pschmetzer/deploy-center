// Deploy Center — several accounts per host with a switcher. The names of the accounts are plain
// settings; every key lives only in the keychain. Switching hands the chosen key to the script
// (`deploys <host> set-key`, key on stdin), which tries it first and saves it only when the host
// takes it. The app never puts a key on a command line or into a log.

import SwiftUI
import Security

protocol SecretStore {
    func read(service: String, account: String) -> String?
    func write(_ secret: String, service: String, account: String) -> Bool
    /// True when the key is gone (or was never there).
    func delete(service: String, account: String) -> Bool
}

struct KeychainSecrets: SecretStore {
    /// The last keychain answer that was not success, in words (the code and what it usually means); nil after a success.
    /// Behind a lock: saves can run on several threads at once.
    private static let failureLock = NSLock()
    nonisolated(unsafe) private static var failureText: String?
    static var lastFailure: String? {
        get { failureLock.lock(); defer { failureLock.unlock() }; return failureText }
        set { failureLock.lock(); defer { failureLock.unlock() }; failureText = newValue }
    }
    static func describe(_ s: OSStatus) -> String {
        let text = (SecCopyErrorMessageString(s, nil) as String?) ?? "OSStatus \(s)"
        return "\(text) (\(s))"
    }
    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         // Never in iCloud Keychain: a key of this Mac stays on this Mac.
         kSecAttrSynchronizable as String: false]
    }
    func read(service: String, account: String) -> String? {
        var q = query(service, account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// Whether the keychain holds the key, asked without reading it (no secret is loaded, no prompt can come).
    func exists(service: String, account: String) -> Bool {
        var q = query(service, account); q[kSecMatchLimit as String] = kSecMatchLimitOne; q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        let status = SecItemCopyMatching(q as CFDictionary, nil)
        return status != errSecItemNotFound
    }
    func write(_ secret: String, service: String, account: String) -> Bool {
        let data = Data(secret.utf8)
        let status = SecItemUpdate(query(service, account) as CFDictionary, [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary)
        if status == errSecSuccess { Self.lastFailure = nil; return true }
        var q = query(service, account); q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(q as CFDictionary, nil)
        if added == errSecSuccess { Self.lastFailure = nil; return true }
        Self.lastFailure = Self.describe(added)
        Log.write("keychain: could not save a key for \(service): \(Self.lastFailure ?? "")")
        return false
    }
    func delete(service: String, account: String) -> Bool {
        let status = SecItemDelete(query(service, account) as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { return true }
        Self.lastFailure = Self.describe(status)
        Log.write("keychain: could not delete a key for \(service): \(Self.lastFailure ?? "")")
        return false
    }
}

enum Accounts {
    static func service(_ host: String) -> String { "deploy-center-accounts-" + host }
    private static func namesKey(_ host: String) -> String { "accounts.names." + host }
    private static func activeKey(_ host: String) -> String { "accounts.active." + host }

    /// A label: letters, digits, spaces, dots, dashes, at most 40 characters; no key can sneak in as a name.
    static func cleanLabel(_ s: String) -> String? {
        // Precomposed ("ä" is one character), and no Latin mixed with Cyrillic or Greek: a Cyrillic "а" in "Arbeit" would be a second, look-alike account.
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let scalars = t.unicodeScalars
        let foreign = scalars.contains { (0x370...0x52F).contains($0.value) }
        let latin = scalars.contains { $0.isASCII && CharacterSet.letters.contains($0) || (0xC0...0x24F).contains($0.value) }
        guard !(foreign && latin) else { return nil }
        guard !t.isEmpty, t.count <= 40, t.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || " .-_".unicodeScalars.contains($0) }) else { return nil }
        return t
    }
    /// A key as the hosts' keys look: no spaces, quotes or backslashes (the script refuses them as well).
    static func cleanKey(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) && $0 != "'" && $0 != "\"" && $0 != "\\" }) else { return nil }
        return t
    }

    /// Why `add` would refuse this name or key, in words; nil when both are usable.
    static func problem(host: String, label: String, key: String, _ d: UserDefaults = .standard) -> String? {
        guard let l = cleanLabel(label) else {
            return L("Name not usable: 1 to 40 letters, digits, spaces, dots or dashes.", "Name unbrauchbar: 1 bis 40 Buchstaben, Ziffern, Leerzeichen, Punkte oder Striche.")
        }
        if names(host, d).contains(l) { return L("An account named \(l) exists already.", "Ein Konto namens \(l) gibt es schon.") }
        if cleanKey(key) == nil { return L("Key not usable: it is empty or holds spaces, quotes or backslashes.", "Schlüssel unbrauchbar: leer oder mit Leerzeichen, Anführungszeichen oder Backslashes.") }
        return nil
    }

    static func names(_ host: String, _ d: UserDefaults = .standard) -> [String] { d.stringArray(forKey: namesKey(host)) ?? [] }
    static func active(_ host: String, _ d: UserDefaults = .standard) -> String? { d.string(forKey: activeKey(host)) }
    private static func staleKey(_ host: String) -> String { "accounts.stale." + host }
    /// The removed account whose key the script still uses, until another one is switched to.
    static func stale(_ host: String, _ d: UserDefaults = .standard) -> String? { d.string(forKey: staleKey(host)) }

    /// Adds an account. None is marked active by adding, the first one neither: it is the key the script uses only
    /// when the person saved it with the same key; switching is what hands it over. False when the label or key is
    /// unusable, the label exists or the keychain refused.
    @discardableResult
    static func add(host: String, label: String, key: String, secrets: SecretStore = KeychainSecrets(), _ d: UserDefaults = .standard) -> Bool {
        guard let l = cleanLabel(label), let k = cleanKey(key), !names(host, d).contains(l) else { return false }
        guard secrets.write(k, service: service(host), account: l) else { return false }
        d.set(names(host, d) + [l], forKey: namesKey(host))
        return true
    }

    /// False when the keychain refused to delete the key: the name then stays, so the key is not left behind unseen.
    @discardableResult
    static func remove(host: String, label: String, secrets: SecretStore = KeychainSecrets(), _ d: UserDefaults = .standard) -> Bool {
        guard secrets.delete(service: service(host), account: label) else { return false }
        d.set(names(host, d).filter { $0 != label }, forKey: namesKey(host))
        if active(host, d) == label { d.removeObject(forKey: activeKey(host)); d.set(label, forKey: staleKey(host)) }
        return true
    }

    /// Why `rename` would refuse, in words; nil when the new name is usable (the same name, or one that differs only in spaces, counts as no change).
    static func renameProblem(host: String, from: String, to: String, _ d: UserDefaults = .standard) -> String? {
        guard let l = cleanLabel(to) else {
            return L("Name not usable: 1 to 40 letters, digits, spaces, dots or dashes.", "Name unbrauchbar: 1 bis 40 Buchstaben, Ziffern, Leerzeichen, Punkte oder Striche.")
        }
        guard names(host, d).contains(from) else { return L("This account does not exist any more.", "Dieses Konto gibt es nicht mehr.") }
        if l != from && names(host, d).contains(l) { return L("An account named \(l) exists already.", "Ein Konto namens \(l) gibt es schon.") }
        return nil
    }

    /// Renames an account without asking for its key again: the key is copied to the new keychain entry first, and only then is the
    /// old one removed, so a refused write loses nothing. The place in the list and the active / removed marks follow the name.
    /// False when the name is unusable or taken, the account has no key in the keychain or the keychain refused.
    @discardableResult
    static func rename(host: String, from: String, to: String, secrets: SecretStore = KeychainSecrets(), _ d: UserDefaults = .standard) -> Bool {
        guard renameProblem(host: host, from: from, to: to, d) == nil, let l = cleanLabel(to) else { return false }
        if l == from { return true }
        guard let k = secrets.read(service: service(host), account: from), secrets.write(k, service: service(host), account: l) else { return false }
        // The old entry stays the account's key when it cannot be removed: the new copy goes again, the list is unchanged.
        guard secrets.delete(service: service(host), account: from) else {
            _ = secrets.delete(service: service(host), account: l)
            return false
        }
        d.set(names(host, d).map { $0 == from ? l : $0 }, forKey: namesKey(host))
        if active(host, d) == from { d.set(l, forKey: activeKey(host)) }
        if stale(host, d) == from { d.set(l, forKey: staleKey(host)) }
        return true
    }

    /// The key of an account, for the hand-over only.
    static func key(host: String, label: String, secrets: SecretStore = KeychainSecrets()) -> String? {
        secrets.read(service: service(host), account: label)
    }

    static func markActive(host: String, label: String, _ d: UserDefaults = .standard) {
        guard names(host, d).contains(label) else { return }
        // The account that stops being the active one remembers when: "last active …" in the list.
        if let before = d.string(forKey: activeKey(host)), before != label { d.set(Date().timeIntervalSince1970, forKey: lastKey(host, before)) }
        d.set(label, forKey: activeKey(host)); d.removeObject(forKey: staleKey(host))
    }

    private static func lastKey(_ host: String, _ label: String) -> String { "accounts.last." + host + "." + label }
    /// When an account was last the active one (it stopped being it then); nil when this app never saw it switch away.
    static func lastActive(host: String, label: String, _ d: UserDefaults = .standard) -> Date? {
        d.object(forKey: lastKey(host, label)) == nil ? nil : Date(timeIntervalSince1970: d.double(forKey: lastKey(host, label)))
    }

    /// Hands the account's key to the script. Nil on success, else a message (never with the key in it).
    static func activate(host: String, label: String, secrets: SecretStore = KeychainSecrets(), _ d: UserDefaults = .standard) async -> String? {
        guard let key = key(host: host, label: label, secrets: secrets) else {
            return L("The key of this account is not in the keychain any more.", "Der Schlüssel dieses Kontos ist nicht mehr im Schlüsselbund.")
        }
        do {
            _ = try await Tool.run([host, "set-key"], stdin: key, timeout: 60)
            markActive(host: host, label: label, d)
            await PhoneLinkModel.shared.pushIfOn()
            // Another account is another login: the "in use for N days" count starts again for this host.
            TokenAge.save(TokenAge.update(TokenAge.reset(TokenAge.load(), id: host), signedIn: [host: true]))
            return nil
        } catch {
            return LogTools.maskSecrets(error.localizedDescription.replacingOccurrences(of: key, with: "…"))
        }
    }
}

/// One team as `deploys vercel team --list` prints it.
struct VercelTeam: Decodable, Equatable, Identifiable {
    let id: String
    let slug: String?
    let name: String?
    let current: Bool
    var title: String { name ?? slug ?? id }
}

/// Which Vercel team the list and the deploys act on. Shown only when the login has more than one.
struct VercelTeamMenu: View {
    @ObservedObject var store: Store
    @State private var teams: [VercelTeam] = []
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if teams.count > 1 {
                Menu {
                    ForEach(teams) { t in
                        Button { Task { await choose(t) } } label: {
                            if t.current { Label(t.title, systemImage: "checkmark") } else { Text(t.title) }
                        }
                    }
                } label: {
                    if let t = teams.first(where: \.current) { Text(L("Team: \(t.title)", "Team: \(t.title)")) }
                    else { Text(L("Choose a team …", "Team wählen …")) }
                }
                .fixedSize()
                .disabled(busy)
            }
            if let m = message { ErrorText(m) }
        }
        .task { await read() }
    }

    /// A login without teams, or none at all, shows no menu; the list itself says what is wrong then.
    private func read() async {
        do { teams = try await Tool.json(["vercel", "team", "--list", "--json"], as: [VercelTeam].self, timeout: 60) }
        catch { teams = []; Log.write("vercel teams: \(error.localizedDescription)") }
    }

    private func choose(_ t: VercelTeam) async {
        guard !busy, !t.current else { return }
        busy = true; defer { busy = false }
        guard await OwnerCheck.confirm(L("switch the Vercel team to \(t.title)", "das Vercel-Team auf \(t.title) umschalten")) else { return }
        message = nil
        do { _ = try await Tool.run(["vercel", "team", t.id], timeout: 60) }
        catch { message = error.localizedDescription; return }
        await read()
        if let p = Platform.allCases.first(where: { $0.cli == "vercel" }) { await store.load(p, fresh: true) }
    }
}

/// What the accounts card shows of one host. Read once, not while the card draws: a locked or slow keychain would stall the window.
struct AccountsSnapshot {
    var names: [String] = []
    var active: String?
    var stale: String?
    var lastActive: [String: Date] = [:]
    /// Accounts whose key the keychain does not hold any more.
    var keyMissing: Set<String> = []
    /// Days the active account's key is in use (the age is recorded per host); nil when unknown.
    var keyDays: Int?

    static func read(hosts: [String], _ d: UserDefaults = .standard, seen: [String: Double] = TokenAge.load(), now: Date = Date(),
                     hasKey: (String, String) -> Bool = { KeychainSecrets().exists(service: $0, account: $1) }) -> [String: AccountsSnapshot] {
        var out: [String: AccountsSnapshot] = [:]
        for h in hosts {
            var s = AccountsSnapshot(names: Accounts.names(h, d), active: Accounts.active(h, d), stale: Accounts.stale(h, d))
            for n in s.names {
                s.lastActive[n] = Accounts.lastActive(host: h, label: n, d)
                if !hasKey(Accounts.service(h), n) { s.keyMissing.insert(n) }
            }
            s.keyDays = TokenAge.days(seen, id: h, now: now)
            out[h] = s
        }
        return out
    }
}

/// In Settings → Platforms: the accounts of each host that works with a key, and the switch.
struct AccountsCard: View {
    @ObservedObject var store: Store
    @State private var host = ""
    @State private var label = ""
    @State private var key = ""
    @State private var message: String?
    @State private var tick = 0
    @State private var snapshots: [String: AccountsSnapshot] = [:]
    @State private var removing: RemoveAsk?
    @State private var renaming: RemoveAsk?
    @State private var newName = ""
    @State private var switching: String?
    @State private var switched: String?
    @FocusState private var nameFocus: Bool
    struct RemoveAsk: Identifiable { let host: String, label: String; var id: String { host + "/" + label } }

    private var hosts: [ProviderInfo] { store.enabledProviders }

    var body: some View {
        if !hosts.isEmpty {
            Section(L("Accounts", "Konten")) {
                ForEach(hosts) { h in
                    let shown = snapshots[h.id] ?? AccountsSnapshot()
                    let names = shown.names, active = shown.active
                    VStack(alignment: .leading, spacing: 4) {
                        Text(h.label).font(.callout.weight(.semibold))
                        if h.id == "vercel" { VercelTeamMenu(store: store) }
                        if h.id == "vercel" {
                            Text(L("A switched account’s token replaces the Vercel CLI login.", "Das Token eines gewählten Kontos ersetzt die Anmeldung der Vercel-CLI."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let gone = shown.stale {
                            Text(L("The key of the removed account \(gone) is still in use until you switch to another one.",
                                   "Der Schlüssel des entfernten Kontos \(gone) wird weiter genutzt, bis du zu einem anderen wechselst."))
                                .font(.caption).foregroundStyle(Color.warningText)
                        }
                        ForEach(names, id: \.self) { n in
                            HStack {
                                Image(systemName: n == active ? "checkmark.circle.fill" : "circle").foregroundStyle(n == active ? Color.good : Color.secondary).accessibilityHidden(true)
                                Text(n)
                                    // The check mark is hidden from VoiceOver: say "active" in words.
                                    .accessibilityValue(n == active ? L("active", "aktiv") : "")
                                // The age is recorded per host, so it is the active account's key that it describes.
                                if n == active, let days = shown.keyDays {
                                    Text(days == 1 ? L("key in use for 1 day", "Schlüssel seit 1 Tag genutzt") : L("key in use for \(days) days", "Schlüssel seit \(days) Tagen genutzt"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if n != active, let last = shown.lastActive[n] {
                                    Text(L("last active \(uiDate(last))", "zuletzt aktiv \(uiDate(last))"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                // The name is kept in the app's settings, the key in the keychain: after a keychain reset only the name is left.
                                if shown.keyMissing.contains(n) {
                                    Text(L("key missing: remove and add again", "Schlüssel fehlt: entfernen und neu hinzufügen")).font(.caption).foregroundStyle(Color.warningText)
                                }
                                Spacer()
                                if n != active {
                                    if switching == h.id + "/" + n { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                                    Button(L("Switch", "Wechseln")) {
                                        // One switch at a time: a second click while the script still tries the key does nothing.
                                        guard switching == nil else { return }
                                        switching = h.id + "/" + n
                                        Task { defer { switching = nil }
                                            guard await OwnerCheck.confirm(L("switch the \(h.id) account to \(n)", "das \(h.id)-Konto auf \(n) umschalten")) else { return }
                                            message = await Accounts.activate(host: h.id, label: n); tick += 1; switched = nil
                                            if message == nil, let p = Platform.allCases.first(where: { $0.cli == h.id }) {
                                                await store.load(p, fresh: true)
                                                // Said after the new account answered: what it shows, not only that the key changed.
                                                // Only a read that finished for this account counts; otherwise the list is still the old account's.
                                                if store.lastLoadError[p] == nil, store.loadError[p] == nil, store.listAccount[p] == n {
                                                    let count = store.items[p]?.count ?? 0
                                                    switched = L("Now using \(n) on \(h.label): \(count) projects read.", "Jetzt \(n) bei \(h.label): \(count) Projekte gelesen.")
                                                } else {
                                                    let why = store.lastLoadError[p]?.message ?? store.loadError[p] ?? L("no answer yet", "noch keine Antwort")
                                                    switched = L("Key switched to \(n) on \(h.label), projects not loaded yet: \(why)", "Schlüssel auf \(n) bei \(h.label) gewechselt, Projekte noch nicht geladen: \(why)")
                                                }
                                            } }
                                    }
                                    .disabled(switching != nil)
                                }
                                Button { newName = n; renaming = RemoveAsk(host: h.id, label: n) } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless).accessibilityLabel(L("Rename account \(n)", "Konto \(n) umbenennen"))
                                    .help(L("Rename; the key stays in the keychain", "Umbenennen; der Schlüssel bleibt im Schlüsselbund"))
                                Button(role: .destructive) { removing = RemoveAsk(host: h.id, label: n) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).accessibilityLabel(L("Remove account \(n)", "Konto \(n) entfernen"))
                            }
                            // .contain, not .combine: the Switch and trash buttons stay reachable one by one with VoiceOver.
                            .accessibilityElement(children: .contain)
                            .accessibilityValue(n == active ? L("active", "aktiv") : "")
                        }
                        if host == h.id {
                            TextField(L("Name, e.g. Work", "Name, z. B. Arbeit"), text: $label)
                                .focused($nameFocus)
                                .onAppear { nameFocus = true }
                                .onSubmit { save(h.id) }
                            SecureField(L("API key (saved in the keychain only)", "API-Schlüssel (nur im Schlüsselbund)"), text: $key)
                                .onSubmit { save(h.id) }
                            HStack {
                                Button(L("Save account", "Konto speichern")) { save(h.id) }
                                Button(L("Cancel", "Abbrechen")) { host = ""; label = ""; key = "" }
                            }
                        } else {
                            // A name or key typed for another host must never be saved under this one.
                            Button(L("Add an account …", "Konto hinzufügen …")) { label = ""; key = ""; message = nil; host = h.id }.buttonStyle(.link)
                        }
                    }
                    .id(tick)
                }
                if let m = message { ErrorText(m) }
                else if let ok = switched { Text(ok).font(.caption).foregroundStyle(.secondary) }
                Text(L("Keys stay in the macOS keychain. Switching saves the key for the script, which tries it first.",
                       "Schlüssel bleiben im macOS-Schlüsselbund. Beim Wechsel wird der Schlüssel fürs Skript gespeichert; es prüft ihn zuerst."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Again after every change made here (tick); the keychain is asked off the main thread.
            .task(id: hosts.map(\.id).joined(separator: ",") + "/\(tick)") {
                let ids = hosts.map(\.id)
                let read = await Task.detached { AccountsSnapshot.read(hosts: ids) }.value
                if !Task.isCancelled { snapshots = read }
            }
            .alert(L("Rename account", "Konto umbenennen"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { r in
                TextField(L("Name", "Name"), text: $newName)
                Button(L("Rename", "Umbenennen")) {
                    if let why = Accounts.renameProblem(host: r.host, from: r.label, to: newName) { message = why }
                    else if Accounts.rename(host: r.host, from: r.label, to: newName) { message = nil; tick += 1 }
                    else { message = L("The key could not be moved to the new name; nothing was changed.", "Der Schlüssel ließ sich nicht auf den neuen Namen übertragen; nichts wurde geändert.") }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { r in Text(L("The key stays in the keychain; you do not need to enter it again.", "Der Schlüssel bleibt im Schlüsselbund; du musst ihn nicht neu eingeben.")) }
            .confirmationDialog(L("Remove this account?", "Dieses Konto entfernen?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { r in
                Button(L("Remove \(r.label)", "\(r.label) entfernen"), role: .destructive) {
                    Task {
                        guard await OwnerCheck.confirm(L("remove the \(r.host) account \(r.label)", "das \(r.host)-Konto \(r.label) entfernen")) else { return }
                        if !Accounts.remove(host: r.host, label: r.label) {
                            message = L("The keychain did not delete the key of \(r.label): ", "Der Schlüsselbund hat den Schlüssel von \(r.label) nicht gelöscht: ") + (KeychainSecrets.lastFailure ?? "")
                        }
                        tick += 1
                    }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: { r in
                Text(L("The key of \(r.label) is deleted from the keychain and cannot be restored. A key the script already uses stays active there until you switch to another account.",
                       "Der Schlüssel von \(r.label) wird aus dem Schlüsselbund gelöscht und lässt sich nicht wiederherstellen. Ein Schlüssel, den das Skript schon nutzt, bleibt dort aktiv, bis du auf ein anderes Konto wechselst."))
            }
        }
    }

    private func save(_ h: String) {
        KeychainSecrets.lastFailure = nil   // only a refusal of this save may show, not an old one
        if let problem = Accounts.problem(host: h, label: label, key: key) { message = problem }
        else if Accounts.add(host: h, label: label, key: key) { label = ""; key = ""; host = ""; message = nil }
        else {
            message = KeychainSecrets.lastFailure.map { L("The keychain refused the key: \($0)", "Der Schlüsselbund hat den Schlüssel abgelehnt: \($0)") }
                ?? L("The account could not be saved.", "Das Konto ließ sich nicht speichern.")
        }
        tick += 1
    }
}
