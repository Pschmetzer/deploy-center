// Deploy Center — Settings → iPhone: hands this Mac's keys to the iPhone app.
// Through iCloud Keychain (shared/PhoneLink.swift) when this build carries the keychain group,
// or as a QR code shown for a minute. Keys are read from where `deploys` keeps them, through
// pipes, never as arguments, and never written to the log.

import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit

@MainActor
final class PhoneLinkModel: ObservableObject {
    static let shared = PhoneLinkModel()
    @Published var lastPush: Date?
    @Published var problem: String?
    @Published var busy = false

    var on: Bool { UserDefaults.standard.bool(forKey: "phoneLink") }
    /// The saving a month from the costs (Store.savingPerMonth), handed to the phone with the keys.
    private(set) var savingPerMonth: Double?
    /// A new figure goes out with the keys; the same one writes nothing.
    func update(savingPerMonth v: Double?) {
        guard v != savingPerMonth else { return }
        savingPerMonth = v
        Task { await pushSaving() }
    }
    /// Only the figure changed: the keys already handed over are written again with it, without reading them anew
    /// (that starts `security` and `gh`). The daily hand-over picks up changed keys.
    private func pushSaving() async {
        guard on, available else { return }
        guard !busy, var keys = PhoneLink.read(), !keys.isEmpty else { await pushIfOn(); return }
        let old = keys
        keys.savingPerMonth = savingPerMonth
        guard !Self.sameKeys(old, keys) else { return }
        keys.updated = Date()
        let s = PhoneLink.write(keys)
        if s != errSecSuccess { Log.write("phone link: keychain write \(s)") }
    }
    /// Which keys the iPhone got at the last hand-over.
    @Published var sent: String?
    nonisolated static func sentLine(_ k: LinkedKeys) -> String {
        [("Vercel", k.vercel), ("Render", k.render), ("GitHub", k.github)].map { $0.0 + ($0.1.isEmpty ? " –" : " ✓") }.joined(separator: "  ")
    }
    /// One key in "What does my iPhone have?": where it comes from, how old it is, where to revoke it.
    struct KeyRow: Equatable, Identifiable {
        let name: String
        let state: String
        let revoke: URL
        var id: String { name }
    }
    /// Every provider is listed, also without a key here: a key taken over by QR code stays on the
    /// phone after it was removed from this Mac. A nil date: none saved (Vercel, GitHub) or unknown. Pure.
    nonisolated static func keyRows(hasVercel: Bool, vercel: Date?, render: Date?, github: GitHubSource, githubSaved: Date?) -> [KeyRow] {
        func saved(_ d: Date?) -> String {
            guard let d else { return L("Saved", "Gespeichert") }
            let day = d.formatted(.dateTime.day().month().year().locale(uiLocale))
            return L("Saved on \(day)", "Gesichert am \(day)")
        }
        let none = L("Not saved on this Mac", "Auf diesem Mac nicht gespeichert")
        let gh = L("From the gh CLI", "Von der gh-CLI")
        return [KeyRow(name: "Vercel", state: hasVercel ? saved(vercel) : none, revoke: URL(string: "https://vercel.com/account/tokens")!),
                KeyRow(name: "Render", state: render.map { saved($0) } ?? none, revoke: URL(string: "https://dashboard.render.com/u/settings#api-keys")!),
                KeyRow(name: "GitHub", state: github == .own ? saved(githubSaved) : github == .gh ? gh : none,
                       // The gh CLI signs in as an app; a token made for the phone is in the list of personal tokens.
                       revoke: URL(string: github == .gh ? "https://github.com/settings/applications" : "https://github.com/settings/personal-access-tokens")!)]
    }
    var available: Bool { PhoneLink.group != nil }

