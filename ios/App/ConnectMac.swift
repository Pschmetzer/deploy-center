// Deploy Center for iPhone — Connect to the Mac app: through iCloud Keychain, or by scanning (or
// pasting) the code the Mac shows, valid for PhoneLink.qrMaxAge (90 s). The keys never pass a server of ours.
// The camera itself is in QRScanner.swift; what a code holds, in words, in SetupPlan.swift (LinkWords).

import AVFoundation
import SwiftUI

struct ConnectMacView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("lockOnOpen") private var lockOnOpen = false
    @AppStorage("biometricsOnly") private var biometricsOnly = false
    @State private var scanning = false
    @State private var scanError: String?
    @State private var cameraDenied = false
    @State private var checking = false
    @State private var nothingYet = false
    @State private var nothingNew = false
    private var nothingNewText: String { L("Nothing new. Sync again on the Mac.", "Nichts Neues. Gleiche am Mac neu ab.") }
    @State private var lastCheck: Date?
    @State private var pollStart = Date()
    @State private var pollStopped = false
    @State private var showHelp = false
    @State private var found: LinkedKeys?
    /// A scanned code that is locked with a password, and what is typed for it.
    @State private var locked: String?
    @State private var lockPassword = ""
    @State private var lockedByPaste = false
    /// The text of the code in `found`, for the check words the Mac shows next to it (IDEEN-74 F478, F480).
    @State private var foundCode = ""
    /// The code came from the clipboard: it is cleared once the keys are taken (a code holds keys).
    @State private var foundByPaste = false
    @State private var confirmForget = false
    @State private var reloading = false
    @State private var flashError = false
    @State private var pasteboardCleared = false
    @AccessibilityFocusState private var connectFocus: Bool

    /// Simulator and devices without a camera: no scan button that leads nowhere.
    private var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }
    private var hasOwnKeys: Bool { PhoneStore.TokenKey.allCases.contains { store.ownToken($0) != nil } }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    problem
                    status
                    if store.linked == nil && found == nil && locked == nil { choices(proxy) }
                    if locked != nil { unlockSection.id("unlock") }
                    if let k = found { preview(k).id("preview") }
                    if PhoneStore.linkRefusal == nil { icloud.id("icloud") }
                    codeSection
                    forget
                }
                .onChange(of: found) { _, k in
                    guard k != nil else { return }
                    // The preview appears below the fold: bring it into view and VoiceOver to "Connect".
                    withAnimation { proxy.scrollTo("preview", anchor: .top) }
                    connectFocus = true
                }
            }
            .navigationTitle(L("Connect to the Mac", "Mit dem Mac verbinden"))
            .navigationBarTitleDisplayMode(.inline)
            // iPad with a keyboard: ⌘V takes the code as the paste button does.
            .modifier(PasteCode { handle($0, pasted: true) })
            .onDisappear { if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false } }
            // In the app switcher the preview would sit on screen with keys in memory: drop it.
            .onChange(of: scenePhase) { _, phase in if phase == .background && (found != nil || locked != nil) { discard() } }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(found == nil ? .cancelAction : nil) }
            }
            .confirmationDialog(L("Delete the keys on this iPhone?", "Schlüssel auf diesem iPhone löschen?"), isPresented: $confirmForget, titleVisibility: .visible) {
                Button(L("Delete", "Löschen"), role: .destructive) { Task { await forgetOwn() } }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(store.linkedToken(.vercel) != nil || store.linkedToken(.render) != nil
                     ? L("The keys from the Mac stay in use.", "Schlüssel vom Mac bleiben in Gebrauch.")
                     : L("After this, no key is left on this iPhone.", "Danach ist kein Schlüssel mehr da."))
            }
            // While nothing came from the Mac, look again every five seconds; for ten minutes at most.
            .task(id: pollStart) { await poll() }
            .fullScreenCover(isPresented: $scanning) {
                // A wrong or old code keeps the camera open, with the reason over the picture.
                QRScanner { text in
                    // A good code closes the camera and shows what it holds before anything is saved.
                    guard let why = reason(text) else {
                        // Long enough for the finder's green flash (none with Reduce Motion).
                        Task { @MainActor in
                            if !UIAccessibility.isReduceMotionEnabled { try? await Task.sleep(for: .milliseconds(400)) }
                            scanning = false
                        }
                        return nil
                    }
                    return why
                } cancel: { error, denied in
                    scanning = false
                    scanError = error; cameraDenied = denied
                    // The camera's own errors are heard as well as the pasted ones.
                    if let error { failed(error) }
                }
                .ignoresSafeArea()
            }
        }
        .presentationSizing(.form)
    }

    // MARK: Sections

    private var unlockSection: some View {
        Section {
            SecureField(L("Password from the Mac", "Passwort vom Mac"), text: $lockPassword)
                .textContentType(.password).onSubmit(unlock)
            Button(L("Unlock", "Entsperren"), action: unlock).disabled(lockPassword.count < PhoneLink.qrMinPassword)
            Button(L("Discard", "Verwerfen"), role: .cancel) { discard() }
        } header: { Text(L("Code is locked", "Code ist gesperrt")) } footer: {
            Text(L("Type the password you set on the Mac under the code.", "Tippe das Passwort ein, das du am Mac unter dem Code gesetzt hast."))
        }
    }

    private func unlock() {
        guard let code = locked, lockPassword.count >= PhoneLink.qrMinPassword else { return }
        let result = PhoneLink.unlock(qr: code, password: lockPassword)
        scanError = take(result, code: code)
        if found != nil { locked = nil; lockPassword = ""; foundByPaste = lockedByPaste }
        if let e = scanError { failed(e) }
    }

    @ViewBuilder private var problem: some View {
        // The toast lies under this sheet: an error is shown here too (IDEEN-12 C11).
        if let m = store.message, store.messageIsError {
            Section {
                Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                Button(L("Dismiss the message", "Hinweis ausblenden")) { store.message = nil }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let why = PhoneStore.linkRefusal {
            Section { Label(why, systemImage: "lock.shield").foregroundStyle(.secondary) }
        } else if let l = store.linked {
            Section {
                if store.ignoreLink {
                    Label(L("Connected, paused on this iPhone", "Verbunden, auf diesem iPhone pausiert"), systemImage: "pause.circle.fill").foregroundStyle(.secondary)
                } else {
                    Label(L("Connected to the Mac", "Mit dem Mac verbunden"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
                }
                LabeledContent(L("From the Mac", "Vom Mac"), value: LinkWords.hosts(l))
                let age = relative(l.updated)
                if LinkWords.stale(l.updated) {
                    Label(L("Keys from \(age). Sync again on the Mac?", "Schlüssel von \(age). Auf dem Mac neu abgleichen?"), systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(Color.warningText)
                } else {
                    Text(L("Keys from \(age)", "Schlüssel von \(age)")).foregroundStyle(.secondary)
                }
                // Said the right way round: on means the Mac's keys are used here.
                Toggle(L("Use the Mac's keys on this iPhone", "Schlüssel vom Mac auf diesem iPhone nutzen"), isOn: Binding(
                    get: { !store.ignoreLink },
                    set: { on in
                        store.ignoreLink = !on
                        reloading = true
                        AccessibilityNotification.Announcement(L("Reloading the list", "Liste wird neu geladen")).post()
                    }))
                if reloading && store.loading {
                    HStack { ProgressView(); Text(L("Reloading the list …", "Liste wird neu geladen …")).foregroundStyle(.secondary) }
                        .accessibilityElement(children: .combine)
                }
            } footer: {
                Text(L("To disconnect every device, turn off “Connect the iPhone app” in the Mac app's Settings → iPhone. On this iPhone only: use the switch above.",
                       "Zum Trennen aller Geräte in der Mac-App unter Einstellungen → iPhone „Mit der iPhone-App verbinden“ ausschalten. Nur auf diesem iPhone: Schalter oben."))
            }
            .onChange(of: store.loading) { _, busy in if !busy { reloading = false } }
        } else {
            Section {
                Label(L("Not connected yet", "Noch nicht verbunden"), systemImage: "circle").foregroundStyle(.secondary)
            }
        }
    }

    /// Without a connection: both ways as two large cards, the quicker one first.
    private func choices(_ proxy: ScrollViewProxy) -> some View {
        Section {
            if hasCamera {
                Button { startScan() } label: {
                    card(L("Scan the QR code", "QR-Code scannen"), L("Quickest: the Mac shows it under Settings → iPhone.", "Am schnellsten: der Mac zeigt ihn unter Einstellungen → iPhone."), "qrcode.viewfinder")
                }
            }
            if PhoneStore.linkRefusal == nil { Button { withAnimation { proxy.scrollTo("icloud", anchor: .top) } } label: {
                card(L("Via iCloud Keychain", "Über iCloud-Schlüsselbund"), L("Automatic with the same Apple ID; can take a minute.", "Automatisch mit derselben Apple-ID; kann eine Minute dauern."), "key.icloud")
            } }
        }
    }

    private func card(_ title: String, _ text: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title).foregroundStyle(Color.activeText).frame(width: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func preview(_ k: LinkedKeys) -> some View {
        Section {
            // What comes over, as a list: ✓ taken, – not in the code.
            ForEach(LinkWords.items(k), id: \.name) { item in
                Label(item.name, systemImage: item.given ? "checkmark.circle.fill" : "minus.circle")
                    .foregroundStyle(item.given ? Color.successText : .secondary)
                    .accessibilityLabel(item.given ? item.name : L("\(item.name): not in the code", "\(item.name): nicht im Code"))
            }
            if let mac = k.from.map(TextSafety.clean), !mac.isEmpty {
                Label(L("From the Mac “\(mac)”", "Vom Mac „\(mac)“"), systemImage: "laptopcomputer")
            }
            Text(LinkWords.describe(k)).font(.footnote).foregroundStyle(.secondary)
            // The Mac shows the same four words under its code: other words, the scanned code is not the one on your Mac.
            if !foundCode.isEmpty {
                Label(L("Check words: ", "Prüfwörter: ") + CheckWords.text(digest: SHA256.digest(Data(foundCode.utf8))), systemImage: "checkmark.shield")
                    .font(.callout.monospaced())
                Text(L("The Mac shows the same words under the code. Other words: discard and scan the code on your own Mac.",
                       "Der Mac zeigt unter dem Code dieselben Wörter. Andere Wörter: verwerfen und den Code vom eigenen Mac scannen."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            let replaced = replaces(k)
            if !replaced.isEmpty {
                Label(L("Replaces: \(replaced)", "Ersetzt: \(replaced)"), systemImage: "arrow.triangle.2.circlepath").foregroundStyle(Color.warningText)
            }
            Button(L("Connect", "Verbinden")) { connect(k) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .accessibilityFocused($connectFocus)
            Button(L("Discard", "Verwerfen"), role: .cancel) { discard() }
                .keyboardShortcut(.cancelAction)
        } header: { Text(L("Code recognized", "Code erkannt")) } footer: {
            Text(L("The keys replace the ones typed on this iPhone. Fields the code leaves empty stay as they are. Keys from the Mac via iCloud are not touched.",
                   "Die Schlüssel ersetzen die auf diesem iPhone eingetragenen. Felder, die der Code leer lässt, bleiben, wie sie sind. Schlüssel vom Mac über iCloud bleiben unberührt."))
        }
    }

    private var icloud: some View {
        let refused = ManagedConfig.current.macKeysRefusal
        return Section {
            if let refused {
                Text(refused).foregroundStyle(.secondary)
            } else if store.linkAvailable {
                // Three steps VoiceOver can go through one by one.
                step(1, L("On the Mac, open Deploy Center → Settings → iPhone.", "Auf dem Mac Deploy Center → Einstellungen → iPhone öffnen."))
                step(2, L("Turn on “Connect the iPhone app (iCloud Keychain)”.", "„Mit der iPhone-App verbinden (iCloud-Schlüsselbund)“ einschalten."))
                step(3, L("This iPhone needs the same Apple ID, with iCloud Keychain (Passwords) on. Check: Settings → [your name] → iCloud → Passwords.",
                          "Dieses iPhone braucht dieselbe Apple-ID, mit eingeschaltetem iCloud-Schlüsselbund (Passwörter). Prüfen: Einstellungen → [dein Name] → iCloud → Passwörter."))
                Button { Task { await check() } } label: {
                    HStack {
                        // "Check again" switches a paused link back on: say so.
                        Text(store.ignoreLink && store.linked != nil ? L("Use the Mac's keys again", "Mac-Schlüssel wieder nutzen") : L("Check again", "Erneut prüfen"))
                        if checking { Spacer(); ProgressView().accessibilityLabel(L("Checking", "Wird geprüft")) }
                    }
                }
                .disabled(checking)
                if nothingNew { Text(nothingNewText).font(.footnote).foregroundStyle(.secondary) }
                if (nothingYet || pollStopped) && store.linked == nil {
                    Text(waitingText).font(.footnote).foregroundStyle(.secondary)
                }
                if showHelp && store.linked == nil {
                    // Two minutes and nothing: the usual reasons, and the other way.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Still nothing? Check:", "Immer noch nichts? Prüfe:")).font(.subheadline.weight(.semibold))
                        Text(L("• The same Apple ID on the Mac and this iPhone", "• Dieselbe Apple-ID auf Mac und iPhone"))
                        Text(L("• Passwords (iCloud Keychain) on, on both", "• Passwörter (iCloud-Schlüsselbund) auf beiden an"))
                        Text(L("• The Mac app runs and its switch is on", "• Die Mac-App läuft und ihr Schalter ist an"))
                        Text(L("Quicker: scan the QR code below.", "Schneller: den QR-Code unten scannen.")).foregroundStyle(Color.activeText)
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text(L("This version of the app cannot do this: use the QR code below.",
                       "Diese Version der App kann das nicht: nimm den QR-Code unten."))
                    .foregroundStyle(.secondary)
            }
        } header: { Text(L("Via iCloud Keychain", "Über den iCloud-Schlüsselbund")) } footer: {
            if store.linkAvailable && refused == nil {
                Text(L("iCloud Keychain can take a minute to bring the keys over. End-to-end encrypted, no server of ours.",
                       "Der iCloud-Schlüsselbund braucht manchmal eine Minute, bis die Schlüssel da sind. Ende-zu-Ende-verschlüsselt, ohne Server von uns."))
            }
        }
    }

    private var waitingText: String {
        let at = lastCheck.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(appLocale)) }
        if pollStopped {
            return L("Stopped looking after 10 minutes. Tap “Check again”.", "Nach 10 Minuten nicht mehr gesucht. Tippe auf „Erneut prüfen“.")
        }
        if let at { return L("Nothing arrived yet (last checked \(at)). This view keeps checking every 5 seconds.", "Noch nichts angekommen (zuletzt \(at)). Diese Ansicht prüft alle 5 Sekunden weiter.") }
        return L("Nothing arrived yet. This view keeps checking every 5 seconds.", "Noch nichts angekommen. Diese Ansicht prüft alle 5 Sekunden weiter.")
    }

    private func step(_ n: Int, _ text: String) -> some View {
        Label(text, systemImage: "\(n).circle")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Step \(n): \(text)", "Schritt \(n): \(text)"))
    }

    private var codeSection: some View {
        Section {
            // Where the code is, before the buttons that take it.
            Label(L("On the Mac: Settings → iPhone → Show a QR code for the iPhone.", "Auf dem Mac: Einstellungen → iPhone → QR-Code fürs iPhone zeigen."), systemImage: "laptopcomputer")
            if hasCamera && !cameraDenied {
                Button { startScan() } label: { Label(L("Scan the code …", "Code scannen …"), systemImage: "qrcode.viewfinder") }
                    .prominentRow()
            }
            // Without a camera (or with VoiceOver): the code's text, copied on the Mac.
            Text(L("Copied the code on the Mac? Paste it here:", "Code auf dem Mac kopiert? Hier einfügen:")).font(.subheadline).foregroundStyle(.secondary)
            PasteButton(payloadType: String.self) { texts in
                Task { @MainActor in handle(texts.first ?? "", pasted: true) }
            }
            .buttonBorderShape(.capsule)
            .tint(hasCamera && !cameraDenied ? nil : Color.accentColor)
            if let e = scanError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                    // No Taptic Engine on iPad: a short highlight stands in for the vibration.
                    .listRowBackground(flashError ? Color.red.opacity(0.15) : nil)
            }
            if pasteboardCleared {
                Text(L("Clipboard cleared, because the code holds keys.", "Zwischenablage geleert, weil der Code Schlüssel enthält.")).font(.footnote).foregroundStyle(.secondary)
            }
            if cameraDenied { Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } }
            if lastRefusal == .newer {
                // A code from a newer Mac app: the update is one tap away.
                Button(L("Update in the App Store …", "Im App Store aktualisieren …")) { if let u = URL(string: "itms-apps://apps.apple.com/updates") { openURL(u) } }
            }
        } header: { Text(L("QR code or paste", "QR-Code oder Einfügen")) } footer: {
            Text(L("The code holds your keys and works once, for \(Int(PhoneLink.qrMaxAge)) seconds; the keys are then kept on this iPhone only. Scan it only from your own screen; never share a photo of it.",
                   "Der Code enthält deine Schlüssel und gilt \(Int(PhoneLink.qrMaxAge)) Sekunden und nur einmal; die Schlüssel bleiben dann nur auf diesem iPhone. Scanne ihn nur vom eigenen Bildschirm; teile kein Foto davon."))
        }
    }

    private var forget: some View {
        Section {
            Button(L("Delete keys typed or scanned here …", "Eingetippte und gescannte Schlüssel löschen …"), role: .destructive) { confirmForget = true }
                .disabled(!hasOwnKeys)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Removes every key typed or scanned here. To make a key useless everywhere, delete it at the host:",
                       "Entfernt jeden hier eingetragenen oder gescannten Schlüssel. Um einen Schlüssel überall unbrauchbar zu machen, lösche ihn beim Anbieter:"))
                HStack(spacing: 12) {
                    Link("Vercel", destination: URL(string: "https://vercel.com/account/tokens")!)
                    Link("Render", destination: URL(string: "https://dashboard.render.com/u/settings#api-keys")!)
                    Link(destination: URL(string: "https://github.com/settings/tokens")!) { Text(verbatim: "GitHub") }
                }
            }
        }
    }

    // MARK: Actions

    private enum Refusal { case none, newer }
    @State private var lastRefusal = Refusal.none

    private func startScan() {
        scanError = nil; foundByPaste = false; pasteboardCleared = false
        // Refused before: straight to the way out instead of a black camera.
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            cameraDenied = true
            failed(L("No camera access. Allow it in Settings → Deploy Center, or paste the code.", "Kein Zugriff auf die Kamera. Erlaube ihn unter Einstellungen → Deploy Center, oder füge den Code ein."))
            return
        }
        cameraDenied = false; scanning = true
    }

    private func connect(_ k: LinkedKeys) {
        let adopted = store.adopt(k)
        // Marked as used only once the keys are saved: a failed save lets the same code be tried again (IDEEN-12 C3).
        guard adopted else { return }    // the preview stays: "Connect" again, no new scan
        UsedCodes.mark(k.once)
        if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false }
        let n = LinkWords.items(k).filter(\.given).count
        Haptics.success()
        AccessibilityNotification.Announcement(plural(n, ("key taken", "Schlüssel übernommen"), ("keys taken", "Schlüssel übernommen"))).post()
        found = nil; foundCode = ""
        closeSoon()
    }

    private func discard() {
        if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false }
        found = nil; foundCode = ""
        locked = nil; lockPassword = ""
    }

    /// The success is heard (and felt) before the sheet goes.
    private func closeSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            dismiss()
        }
    }

    /// "Replaces: Vercel (on this iPhone since 12 Dec)": typed keys a code would overwrite.
    private func replaces(_ k: LinkedKeys) -> String {
        let pairs: [(String, PhoneStore.TokenKey, String)] = [("Vercel", .vercel, k.vercel), ("Render", .render, k.render), ("GitHub", .github, k.github)]
        return pairs.compactMap { name, key, new -> String? in
            guard !new.isEmpty, store.ownToken(key) != nil else { return nil }
            guard let at = KeyHealth.savedAt(key.rawValue) else { return name }
            let day = at.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(appLocale))
            return L("\(name) (on this iPhone since \(day))", "\(name) (auf diesem iPhone seit \(day))")
        }.joined(separator: ", ")
    }

    private func forgetOwn() async {
        // With the lock or Face ID on, whoever holds an unlocked phone must not strip the keys (as in Settings).
        if lockOnOpen || biometricsOnly {
            guard await store.authenticate(L("Delete the keys on this iPhone", "Schlüssel auf diesem iPhone löschen")) else {
                AccessibilityNotification.Announcement(L("Nothing deleted", "Nichts gelöscht")).post(); return
            }
        }
        store.forgetOwnKeys()
        Haptics.success()
        AccessibilityNotification.Announcement(L("Keys deleted", "Schlüssel gelöscht")).post()
    }

    private func poll() async {
        guard store.linkAvailable, ManagedConfig.current.macKeysRefusal == nil else { return }
        pollStopped = false
        while !Task.isCancelled && store.linked == nil {
            try? await Task.sleep(for: .seconds(LinkPolling.every))
            guard !Task.isCancelled else { return }
            await store.refreshLink()
            lastCheck = Date()
            showHelp = LinkPolling.showHelp(since: pollStart)
            if store.linked != nil {
                await store.reload()
                arrived()
                return
            }
            // Battery and network: after ten minutes "Check again" starts a new round.
            if !LinkPolling.goOn(since: pollStart) { pollStopped = true; return }
        }
    }

    private func check() async {
        checking = true; defer { checking = false }
        // Already connected and the same keys again are no arrival: the sheet stays and says so.
        let wasOff = store.linked == nil || store.ignoreLink, before = store.linked?.updated
        nothingNew = false
        store.useLinkAgain()    // the person wants the Mac link back, also after "Remove all keys"
        await store.refreshLink()
        lastCheck = Date()
        nothingYet = store.linked == nil
        if store.linked != nil {
            await store.reload()
            if wasOff || store.linked?.updated != before { arrived() }
            else {
                nothingNew = true
                AccessibilityNotification.Announcement(nothingNewText).post()
            }
        } else if pollStopped { pollStart = Date() }    // a new round of looking
    }

    private func arrived() {
        Haptics.success()
        AccessibilityNotification.Announcement(L("Keys from the Mac arrived", "Schlüssel vom Mac angekommen")).post()
        closeSoon()
    }

    /// A pasted code: a wrong one says why here.
    private func handle(_ text: String, pasted: Bool = false) {
        pasteboardCleared = false
        if pasted && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failed(L("The clipboard is empty. Copy the code on the Mac.", "Die Zwischenablage ist leer. Kopiere den Code auf dem Mac."))
            return
        }
        scanError = reason(text)
        foundByPaste = pasted && found != nil
        lockedByPaste = pasted && locked != nil
        // A pasted code that was refused (old, used, empty) still holds keys: do not leave it on the pasteboard.
        if pasted, found == nil, locked == nil, text.contains("deploycenter-link:") {
            UIPasteboard.general.items = []
            pasteboardCleared = true
        }
        if let e = scanError { failed(e) }
    }

    /// A refusal is felt (a vibration, or a highlight on iPad) and heard.
    private func failed(_ e: String) {
        scanError = e
        if UIDevice.current.userInterfaceIdiom == .phone {
            if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        } else {
            withAnimation { flashError = true }
            Task { @MainActor in try? await Task.sleep(for: .seconds(1)); withAnimation { flashError = false } }
        }
        AccessibilityNotification.Announcement(e).post()
    }

    /// Takes a good code into the preview (`found`) and returns nil; else why it was not taken.
    private func reason(_ text: String) -> String? {
        lastRefusal = .none
        // Refused by the company: no preview, the scanned or pasted code says why.
        if let why = PhoneStore.codeRefusal { return why }
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return take(PhoneLink.read(qr: code), code: code)
    }

    private func take(_ result: PhoneLink.QRResult, code: String) -> String? {
        switch result {
        case .locked:
            locked = code; lockPassword = ""; scanError = nil
            return nil
        case .wrongPassword: return L("That password does not open the code.", "Dieses Passwort öffnet den Code nicht.")
        case .keys(let k):
            // A code carries a fresh id: one that was used here is refused (a photo of the screen, a second scan).
            if UsedCodes.isUsed(k.once) {
                return L("This code was already used. Show a new one on the Mac (Settings → iPhone).", "Dieser Code wurde schon benutzt. Zeig auf dem Mac einen neuen (Einstellungen → iPhone).")
            }
            found = k; scanError = nil
            foundCode = code
            if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            return nil
        case .notOurs: return L("That is not a Deploy Center code. Scan the code in the Mac app under Settings → iPhone.", "Das ist kein Deploy-Center-Code. Scanne den Code aus der Mac-App unter Einstellungen → iPhone.")
        case .newerVersion:
            lastRefusal = .newer
            return L("This code comes from a newer Mac app. Update Deploy Center on this iPhone.",
                     "Dieser Code kommt von einer neueren Mac-App. Aktualisiere Deploy Center auf diesem iPhone.")
        case .expired: return L("This code has expired. Show a new one on the Mac (and check that both clocks are right).",
                                "Dieser Code ist abgelaufen. Zeig auf dem Mac einen neuen (und prüfe, dass beide Uhren stimmen).")
        case .empty: return L("The code holds no Vercel or Render key. Add one in the Mac app first.", "Der Code enthält keinen Vercel- oder Render-Schlüssel. Trag in der Mac-App erst einen ein.")
        }
    }

    /// "3 days ago", in the app's language.
    private func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter(); f.locale = appLocale; f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }
}

/// ⌘V on an iPad keyboard: `pasteDestination` exists from iOS 27 on; before, the paste button stays the way in.
private struct PasteCode: ViewModifier {
    let paste: (String) -> Void
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.pasteDestination(for: String.self) { texts in paste(texts.first ?? "") }
        } else {
            content
        }
    }
}
