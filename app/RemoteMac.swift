// Deploy Center — the Mac side of the iPhone's remote channel (docs/REMOTE.md): looks every 5 seconds for `cmd.<id>` items in
// iCloud Keychain, hands each to `deploys remote exec --json` (which checks it and runs a fixed command) and writes `ack.<id>`.
// Pairing requests (`pair.<device>`) wait here for a click on the fingerprint. Nothing runs without a paired phone's signature.

import SwiftUI
import AppKit

@MainActor
final class RemoteModel: ObservableObject {
    static let shared = RemoteModel()

    struct Pair: Identifiable, Equatable { let dev: String; let name: String; let pem: String; let fingerprint: String; var id: String { dev } }
    struct Device: Identifiable, Equatable, Decodable { let id: String; let name: String; let fingerprint: String; let seq: Int }

    @Published var pending: [Pair] = []
    @Published var devices: [Device] = []
    @Published var classes: [String: Bool] = [:]
    /// {mac, bcast}: what the phone needs to wake this Mac (Wake-on-LAN), from `deploys mac wolinfo`.
    private var wol: [String: String] = [:]
    @Published var lastPoll: Date?
    @Published var problem: String?

    /// The channel runs with the iPhone link on (Settings → iPhone): the same iCloud Keychain group.
    var on: Bool { UserDefaults.standard.bool(forKey: "phoneLink") && PhoneLink.group != nil }
    private var task: Task<Void, Never>?
    private var handled = Set<String>()
    private var running = Set<String>()
    private var stateWritten = Date.distantPast
    private var cleanedAt = Date.distantPast

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
            }
        }
    }

    /// One round: answer new commands (oldest first, started one after the other so their numbers stay in order), list pairing
    /// requests, clean what is a day old, and say now and then that this Mac is there.
    func poll() async {
        guard on else { return }
        lastPoll = Date()
        // One look at the keychain per round, off the main thread: securityd can be slow on a busy Mac.
        let all = await Task.detached { PhoneLink.channelItems(prefix: "") }.value
        for item in all where item.account.hasPrefix("cmd.") {
            let id = String(item.account.dropFirst(4))
            guard !handled.contains(id) else { continue }
            // Handled only once the command was read, or an answer to it exists: a read that fails now is tried again.
            if PhoneLink.readItem("ack." + id) != nil { handled.insert(id); continue }
            guard let data = PhoneLink.readItem(item.account) else { continue }
            handled.insert(id)
            await start(id: id, item: data)
        }
        for item in all where item.account.hasPrefix(TalkSay.prefix) { HeadphonePhone.shared.take(item.account) }
        let asking = Self.pairs(all.filter { $0.account.hasPrefix("pair.") }.compactMap { PhoneLink.readItem($0.account) }, known: Set(devices.map(\.id)))
        if asking != pending {
            // A request only shows in Settings: say so, and a click opens them.
            for p in asking where !pending.contains(where: { $0.dev == p.dev }) {
                Notify.remind(L("\(p.name) wants to pair", "\(p.name) möchte sich koppeln"),
                              L("Compare the fingerprint in Settings, then pair or decline.", "Vergleiche den Fingerabdruck in den Einstellungen, dann koppeln oder ablehnen."),
                              id: "pair-" + p.dev)
            }
            pending = asking
        }
        if Date().timeIntervalSince(cleanedAt) >= 3600 { cleanedAt = Date(); clean(all) }
        if Date().timeIntervalSince(stateWritten) >= 120 { await refresh(); writeState() }
    }

    /// Commands that can run for minutes. The ones after them ("panic", stopping a session) must not wait that long: they
    /// would expire.
    nonisolated static let longVerbs: Set<String> = ["shell.run", "deploy", "rollback", "prs.run", "sim.test"]

    /// Runs one command and returns once the next may start: at its end, or for a long one already when
    /// `deploys remote exec` has booked its number (it refuses a number below the last one as a replay).
    private func start(id: String, item: Data) async {
        if Self.othersCommand(String(decoding: item, as: UTF8.self), dir: RemoteScreen.dir) { return }
        guard let c = String(data: item, encoding: .utf8).flatMap(Self.verb(of:)), Self.longVerbs.contains(c.verb), Self.validDev(c.dev), let seq = c.seq else {
            await run(id: id, item: item); return
        }
        running.insert(id)
        Task { await run(id: id, item: item); running.remove(id) }
        let file = URL(fileURLWithPath: RemoteScreen.dir + "/devices/\(c.dev).json")
        while running.contains(id), !Self.booked(seq, device: try? Data(contentsOf: file)) {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// The command of a phone this Mac never paired with: maybe another Mac's, which reads the same Keychain items. Not even
    /// "accepted" or "unknown device" is written then, or our answer would keep that Mac from running it.
    nonisolated static func othersCommand(_ envelope: String, dir: String) -> Bool {
        guard let c = verb(of: envelope) else { return false }
        return !validDev(c.dev) || !FileManager.default.fileExists(atPath: dir + "/devices/\(c.dev).json")
    }

    /// Whether the paired phone's file says that this number is used up.
    nonisolated static func booked(_ seq: Int, device: Data?) -> Bool {
        guard let device, let o = try? JSONSerialization.jsonObject(with: device) as? [String: Any], let last = o["seq"] as? Int else { return false }
        return last >= seq
    }

    private func run(id: String, item: Data) async {
        writeAck(id, ["id": id, "state": "accepted"])
        guard let text = String(data: item, encoding: .utf8), item.count < 16_000 else {
            writeAck(id, ["id": id, "state": "rejected", "reason": "not an envelope"]); return
        }
        do {
            let out = try await Tool.run(["remote", "exec", "--json"], stdin: text, timeout: 300)
            if let o = try? JSONSerialization.jsonObject(with: out) as? [String: Any] {
                writeAck(id, o)
                if o["state"] as? String == "done", let v = Self.verb(of: text) {
                    if v.verb == "screen.open" { await RemoteScreen.shared.open(dev: v.dev) } else if v.verb == "screen.close" { await RemoteScreen.shared.stop("ended from the iPhone") }
                    else if v.verb == "talk.open" { await HeadphonePhone.shared.start(id: id, dev: v.dev, key: v.args["key"]) } else if v.verb == "talk.close" { HeadphonePhone.shared.close() }
                    else if v.verb == "video.export", let cut = v.args["cut"] { VideoPhone.shared.export(cut) }
                }
            }
            else { writeAck(id, ["id": id, "state": "failed", "reason": "no answer"]) }
        } catch {
            writeAck(id, ["id": id, "state": "failed", "reason": String((error as? ToolError)?.message ?? "error").prefix(300)])
        }
    }

    /// The verb, device and number an envelope names. Nothing is checked here: act on it only once `deploys remote exec`
    /// has accepted the envelope (the signature is checked there).
    nonisolated static func verb(of envelope: String) -> (verb: String, dev: String, args: [String: String], seq: Int?)? {
        guard let e = try? JSONSerialization.jsonObject(with: Data(envelope.utf8)) as? [String: Any], let c = e["c"] as? String,
              let o = try? JSONSerialization.jsonObject(with: Data(c.utf8)) as? [String: Any], let v = o["verb"] as? String, let d = o["dev"] as? String else { return nil }
        return (v, d, o["args"] as? [String: String] ?? [:], o["seq"] as? Int)
    }

    private func writeAck(_ id: String, _ o: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        let s = PhoneLink.writeItem("ack." + id, d, label: "Deploy Center: answer for the iPhone")
        if s != errSecSuccess { Log.write("remote: ack write \(s)") }
    }

    /// Items older than a day go: commands, answers and pairing requests nobody answered.
    private func clean(_ items: [PhoneLink.ChannelItem]) {
        let old = Date().addingTimeInterval(-86400)
        for i in items where i.modified < old && ["cmd.", "ack.", "pair.", TalkSay.prefix].contains(where: i.account.hasPrefix) { PhoneLink.deleteItem(i.account) }
        if handled.count > 2000 { handled.removeAll() }
    }

    /// The phone shows "Mac last seen" from this item; it also says which classes are on.
    func writeState() {
        guard on else { return }
        stateWritten = Date()
        var o: [String: Any] = ["v": 1, "at": Int(Date().timeIntervalSince1970), "classes": classes, "wol": wol]
        // Names of cuts only when the person lets the phone have files.
        if classes["files"] == true { o["video"] = VideoPhone.shared.cuts }
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) { PhoneLink.writeItem("remote.state", d, label: "Deploy Center: Mac state for the iPhone") }
    }

    func refresh() async {
        if wol.isEmpty, let d = try? await Tool.run(["mac", "wolinfo"], timeout: 20), let r = try? JSONDecoder().decode([String: String].self, from: d) { wol = r }
        if let d = try? await Tool.run(["remote", "devices", "--json"], timeout: 20), let r = try? JSONDecoder().decode([Device].self, from: d) { devices = r }
        if let d = try? await Tool.run(["remote", "classes", "--json"], timeout: 20), let r = try? JSONDecoder().decode([String: Bool].self, from: d) { classes = r }
    }

    /// The pairing requests of phones this Mac does not know: {"dev","name","pem"} with the fingerprint worked out here, not taken from the phone.
    nonisolated static func pairs(_ items: [Data], known: Set<String>) -> [Pair] {
        items.compactMap { d in
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: String], let dev = o["dev"], let pem = o["pem"],
                  validDev(dev), !known.contains(dev),
                  let fp = try? RemoteKey.fingerprint(pem: pem) else { return nil }
            return Pair(dev: dev, name: cleanName(o["name"] ?? dev), pem: pem, fingerprint: fp)
        }
    }
    /// A device id as `deploys remote` takes it: safe in a file name.
    nonisolated static func validDev(_ dev: String) -> Bool { dev.range(of: "^[A-Za-z0-9][A-Za-z0-9-]{0,63}$", options: .regularExpression) != nil }
    nonisolated static func cleanName(_ s: String) -> String {
        let t = String(s.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.prefix(60).map(Character.init)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "iPhone" : t
    }

    /// The person compared the fingerprint with the phone and clicked Pair.
    func confirm(_ p: Pair) async {
        do {
            _ = try await Tool.run(["remote", "pair", p.dev, "--name", p.name, "--fingerprint", p.fingerprint], stdin: p.pem, timeout: 30)
            PhoneLink.deleteItem("pair." + p.dev); Notify.remove("pair-" + p.dev); problem = nil
        } catch { problem = (error as? ToolError)?.message ?? "error" }
        await refresh(); pending.removeAll { $0.dev == p.dev }
    }
    func reject(_ p: Pair) { PhoneLink.deleteItem("pair." + p.dev); Notify.remove("pair-" + p.dev); pending.removeAll { $0.dev == p.dev } }
    func unpair(_ d: Device) async {
        do { _ = try await Tool.run(["remote", "unpair", d.id], timeout: 20); problem = nil }
        catch { problem = L("Removing failed: \(d.name) still has access.", "Entfernen gescheitert: \(d.name) hat weiter Zugriff.") + " " + ((error as? ToolError)?.message ?? "error") }
        await refresh()
    }
    func setClass(_ c: String, on v: Bool, confirmed: Bool = false) async {
        do { _ = try await Tool.run(["remote", "classes", "set", c, v ? "on" : "off"] + (confirmed ? ["--yes"] : []), timeout: 20); problem = nil }
        catch { problem = L("The change failed: the iPhone's rights are as before.", "Änderung gescheitert: Die Rechte des iPhones sind wie vorher.") + " " + ((error as? ToolError)?.message ?? "error") }
        await refresh()
    }
}