    /// At launch and after each change in Settings.
    /// Only when a key changed: every write carries a new date and syncs to all devices.
    func pushIfOn() async { if on && available { await push(onlyIfChanged: true) } }
    /// At launch and then once a day: keys that changed on the Mac reach the phone.
    func pushIfStale() async {
        if let t = lastPush, Date().timeIntervalSince(t) < 24 * 3600 { return }
        await pushIfOn()
    }
    /// The gh CLI's token can usually write (repo, workflow); the phone only reads. Off for a new
    /// connection; a connection made before the switch existed keeps getting it (`migrateGitHub`).
    nonisolated static let githubKey = "phoneLinkGitHub"
    /// A token made for the phone (fine-grained, read-only), in this Mac's keychain. It wins over the gh token.
    nonisolated static let githubOwnKey = "deploy-center-phone-github"
    /// The keychain names of the keys, in one place: the token made for the phone, and the Render key
    /// as the app (`deploy-center-render`) or `deploys` (`render-api-key`) keeps it.
    nonisolated static let vercelPhoneKey = "deploy-center-phone-vercel"
    nonisolated static let renderServices = ["deploy-center-render", "render-api-key"]
    enum GitHubSource: Equatable { case own, gh, none }
    /// Which GitHub token the phone gets: its own one when saved, else the gh CLI's when switched on.
    nonisolated static func githubSource(own: String?, shareGh: Bool) -> GitHubSource {
        if let own, !own.isEmpty { return .own }
        return shareGh ? .gh : .none
    }

    /// The switch was never set: on when this Mac already handed keys to the phone (a keychain entry,
    /// or the link switched on: a link made when the token always went along), off for a new one. Decided once, then it is the
    /// person's own setting.
    nonisolated static func migrateGitHub(_ d: UserDefaults = .standard, linkExists: () -> Bool) {
        guard d.object(forKey: githubKey) == nil else { return }
        d.set(linkExists(), forKey: githubKey)
    }
    /// At launch, before anyone can switch the link on: an existing link is one switched on already
    /// or with a keychain entry. A link switched on later is new and starts without the token.
    nonisolated static func migrateGitHubAtLaunch(_ d: UserDefaults = .standard) {
        migrateGitHub(d, linkExists: { d.bool(forKey: "phoneLink") || PhoneLink.read() != nil })
    }

    /// A second call while one is writing waits and runs once after it, so two writers never race for
    /// `lastPush` and `problem`.
    private var pendingPush = false
    /// True when the keys are on the phone's side (written, or already the same); false with `problem` set.
    @discardableResult
    func push(onlyIfChanged: Bool = false) async -> Bool {
        if busy { pendingPush = true; return problem == nil }
        busy = true
        defer { busy = false; if pendingPush { pendingPush = false; Task { await pushIfOn() } } }
        var keys = await Self.collect()
        // Switched off while collecting: turnOff() has removed the keys, writing now would put them back.
        guard on else { return false }
        keys.savingPerMonth = savingPerMonth
        if onlyIfChanged, !keys.isEmpty, let old = PhoneLink.read(), Self.sameKeys(old, keys) {
            if lastPush == nil { lastPush = old.updated }
            sent = Self.sentLine(old); problem = nil; return true
        }
        guard !keys.isEmpty else {
            problem = L("No Vercel token for the iPhone and no Render key on this Mac yet.",
                        "Noch kein Vercel-Token fürs iPhone und kein Render-Key auf diesem Mac.")
            return false
        }
        let s = PhoneLink.write(keys)
        if s == errSecSuccess { lastPush = Date(); sent = Self.sentLine(keys); problem = nil; return true }
        problem = L("Could not write to iCloud Keychain (error \(s)).", "Konnte nicht in den iCloud-Schlüsselbund schreiben (Fehler \(s)).")
        Log.write("phone link: keychain write \(s)")
        return false
    }

    /// The same keys, whenever they were written.
    nonisolated static func sameKeys(_ a: LinkedKeys, _ b: LinkedKeys) -> Bool {
        var a = a; a.updated = b.updated; return a == b
    }

    func turnOff() {
        let s = PhoneLink.remove()
        lastPush = nil; sent = nil; problem = nil
        // What was sent is gone: a new connection sends it again.
        PhoneFeedPhone.forget(); AutopilotPhone.forget()
        // Nothing there (or no keychain group in this build) is fine; anything else leaves the keys in iCloud.
        guard s != errSecSuccess, s != errSecItemNotFound, s != errSecMissingEntitlement else { return }
        problem = L("The keys could not be removed from iCloud Keychain (error \(s)).", "Die Schlüssel konnten nicht aus dem iCloud-Schlüsselbund gelöscht werden (Fehler \(s)).")
        Log.write("phone link: keychain delete \(s)")
    }

