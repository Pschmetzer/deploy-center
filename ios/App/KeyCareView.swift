// Deploy Center for iPhone — "Key care" (IDEEN-74 G 510, 515, 526, 529, 545, 546, 580): the keys on this device with where
// they came from and a fingerprint, an inventory to copy for the IT, the end dates as a calendar file, a name for a new
// key, the quarterly access review with its reminder, a guided rotation, "this key might be known" and the checklist to hand the device in. The logic is in
// KeyPolicy.swift and KeyCalendar.swift. Never shows a key; nothing here starts a build, a deploy or a rollback.

import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

struct KeyCareView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.openURL) private var openURL
    @State private var rotating: PhoneStore.TokenKey = .github
    @State private var rotation: KeyPolicy.Rotation?
    @State private var suspect: PhoneStore.TokenKey?
    @State private var handIn: Set<Int> = []
    @State private var copied = false
    @State private var confirmedAt = UserDefaults.standard.object(forKey: KeyCareView.reviewKey) as? Date

    private var keys: [PhoneStore.TokenKey] { PhoneStore.TokenKey.allCases.filter { $0 != .vercelTeam } }

    static func host(_ k: PhoneStore.TokenKey) -> String { k == .github ? "GitHub" : k == .render ? "Render" : "Vercel" }

    /// Where a key is revoked: the host's list of keys.
    static func revokePage(_ k: PhoneStore.TokenKey) -> URL? {
        k == .github ? URL(string: "https://github.com/settings/tokens") : SettingsLogic.tokenPage(host(k))
    }

    var body: some View {
        List {
            inventorySection
            reviewSection
            nameSection
            rotationSection
            suspectSection
            handInSection
        }
        .navigationTitle(L("Key care", "Schlüsselpflege"))
        // A rotation left open for another host is the one to see.
        .onAppear {
            if Self.loadRotation(rotating) == nil, let k = keys.first(where: { Self.loadRotation($0) != nil }) { rotating = k }
            rotation = Self.loadRotation(rotating)
        }
        .onChange(of: rotating) { _, k in rotation = Self.loadRotation(k) }
        .confirmationDialog(L("Delete this key and revoke it?", "Diesen Schlüssel löschen und widerrufen?"),
                            isPresented: Binding(get: { suspect != nil }, set: { if !$0 { suspect = nil } }),
                            titleVisibility: .visible, presenting: suspect) { k in
            Button(L("Delete and open the host", "Löschen und Anbieter öffnen"), role: .destructive) {
                if store.dropLeakedKey(k) {
                    store.say(L("The Mac still delivers the same \(Self.host(k)) key. This device no longer uses it. Revoke it at \(Self.host(k)) and give the Mac a new one.",
                                "Der Mac liefert noch denselben \(Self.host(k))-Schlüssel. Dieses Gerät benutzt ihn nicht mehr. Widerrufe ihn bei \(Self.host(k)) und gib dem Mac einen neuen."),
                              error: true)
                }
                KeyHealth.forget(k.rawValue)
                Task { await store.reload() }
                if let u = Self.revokePage(k) { openURL(u) }
                suspect = nil
            }
        } message: { k in
            Text(L("The \(Self.host(k)) key is deleted on this device. Revoke it at \(Self.host(k)) too: only that makes it useless everywhere.",
                   "Der \(Self.host(k))-Schlüssel wird auf diesem Gerät gelöscht. Widerrufe ihn auch bei \(Self.host(k)): Erst das macht ihn überall nutzlos."))
        }
    }

    // MARK: Inventory and end dates (545, 528, 546)

    private var entries: [KeyPolicy.Entry] {
        keys.compactMap { k -> KeyPolicy.Entry? in
            let ends = k == .github ? KeyHealth.expires(host: "api.github.com") : nil
            if let own = store.ownToken(k) {
                return KeyPolicy.Entry(host: Self.host(k), kind: KeyPolicy.kind(of: own),
                                       ageDays: KeyHealth.ageDays(savedAt: KeyHealth.savedAt(k.rawValue)),
                                       expires: ends, fingerprint: KeyPolicy.fingerprint(own), origin: "typed")
            }
            if let mac = store.linkedToken(k) {
                return KeyPolicy.Entry(host: Self.host(k), kind: KeyPolicy.kind(of: mac), ageDays: nil,
                                       expires: ends, fingerprint: KeyPolicy.fingerprint(mac), origin: "mac")
            }
            return nil
        }
    }

    @ViewBuilder private var inventorySection: some View {
        let list = entries
        let ends = list.compactMap { e in e.expires.map { KeyCalendar.Item(host: e.host, kind: e.kind.label, ends: $0) } }
        Section {
            if list.isEmpty {
                Text(L("No keys on this device.", "Keine Schlüssel auf diesem Gerät.")).foregroundStyle(.secondary)
            }
            ForEach(list, id: \.host) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: e.host + " · " + e.kind.label)
                    Text(KeyPolicy.originText(e.origin) + (e.ageDays.map { " · " + KeyHealth.ageText(days: $0) } ?? ""))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let fp = e.fingerprint {
                        Text(L("Fingerprint ", "Fingerabdruck ") + fp).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                Clip.copy(KeyPolicy.inventory(list, now: Date()), log: true)
                copied = true
            } label: {
                Label(copied ? L("Inventory copied", "Inventar kopiert") : L("Copy inventory", "Inventar kopieren"),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .disabled(list.isEmpty)
            if !ends.isEmpty {
                ShareLink(item: CalendarFile(name: "deploy-center-keys.ics", text: KeyCalendar.ics(ends, now: Date())),
                          preview: SharePreview(L("Key end dates", "Enddaten der Schlüssel"))) {
                    Label(L("Share end dates …", "Enddaten teilen …"), systemImage: "calendar.badge.plus")
                }.managedShare()
            }
        } header: {
            Text(L("Keys on this device", "Schlüssel auf diesem Gerät"))
        } footer: {
            Text(L("The inventory names hosts, kinds, ages and fingerprints, never a key: give it to your IT for an access review.",
                   "Das Inventar nennt Anbieter, Art, Alter und Fingerabdruck, nie einen Schlüssel: Gib es deiner IT für eine Zugriffsprüfung."))
        }
    }

    // MARK: Access review every quarter (529, 530)

    static let reviewKey = "accessReview.confirmedAt"
    static let reviewReminder = "keys.access-review"

    @ViewBuilder private var reviewSection: some View {
        let list = entries.map { AccessReview.Key(host: $0.host, ageDays: $0.ageDays, borrowed: $0.origin == "mac") }
        let status = AccessReview.status(keys: list, lastConfirmed: confirmedAt, now: Date())
        Section {
            Label(AccessReview.summary(status), systemImage: status.due ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(status.due ? Color.warningText : Color.secondary)
            Button {
                let now = Date()
                UserDefaults.standard.set(now, forKey: Self.reviewKey)
                confirmedAt = now
                Task { await Self.remind(after: now) }
            } label: {
                Label(L("I checked the list: every key is still needed", "Liste geprüft: Jeder Schlüssel wird noch gebraucht"), systemImage: "checkmark.seal")
            }
            .disabled(list.isEmpty)
        } header: {
            Text(L("Access review", "Zugriffsprüfung"))
        } footer: {
            Text(L("Every 90 days, as deploys keys review on the Mac. Confirming sets a reminder for the next one.",
                   "Alle 90 Tage, wie deploys keys review am Mac. Die Bestätigung setzt eine Erinnerung für die nächste."))
        }
    }

    /// A local note 90 days after the confirmation; it names no key and no project.
    @MainActor static func remind(after confirmed: Date) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true,
              let at = Calendar.current.date(byAdding: .day, value: 90, to: confirmed) else { return }
        let c = UNMutableNotificationContent()
        c.title = "Deploy Center"
        c.body = L("Time for the access review: are all keys on this iPhone still needed?", "Zeit für die Zugriffsprüfung: Werden alle Schlüssel auf diesem iPhone noch gebraucht?")
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        center.removePendingNotificationRequests(withIdentifiers: [reviewReminder])
        _ = try? await center.add(UNNotificationRequest(identifier: reviewReminder, content: c,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }

    // MARK: A name for a new key (515)

    private var suggested: String { KeyPolicy.suggestedName(model: UIDevice.current.model, now: Date()) }

    @ViewBuilder private var nameSection: some View {
        Section {
            Text(verbatim: suggested).font(.body.monospaced()).textSelection(.enabled)
            Button { Clip.copy(suggested) } label: {
                Label(L("Copy the name", "Namen kopieren"), systemImage: "doc.on.doc")
            }
        } header: {
            Text(L("Name for a new key", "Name für einen neuen Schlüssel"))
        } footer: {
            Text(L("The kind of device and the month: the host's list then shows what a key is for, without your name or the device's.",
                   "Geräteart und Monat: Die Liste beim Anbieter zeigt dann, wofür ein Schlüssel ist, ohne deinen Namen oder den des Geräts."))
        }
    }

    // MARK: Guided rotation (510, 513)

    private static func rotationName(_ k: PhoneStore.TokenKey) -> String { "keyRotation." + k.rawValue }

    /// A rotation in progress (fingerprints only, never a value); a finished or cancelled one is not kept.
    private static func loadRotation(_ k: PhoneStore.TokenKey) -> KeyPolicy.Rotation? {
        guard let r = KeyPolicy.Rotation.decoded(UserDefaults.standard.data(forKey: rotationName(k))) else { return nil }
        return r.cancelled || r.finished ? nil : r
    }

    private func keep(_ r: KeyPolicy.Rotation?) {
        rotation = r
        let d = UserDefaults.standard, name = Self.rotationName(rotating)
        if let r, !r.cancelled, !r.finished, let data = r.encoded() { d.set(data, forKey: name) } else { d.removeObject(forKey: name) }
    }

    private func fingerprintNow() -> String? { store.token(rotating).map(KeyPolicy.fingerprint) }

    private func step(_ n: Int, _ text: String, done: Bool) -> some View {
        Label(text, systemImage: done ? "checkmark.circle.fill" : "\(n).circle")
            .foregroundStyle(done ? Color.secondary : Color.primary)
    }

    @ViewBuilder private var rotationSection: some View {
        let host = Self.host(rotating)
        Section {
            Picker(L("Key", "Schlüssel"), selection: $rotating) {
                ForEach(keys, id: \.self) { k in Text(verbatim: Self.host(k)).tag(k) }
            }
            .disabled(rotation.map { !$0.finished && !$0.cancelled } ?? false)
            if let r = rotation, !r.finished, !r.cancelled {
                step(1, L("Create a new key at \(host)", "Neuen Schlüssel bei \(host) erstellen"), done: r.step.rawValue > 0)
                if r.step == .create {
                    if let u = SettingsLogic.tokenPage(host) {
                        Link(destination: u) { Label(L("Open the key page", "Schlüsselseite öffnen"), systemImage: "arrow.up.right.square") }
                    }
                    Button(L("The new key exists", "Der neue Schlüssel ist erstellt")) { var n = r; n.created(); keep(n) }
                }
                step(2, L("Paste it in Settings and test it", "In den Einstellungen einfügen und testen"), done: r.step.rawValue > 1)
                if r.step == .paste {
                    let fp = fingerprintNow()
                    let changed = fp != nil && fp != r.oldFingerprint
                    Text(changed ? L("A new key is saved. Did “Test the keys” in Settings pass?", "Ein neuer Schlüssel ist gespeichert. War „Schlüssel testen“ in den Einstellungen erfolgreich?")
                                 : L("The saved key is still the old one. The old key stays until the new one passed its test.", "Der gespeicherte Schlüssel ist noch der alte. Der alte bleibt, bis der neue seinen Test bestanden hat."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(L("The test passed", "Der Test war erfolgreich")) {
                        var n = r
                        if n.pasted(fingerprint: fp ?? "", testPassed: changed) { keep(n) }
                    }
                    .disabled(!changed)
                }
                step(3, L("Revoke the old key at \(host)", "Alten Schlüssel bei \(host) widerrufen"), done: false)
                if r.step == .revoke {
                    if let u = Self.revokePage(rotating) {
                        Link(destination: u) { Label(L("Open the list of keys", "Schlüsselliste öffnen"), systemImage: "arrow.up.right.square") }
                    }
                    Button(L("The old key is revoked", "Der alte Schlüssel ist widerrufen")) { var n = r; n.revoked(); keep(n) }
                }
                Button(L("Cancel the rotation", "Rotation abbrechen"), role: .destructive) { var n = r; n.cancel(); keep(n) }
            } else {
                if let r = rotation, r.finished, let n = r.newFingerprint {
                    Label(L("Rotated: \(r.oldFingerprint ?? "?") → \(n)", "Erneuert: \(r.oldFingerprint ?? "?") → \(n)"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.successText)
                }
                Button {
                    keep(KeyPolicy.Rotation(provider: host, started: Date(), oldFingerprint: fingerprintNow()))
                } label: {
                    Label(L("Start a rotation", "Rotation beginnen"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(store.token(rotating) == nil)
            }
        } header: {
            Text(L("Replace a key", "Schlüssel erneuern"))
        } footer: {
            Text(L("Three steps; the step is kept when you leave the app. Fingerprints only, never a key.",
                   "Drei Schritte; der Schritt bleibt, wenn du die App verlässt. Nur Fingerabdrücke, nie ein Schlüssel."))
        }
    }

    // MARK: This key might be known (526)

    @ViewBuilder private var suspectSection: some View {
        let own = keys.filter { store.ownToken($0) != nil }
        if !own.isEmpty {
            Section {
                ForEach(own, id: \.self) { k in
                    Button(role: .destructive) { suspect = k } label: {
                        Label(L("\(Self.host(k)): this key might be known …", "\(Self.host(k)): Dieser Schlüssel könnte bekannt sein …"),
                              systemImage: "exclamationmark.lock")
                    }
                }
            } header: {
                Text(L("Leaked?", "Durchgesickert?"))
            } footer: {
                Text(L("Deletes the key on this device and opens the host's page to revoke it.",
                       "Löscht den Schlüssel auf diesem Gerät und öffnet die Seite des Anbieters zum Widerrufen."))
            }
        }
    }

    // MARK: Hand in this device (580)

    private var handInSteps: [String] {
        [L("Copy the inventory above for your IT", "Das Inventar oben für deine IT kopieren"),
         L("Revoke this device's keys at each host", "Die Schlüssel dieses Geräts bei jedem Anbieter widerrufen"),
         L("Remove your login from phoneUsers in deploy-center.json, if it is there", "Deinen Login aus phoneUsers in deploy-center.json entfernen, falls er dort steht"),
         L("Settings → Remove all keys from this device", "Einstellungen → Alle Schlüssel von diesem Gerät entfernen"),
         L("Ask your IT to remove the device from its management (MDM)", "Deine IT bitten, das Gerät aus der Verwaltung (MDM) zu nehmen")]
    }

    @ViewBuilder private var handInSection: some View {
        let steps = handInSteps
        Section {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                Button {
                    if handIn.contains(i) { handIn.remove(i) } else { handIn.insert(i) }
                } label: {
                    Label(s, systemImage: handIn.contains(i) ? "checkmark.circle.fill" : "circle")
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(handIn.contains(i) ? .isSelected : [])
            }
        } header: {
            Text(L("Hand in this device", "Dieses Gerät abgeben"))
        } footer: {
            Text(L("\(handIn.count) of \(steps.count) done. Ticking deletes nothing.", "\(handIn.count) von \(steps.count) erledigt. Abhaken löscht nichts."))
        }
    }
}

/// The end dates shared as an .ics file, so a calendar app imports them.
struct CalendarFile: Transferable {
    let name: String
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .calendarEvent) { f in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(f.name)
            try Data(f.text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            // A copy to share, in the temporary folder: never part of a backup.
            var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
            return SentTransferredFile(url)
        }
    }
}