struct RemoteSettings: View {
    @ObservedObject private var m = RemoteModel.shared
    private let order = ["read", "session", "ops", "live", "shell", "screen", "control", "mac", "power", "files", "panic"]
    @State private var askShell = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("The iPhone app can ask this Mac to run fixed Deploy Center commands. Every command is signed by the phone and checked here again. Needs the iPhone link above.",
                       "Die iPhone-App kann diesen Mac bitten, feste Deploy-Center-Befehle auszuführen. Jeder Befehl ist vom iPhone signiert und wird hier noch einmal geprüft. Braucht die iPhone-Verbindung oben.")).font(.callout).foregroundStyle(.secondary)
                ForEach(m.pending) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("\(p.name) wants to pair", "\(p.name) möchte sich koppeln")).font(.headline)
                        Text(L("Compare this fingerprint with the one on the iPhone. Pair only if they are the same.",
                               "Vergleiche diesen Fingerabdruck mit dem auf dem iPhone. Koppeln nur, wenn beide gleich sind.")).font(.caption)
                        Text(p.fingerprint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        HStack {
                            Button(L("Pair", "Koppeln")) { Task { await m.confirm(p) } }.buttonStyle(.borderedProminent)
                            Button(L("Decline", "Ablehnen")) { m.reject(p) }
                        }
                    }.padding(8).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                if let e = m.problem { Text(e).foregroundStyle(.red).font(.caption) }
                Text(L("Paired iPhones", "Gekoppelte iPhones")).font(.subheadline.bold())
                if m.devices.isEmpty { Text(L("None yet. Start pairing in the iPhone app.", "Noch keins. Starte die Kopplung in der iPhone-App.")).font(.caption).foregroundStyle(.secondary) }
                ForEach(m.devices) { d in
                    HStack { VStack(alignment: .leading) { Text(d.name); Text(d.fingerprint).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                        Spacer(); Button(L("Remove", "Entfernen"), role: .destructive) { Task { await m.unpair(d) } } }
                }
                Text(L("What the iPhone may do", "Was das iPhone darf")).font(.subheadline.bold())
                ForEach(order, id: \.self) { c in
                    Toggle(isOn: Binding(get: { m.classes[c] ?? !["live", "shell", "screen", "control", "mac", "power", "files"].contains(c) }, set: { v in if c == "shell" && v { askShell = true } else { Task { await m.setClass(c, on: v) } } })) {
                        VStack(alignment: .leading) { Text(Self.title(c)); Text(Self.detail(c)).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }.padding(6)
        } label: { Text(L("Remote control from the iPhone", "Fernsteuerung vom iPhone")).font(.headline) }
        .task { await m.refresh() }
        .confirmationDialog(L("Allow free commands from the iPhone?", "Freie Befehle vom iPhone erlauben?"), isPresented: $askShell, titleVisibility: .visible) {
            Button(L("Allow", "Erlauben"), role: .destructive) { Task { await m.setClass("shell", on: true, confirmed: true) } }
        } message: { Text(L("The iPhone can then run any command on this Mac as you, after Face ID on the phone. Each one is in the journal. Turn this on only if you trust the iPhone.",
                            "Das iPhone kann dann jeden Befehl auf diesem Mac als du ausführen, nach Face ID am iPhone. Jeder steht im Journal. Schalte das nur ein, wenn du dem iPhone traust.")) }
    }

    static func title(_ c: String) -> String {
        switch c {
        case "read": return L("Look (status, lists)", "Ansehen (Status, Listen)")
        case "session": return L("Claude sessions (read, message, stop)", "Claude-Sessions (ansehen, Nachricht, stoppen)")
        case "ops": return L("Operations (merge PRs, speed mode, autofix)", "Betrieb (PRs mergen, Speed-Modus, Autofix)")
        case "shell": return L("Free commands (a terminal on the iPhone)", "Freie Befehle (ein Terminal am iPhone)")
        case "screen": return L("Share the screen (the iPhone watches this Mac)", "Bildschirm teilen (das iPhone sieht diesen Mac)")
        case "mac": return L("Apps, volume, brightness, Do Not Disturb, keep awake", "Apps, Lautstärke, Helligkeit, Nicht stören, Wach bleiben")
        case "power": return L("Lock, sleep, restart, shut down (the iPhone asks first)", "Sperren, Ruhezustand, Neustart, Ausschalten (das iPhone fragt vorher)")
        case "files": return L("Find files, fetch them to the iPhone, send files to the Mac (only shared folders, small files); see and export your latest video cuts to iCloud Drive", "Dateien suchen, aufs iPhone holen, auf den Mac legen (nur freigegebene Ordner, kleine Dateien); deine letzten Videoschnitte sehen und nach iCloud Drive exportieren")
        case "panic": return L("Emergency button: lock, stop all sessions, remote control off", "Notfall-Knopf: sperren, alle Sessions stoppen, Fernsteuerung aus")
        case "control": return L("Control the screen from the iPhone (mouse, keys)", "Bildschirm vom iPhone steuern (Maus, Tasten)")
        default: return L("Live (deploy and roll back)", "Live (deployen und zurückrollen)")
        }
    }
    static func detail(_ c: String) -> String {
        c == "screen" ? L("Off unless you switch it on. Only the paired phone, after Face ID, on your network or Tailscale; 30 minutes at most; a notice in the menu bar. macOS asks for Screen Recording.",
                          "Aus, bis du es einschaltest. Nur das gekoppelte iPhone, nach Face ID, im eigenen Netz oder Tailscale; höchstens 30 Minuten; Hinweis in der Menüleiste. macOS fragt nach Bildschirmaufnahme.")
        : c == "control" ? L("Off unless you switch it on, and only with the screen on. Needs Accessibility for Deploy Center in System Settings.",
                           "Aus, bis du es einschaltest, und nur mit eingeschaltetem Bildschirm. Braucht Bedienungshilfen für Deploy Center in den Systemeinstellungen.")
        : c == "shell" ? L("Off unless you switch it on. Runs as you, with a time limit; every command is in the journal. Face ID on the phone for each.",
                         "Aus, bis du es einschaltest. Läuft als du, mit Zeitlimit; jeder Befehl steht im Journal. Face ID am iPhone für jeden.")
        : c == "live" ? L("Off unless you switch it on. Needs a pin, an open deploy window and no secret in the waiting lines.",
                        "Aus, bis du es einschaltest. Braucht eine Pin, ein offenes Deploy-Fenster und kein Geheimnis in den wartenden Zeilen.")
                    : L("The iPhone asks for Face ID from sessions on.", "Das iPhone verlangt ab Sessions Face ID.")
    }
}