    /// The keys as the phone needs them. Vercel: the token made for the phone (the vercel CLI's own
    /// login is short-lived). Render: the key `deploys` uses. GitHub: the gh CLI's token, if any.
    /// A key that could not be read now stays as the phone has it.
    nonisolated static func collect() async -> LinkedKeys {
        var k = LinkedKeys()
        let old = PhoneLink.read()
        k.vercel = MacSecret.read(vercelPhoneKey).or(old?.vercel)
        let teamFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys/vercel-team")
        k.vercelTeam = ((try? String(contentsOf: teamFile, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var render = KeyRead.absent
        for service in renderServices {
            // 44: no such item.
            let r = await run("/usr/bin/security", ["find-generic-password", "-a", NSUserName(), "-s", service, "-w"], absent: [44])
            if r == .failed { render = .failed }
            // A later entry counts after a failed one only while the phone has no Render key yet.
            if case .value = r { if render != .failed || (old?.render ?? "").isEmpty { render = r }; break }
        }
        k.render = render.or(old?.render)
        // Only when asked for (Settings → iPhone): the gh token's scopes are wider than the phone needs.
        // Normally decided at launch already (`migrateGitHubAtLaunch`); here only the keychain counts.
        migrateGitHub(linkExists: { old != nil })
        var github = MacSecret.read(githubOwnKey)
        if github != .failed, githubSource(own: github.or(nil), shareGh: UserDefaults.standard.bool(forKey: githubKey)) == .gh {
            // 1: gh is not signed in, 127: there is no gh.
            github = await run("/usr/bin/env", ["gh", "auth", "token"], absent: [1, 127])
        }
        k.github = github.or(old?.github)
        k.updated = Date()
        return k
    }

    /// A key printed by a command; `.failed` also after 15 s (`gh` asking the keychain, say). No thread waits for
    /// it. Nothing is logged.
    nonisolated private static func run(_ tool: String, _ args: [String], absent: Set<Int32>) async -> KeyRead {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Tool.searchPath   // the one tool path, as for every other command
        let r = await Tool.exec(tool, args, env: env, timeout: 15)
        return .of(status: r.status, out: r.out, absent: absent)
    }
}

/// A secret of this app in the login keychain (the app created it, so reading it asks nothing).
/// What reading a key gave: the key, that there is none, or that it could not be read (a busy Mac, a locked keychain).
enum KeyRead: Equatable {
    case value(String), absent, failed

    /// What a command that prints a key gave; `absent`: its exit codes for "there is none", status nil: no answer. Pure.
    static func of(status: Int32?, out: Data, absent: Set<Int32>) -> KeyRead {
        guard let status else { return .failed }
        if absent.contains(status) { return .absent }
        guard status == 0 else { return .failed }
        let s = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? .absent : .value(s)
    }
    /// The key to hand over: after a failed read the one from before. Pure.
    func or(_ previous: String?) -> String {
        switch self {
        case .value(let s): return s
        case .absent: return ""
        case .failed: return previous ?? ""
        }
    }
}

enum MacSecret {
    private static func base(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: NSUserName()]
    }
    static func read(_ service: String) -> KeyRead {
        var q = base(service); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return .absent }
        guard status == errSecSuccess, let d = out as? Data else { return .failed }
        let s = String(decoding: d, as: UTF8.self)
        return s.isEmpty ? .absent : .value(s)
    }
    static func get(_ service: String) -> String? {
        if case .value(let s) = read(service) { return s }
        return nil
    }
    /// Updates in place (the old token stays if writing fails); an empty value deletes.
    /// True when the keychain took it.
    @discardableResult
    static func set(_ service: String, _ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { SecItemDelete(base(service) as CFDictionary); return true }
        let data = Data(v.utf8)
        var status = SecItemUpdate(base(service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base(service); add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess { Log.write("keychain: \(service) not saved (status \(status))") }
        return status == errSecSuccess
    }
}

struct PhoneLinkSettings: View {
    @ObservedObject private var link = PhoneLinkModel.shared
    @AppStorage("phoneLink") private var on = false
    @State private var vercel = ""
    @State private var hasVercel = false
    @State private var vercelSaved: Date?
    /// The token just removed, so the click can be taken back while this pane is open.
    @State private var removedVercel: String?
    @State private var checkingVercel = false
    @State private var vercelAccount: String?
    @State private var vercelRefused: String?
    @State private var qr = false
    @AppStorage(PhoneLinkModel.githubKey) private var shareGitHub = false
    @State private var github = ""
    @State private var hasGitHub = false
    @State private var githubSaved: Date?
    @State private var renderSaved: Date?
    /// The keychain refused the last token: "saved" would be the old one (IDEEN-11 217).
    @State private var keychainFailed = false
    /// Switched back off by us (nothing to hand over): the change must not run "turn off" and clear the reason.
    @State private var resettingSwitch = false
    @State private var confirmRemove = false
    @AppStorage("demoMode") private var demoMode = false

    var body: some View {
        Section {
            if keychainFailed {
                ErrorText(L("The keychain did not take the token; the old one (if any) is still there. Unlock the keychain and try again.",
                            "Das Schlüsselbund hat das Token nicht angenommen; ein altes (falls vorhanden) gilt weiter. Schlüsselbund entsperren und erneut versuchen."))
            }
            if link.available {
                Toggle(L("Connect the iPhone app (iCloud Keychain)", "Mit der iPhone-App verbinden (iCloud-Schlüsselbund)"), isOn: $on)
                    .onChange(of: on) { _, v in
                        if !v, resettingSwitch { resettingSwitch = false; return }
                        Task {
                            // Already off again: leave the switch, or the next "off" would be taken for this reset.
                            if v { if !(await link.push()), on { resettingSwitch = true; on = false } }
                            else { link.turnOff() }
                        }
                    }
            } else {
                Text(L("This build cannot use iCloud Keychain. Use the QR code below.", "Dieser Build kann den iCloud-Schlüsselbund nicht nutzen. Nimm den QR-Code weiter unten."))
                    .foregroundStyle(.secondary)
            }
            HStack {
                SecureField(hasVercel ? L("Vercel token for the iPhone: saved", "Vercel-Token fürs iPhone: gespeichert")
                                      : L("Vercel token for the iPhone", "Vercel-Token fürs iPhone"), text: $vercel)
                    .accessibilityValue(hasVercel ? L("saved", "gespeichert") : L("not saved", "nicht gespeichert"))
                if hasVercel {
                    Text(vercelSaved.map { L("Saved on \($0.formatted(.dateTime.day().month().year().locale(uiLocale)))",
                                             "Gesichert am \($0.formatted(.dateTime.day().month().year().locale(uiLocale)))") }
                         ?? L("Saved", "Gespeichert")).font(.caption).foregroundStyle(.secondary)
                }
                Button(L("Save", "Sichern")) {
                    // Vercel is asked first: a wrong token never reaches the keychain or the iPhone.
                    checkingVercel = true; vercelAccount = nil; vercelRefused = nil
                    let typed = vercel
                    Task {
                        defer { checkingVercel = false }
                        do { vercelAccount = try await VercelTokenCheck.account(typed) }
                        catch { vercelRefused = error.localizedDescription; return }
                        // The field is emptied only when the key is saved: a failed save keeps what was typed (IDEEN-12 C4).
                        keychainFailed = !MacSecret.set(PhoneLinkModel.vercelPhoneKey, typed)
                        if !keychainFailed { vercel = "" }
                        hasVercel = MacSecret.get(PhoneLinkModel.vercelPhoneKey) != nil
                        vercelSaved = KeychainAge.saved(PhoneLinkModel.vercelPhoneKey)
                        await link.pushIfOn()
                    }
                }.disabled(vercel.isEmpty || checkingVercel)
                    .accessibilityLabel(L("Save Vercel token", "Vercel-Token sichern"))
                if hasVercel {
                    Button(L("Remove", "Entfernen")) { setVercel("", undo: MacSecret.get(PhoneLinkModel.vercelPhoneKey)) }
                        .accessibilityLabel(L("Remove Vercel token", "Vercel-Token entfernen"))
                } else if let old = removedVercel {
                    Button(L("Undo", "Rückgängig")) { setVercel(old, undo: nil) }
                        .accessibilityLabel(L("Restore the removed Vercel token", "Entferntes Vercel-Token wiederherstellen"))
                }
            }
            if let who = vercelAccount { Text(L("Signed in as \(Demo.person(who) ?? who).", "Angemeldet als \(Demo.person(who) ?? who).")).font(.caption).foregroundStyle(.secondary) }
            if let why = vercelRefused { ErrorText(why) }
            Link(L("Create a Vercel token (vercel.com → Account → Tokens)", "Vercel-Token erstellen (vercel.com → Account → Tokens)"),
                 destination: URL(string: "https://vercel.com/account/tokens")!)
            HStack {
                SecureField(hasGitHub ? L("GitHub token for the iPhone: saved", "GitHub-Token fürs iPhone: gespeichert")
                                      : L("GitHub token for the iPhone (read-only)", "GitHub-Token fürs iPhone (nur lesen)"), text: $github)
                    .accessibilityValue(hasGitHub ? L("saved", "gespeichert") : L("not saved", "nicht gespeichert"))
                if hasGitHub { Text(L("Saved", "Gespeichert")).font(.caption).foregroundStyle(.secondary) }
                Button(L("Save", "Sichern")) {
                    keychainFailed = !MacSecret.set(PhoneLinkModel.githubOwnKey, github)
                    if !keychainFailed { github = "" }
                    hasGitHub = MacSecret.get(PhoneLinkModel.githubOwnKey) != nil
                    githubSaved = KeychainAge.saved(PhoneLinkModel.githubOwnKey)
                    Task { await link.pushIfOn() }
                }.disabled(github.isEmpty)
                    .accessibilityLabel(L("Save GitHub token", "GitHub-Token sichern"))
                if hasGitHub {
                    Button(L("Remove", "Entfernen")) { confirmRemove = true }
                        .accessibilityLabel(L("Remove GitHub token", "GitHub-Token entfernen"))
                }
            }
            .alert(L("Remove the GitHub token?", "GitHub-Token entfernen?"), isPresented: $confirmRemove) {
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                Button(L("Remove", "Entfernen"), role: .destructive) {
                    keychainFailed = !MacSecret.set(PhoneLinkModel.githubOwnKey, "")
                    hasGitHub = MacSecret.get(PhoneLinkModel.githubOwnKey) != nil
                    githubSaved = KeychainAge.saved(PhoneLinkModel.githubOwnKey)
                    Task { await link.pushIfOn() }
                }
            } message: {
                Text(L("The iPhone loses it on the next hand-over. You can save a token again any time.",
                       "Das iPhone verliert es bei der nächsten Übergabe. Du kannst jederzeit wieder ein Token sichern."))
            }
            .help(L("A fine-grained token with read access to Contents and Pull requests is enough; the phone only reads commits and pull requests. It is used instead of the gh CLI's token.",
                    "Ein Fine-grained-Token mit Lesezugriff auf Contents und Pull requests reicht; das iPhone liest nur Commits und Pull Requests. Es wird statt des Tokens der gh-CLI benutzt."))
            Link(L("Create a fine-grained GitHub token (github.com → Settings → Developer settings)", "Fine-grained-GitHub-Token erstellen (github.com → Settings → Developer settings)"),
                 destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
            Toggle(L("Also hand over the GitHub token of the gh CLI", "Auch das GitHub-Token der gh-CLI übergeben"), isOn: $shareGitHub)
                .onChange(of: shareGitHub) { Task { await link.pushIfOn() } }
                .disabled(hasGitHub)
                .help(L("It can usually push code and run workflows; the iPhone app only reads commits. Off, the phone shows no commit counts.",
                        "Es darf meist Code pushen und Workflows starten; die iPhone-App liest nur Commits. Aus: das iPhone zeigt keine Commit-Zahlen."))
            Button(L("Show a QR code for the iPhone …", "QR-Code fürs iPhone zeigen …")) {
                Task { if await OwnerCheck.confirm(L("show the QR code with your keys", "den QR-Code mit deinen Schlüsseln zeigen")) { qr = true } }
            }
                // Demo mode is for recordings, and the code holds every key.
                .disabled(demoMode)
                .help(demoMode ? L("Not in demo mode: the code holds your keys.", "Nicht im Demo-Modus: Der Code enthält deine Schlüssel.") : "")
            if on, link.available {
                HStack {
                    Button(L("Hand over again now", "Jetzt erneut übergeben")) { Task { await link.push() } }.disabled(link.busy)
                    if link.busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                }
            }
            Text(L("What does my iPhone have?", "Was hat mein iPhone?")).font(.subheadline.weight(.semibold))
            ForEach(PhoneLinkModel.keyRows(hasVercel: hasVercel, vercel: vercelSaved, render: renderSaved,
                                           github: PhoneLinkModel.githubSource(own: hasGitHub ? "saved" : nil, shareGh: shareGitHub),
                                           githubSaved: githubSaved)) { row in
                HStack {
                    Text(row.name)
                    Text(row.state).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Link(L("Revoke at provider", "Beim Anbieter widerrufen"), destination: row.revoke)
                        .accessibilityLabel(L("Revoke the \(row.name) key at the provider", "\(row.name)-Schlüssel beim Anbieter widerrufen"))
                }
            }
            if let p = link.problem { ErrorText(p) }
            else if on, let t = link.lastPush {
                // A clock of its own: "5 minutes ago" ages while the pane stays open.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(L("Handed over ", "Übergeben ") + uiRelative(t)).foregroundStyle(.secondary)
                }
                if let sent = link.sent { Text(sent).font(.caption).foregroundStyle(.secondary) }
            }
        } header: { Text("iPhone") } footer: {
            Text(L("The iPhone app gets the keys of this Mac: the Vercel token above, the Render key and a GitHub token: the read-only one saved above or, if you turn it on, the gh CLI's (its scopes are wide). With iCloud Keychain they reach every device signed in with your Apple ID, end-to-end encrypted; there is no server of ours. Turning it off removes them there too, but not keys taken over by QR code: those stay valid until you replace the token itself (new Vercel token, new Render key). Render has no limited keys: the Render key can do everything your Render account can.",
                   "Die iPhone-App bekommt die Schlüssel dieses Macs: das Vercel-Token oben, den Render-Key und ein GitHub-Token: das oben gesicherte Nur-Lese-Token oder, wenn eingeschaltet, das der gh-CLI (es darf viel). Mit dem iCloud-Schlüsselbund kommen sie auf jedes Gerät mit deiner Apple-ID, Ende-zu-Ende-verschlüsselt; es gibt keinen Server von uns. Ausschalten entfernt sie dort auch, nicht aber per QR-Code übernommene Schlüssel: die bleiben gültig, bis du das Token selbst ersetzt (neues Vercel-Token, neuer Render-Key). Render kennt keine eingeschränkten Schlüssel: Der Render-Key darf alles, was dein Render-Konto darf."))
        }
        .sheet(isPresented: $qr) { PhoneQRSheet() }
        // The keychain is asked when the pane appears, not on every redraw of the settings.
        .onAppear {
            hasVercel = MacSecret.get(PhoneLinkModel.vercelPhoneKey) != nil
            vercelSaved = KeychainAge.saved(PhoneLinkModel.vercelPhoneKey)
            hasGitHub = MacSecret.get(PhoneLinkModel.githubOwnKey) != nil
            githubSaved = KeychainAge.saved(PhoneLinkModel.githubOwnKey)
            renderSaved = PhoneLinkModel.renderServices.compactMap(KeychainAge.saved).first
        }
    }

    private func setVercel(_ token: String, undo: String?) {
        keychainFailed = !MacSecret.set(PhoneLinkModel.vercelPhoneKey, token)
        hasVercel = MacSecret.get(PhoneLinkModel.vercelPhoneKey) != nil
        vercelSaved = KeychainAge.saved(PhoneLinkModel.vercelPhoneKey)
        if !keychainFailed { removedVercel = undo }
        Task { await link.pushIfOn() }
    }
}

/// The keys as a QR code, for one minute. The phone scans it in the app (Settings → Connect to the Mac).
struct PhoneQRSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var image: NSImage?
    @State private var empty = false
    /// The code held too much for a QR code: said, not an endless spinner (IDEEN-11 181).
    @State private var tooLong = false
    @State private var left = 60
    /// The code is covered while Deploy Center is not the front app (someone else may look).
    @State private var inactive = false
    /// The same code as text, for "Copy code" (a phone without a camera pastes it).
    @State private var code = ""
    @State private var copied = false
    /// The keys behind the code, kept to make a fresh code when the minute is extended.
    @State private var keys: LinkedKeys?
    /// What is typed, and the password the code on screen is locked with (empty: not locked). Never stored.
    @State private var typed = ""
    @State private var password = ""
    @AppStorage("demoMode") private var demoMode = false

    /// A new code with a new time and id: the phone refuses a code older than `PhoneLink.qrMaxAge`,
    /// so extending the minute on the old one would show a code the phone no longer takes (IDEEN-12 C1).
    private func renew() {
        guard var k = keys else { return }
        let old = code
        k.updated = Date(); k.once = UUID().uuidString
        let text = (password.isEmpty ? PhoneLink.qrText(k) : PhoneLink.qrText(k, password: password)) ?? ""
        guard !text.isEmpty, let img = PhoneQRSheet.make(text) else { return }
        keys = k; code = text; image = img; left = 60
        Self.clearClipboard(old); copied = false
    }

    /// Locks the code with a password, which the iPhone then asks for: a photo of the screen holds no key.
    @ViewBuilder private var lockRow: some View {
        if password.isEmpty {
            HStack {
                SecureField(L("Password (at least \(PhoneLink.qrMinPassword))", "Passwort (mind. \(PhoneLink.qrMinPassword))"), text: $typed)
                    .textFieldStyle(.roundedBorder).onSubmit(lock)
                    .accessibilityLabel(L("Password to lock the code with", "Passwort, mit dem der Code gesperrt wird"))
                Button(L("Lock code", "Code sperren"), action: lock).disabled(typed.count < PhoneLink.qrMinPassword)
            }
            .frame(width: 300)
            .help(L("Optional: the iPhone asks for the same password after the scan. It needs the current iPhone app.",
                    "Optional: Das iPhone fragt nach dem Scan nach demselben Passwort. Es braucht die aktuelle iPhone-App."))
        } else {
            Label(L("Locked: type the password on the iPhone.", "Gesperrt: Tippe das Passwort am iPhone ein."), systemImage: "lock.fill")
                .font(.callout)
        }
    }

    private func lock() {
        guard typed.count >= PhoneLink.qrMinPassword else { return }
        password = typed; typed = ""
        renew()
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(L("Scan with the iPhone app", "Mit der iPhone-App scannen")).font(.headline)
            if let image {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 260, height: 260)
                    .blur(radius: inactive ? 18 : 0)
                    .accessibilityHidden(inactive)
                    .overlay { if inactive { Text(L("Hidden while Deploy Center is in the background", "Verdeckt, solange Deploy Center im Hintergrund ist")).font(.caption).multilineTextAlignment(.center).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)) } }
                    .accessibilityLabel(L("QR code with your keys – show it to no one", "QR-Code mit deinen Schlüsseln – zeig ihn niemandem"))
                Text(L("Deploy Center on the iPhone → Connect to the Mac → Scan the code. This code holds your keys: show it to no one. It closes in \(left) s.",
                       "Deploy Center auf dem iPhone → Mit dem Mac verbinden → Code scannen. Dieser Code enthält deine Schlüssel: zeig ihn niemandem. Er schließt in \(left) s."))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 300)
                // The same four words show on the iPhone after the scan: equal words, the phone read this code (IDEEN-74 F478, F480).
                if !code.isEmpty {
                    Text(L("Check words: ", "Prüfwörter: ") + CheckWords.text(digest: Array(CryptoKit.SHA256.hash(data: Data(code.utf8)))))
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .help(L("The iPhone shows the same words after the scan.", "Das iPhone zeigt nach dem Scan dieselben Wörter."))
                }
                lockRow
                if left <= 10 {
                    // The last seconds: a bar you can see, and a way to keep the code.
                    ProgressView(value: Double(left), total: 10).frame(width: 260)
                        .accessibilityLabel(L("Time left", "Restzeit")).accessibilityValue("\(left) s")
                    Button(L("Extend by a minute", "Um eine Minute verlängern")) { renew() }
                }
            } else if empty {
                Text(L("No keys to hand over yet: save a Vercel token for the iPhone or set up Render first.",
                       "Noch keine Schlüssel zum Übergeben: zuerst ein Vercel-Token fürs iPhone sichern oder Render einrichten."))
                    .frame(width: 300)
            } else if tooLong {
                Text(L("The keys do not fit into one QR code. Hand them over with iCloud Keychain in Settings instead.",
                       "Die Schlüssel passen nicht in einen QR-Code. Nimm in den Einstellungen den iCloud-Schlüsselbund."))
                    .frame(width: 300)
            } else { ProgressView().accessibilityLabel(L("Loading", "Lädt")) }
            HStack {
                if image != nil {
                    // Universal Clipboard takes it to the iPhone; it is cleared again when the code closes.
                    Button(copied ? L("Copied", "Kopiert") : L("Copy code", "Code kopieren")) {
                        // Clipboard managers that honour the marker do not keep the keys in their history.
                        Pasteboard.copy(code, concealed: true)
                        copied = true
                        // Not only when the sheet closes: after the time a phone accepts the code, the clipboard is empty (IDEEN-12 C2).
                        let mine = code
                        Task { try? await Task.sleep(for: .seconds(PhoneLink.qrMaxAge)); Self.clearClipboard(mine) }
                    }
                    .disabled(inactive)
                    .help(L("For the iPhone app's \"Paste code\" (Universal Clipboard). The clipboard is cleared when this closes.",
                            "Für „Code einfügen“ in der iPhone-App (Universelle Zwischenablage). Die Zwischenablage wird beim Schließen geleert."))
                }
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        // The keys must not stay on the clipboard.
        .onDisappear { Self.clearClipboard(code) }
        // Quitting with the sheet open: the code does not stay on the clipboard (IDEEN-11 215).
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in Self.clearClipboard(code) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in inactive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in inactive = false }
        // Left out of screenshots, recordings and screen sharing (as far as macOS honours it).
        .background(WindowAccessor { $0.sharingType = .none })
        // Demo mode switched on while it is open: it closes.
        .onChange(of: demoMode) { _, on in if on { dismiss() } }
        .task {
            if demoMode { dismiss(); return }
            var keys = await PhoneLinkModel.collect()
            if keys.isEmpty { empty = true; return }
            keys.savingPerMonth = PhoneLinkModel.shared.savingPerMonth
            // One id per code: a phone can refuse one it used before (a photo of the screen).
            keys.once = UUID().uuidString
            // The iPhone shows where the keys come from (IDEEN-74 F475); only in the code, never stored or logged.
            keys.from = Host.current().localizedName.map { String($0.prefix(60)) }
            self.keys = keys
            code = PhoneLink.qrText(keys) ?? ""
            image = PhoneQRSheet.make(code)
            if image == nil { tooLong = true; code = ""; return }
            // Cancelled (the sheet closed): stop, instead of 60 turns without a pause.
            while left > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                left -= 1
                if left == 30 || left == 10 {
                    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                         userInfo: [.announcement: L("The code closes in \(left) seconds", "Der Code schließt in \(left) Sekunden")])
                }
            }
            dismiss()
        }
    }

    /// Empties the clipboard if it still holds this code (and only then).
    static func clearClipboard(_ code: String) {
        guard !code.isEmpty, NSPasteboard.general.string(forType: .string) == code else { return }
        NSPasteboard.general.clearContents()
    }

    static func make(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let ci = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: ci.extent.width, height: ci.extent.height))
    }
}
