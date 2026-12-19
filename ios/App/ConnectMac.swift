// Deploy Center for iPhone — Connect to the Mac app: through iCloud Keychain, or by scanning (or
// pasting) the code the Mac shows, valid for PhoneLink.qrMaxAge (90 s). The keys never pass a server of ours.

import AVFoundation
import SwiftUI

struct ConnectMacView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var scanning = false
    @State private var scanError: String?
    @State private var cameraDenied = false
    @State private var checking = false
    @State private var nothingYet = false
    @State private var found: LinkedKeys?
    /// The code came from the clipboard: it is cleared once the keys are taken (a code holds keys).
    @State private var foundByPaste = false
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            Form {
                // The toast lies under this sheet: an error is shown here too (IDEEN-12 C11).
                if let m = store.message, store.messageIsError {
                    Section { Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText) }
                }
                if store.linked != nil {
                    Section {
                        Label(L("Connected to the Mac", "Mit dem Mac verbunden"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
                        if let at = store.linked?.updated {
                            Text(L("Keys from ", "Schlüssel vom ") + at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                                .foregroundStyle(.secondary)
                        }
                        Toggle(L("Do not use them on this iPhone", "Auf diesem iPhone nicht nutzen"), isOn: $store.ignoreLink)
                    } footer: {
                        Text(L("To disconnect every device, turn off “Connect the iPhone app” in the Mac app's Settings → iPhone. On this iPhone only: use the switch above.",
                               "Zum Trennen aller Geräte in der Mac-App unter Einstellungen → iPhone „Mit der iPhone-App verbinden“ ausschalten. Nur auf diesem iPhone: Schalter oben."))
                    }
                }
                if let k = found {
                    Section {
                        Text(Self.describe(k))
                        Button(L("Connect", "Verbinden")) {
                            let adopted = store.adopt(k)
                            // Marked as used only once the keys are saved: a failed save lets the same code be tried again (IDEEN-12 C3).
                            if adopted { UsedCodes.mark(k.once) }
                            if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false }
                            if adopted { dismiss() }
                            found = nil
                        }
                        .buttonStyle(.borderedProminent)
                        Button(L("Discard", "Verwerfen"), role: .cancel) {
                            if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false }
                            found = nil
                        }
                    } header: { Text(L("Code recognized", "Code erkannt")) } footer: {
                        Text(L("The keys replace the ones typed on this iPhone. Fields the code leaves empty stay as they are. Keys from the Mac via iCloud are not touched.",
                               "Die Schlüssel ersetzen die auf diesem iPhone eingetragenen. Felder, die der Code leer lässt, bleiben, wie sie sind. Schlüssel vom Mac über iCloud bleiben unberührt."))
                    }
                }
                Section {
                    if store.linkAvailable {
                        Text(L("1. On the Mac, open Deploy Center → Settings → iPhone.\n2. Turn on “Connect the iPhone app (iCloud Keychain)”.\n3. This iPhone needs the same Apple ID, with iCloud Keychain (Passwords) on. Check: Settings → [your name] → iCloud → Passwords.",
                               "1. Auf dem Mac Deploy Center → Einstellungen → iPhone öffnen.\n2. „Mit der iPhone-App verbinden (iCloud-Schlüsselbund)“ einschalten.\n3. Dieses iPhone braucht dieselbe Apple-ID, mit eingeschaltetem iCloud-Schlüsselbund (Passwörter). Prüfen: Einstellungen → [dein Name] → iCloud → Passwörter."))
                        Button { Task { await check() } } label: {
                            HStack { Text(L("Check again", "Erneut prüfen")); if checking { Spacer(); ProgressView() } }
                        }
                        if nothingYet && store.linked == nil {
                            Text(L("Nothing arrived yet. This view keeps checking every 5 seconds.",
                                   "Noch nichts angekommen. Diese Ansicht prüft alle 5 Sekunden weiter."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(L("This version of the app cannot do this: use the QR code below.",
                               "Diese Version der App kann das nicht: nimm den QR-Code unten."))
                            .foregroundStyle(.secondary)
                    }
                } header: { Text(L("Via iCloud Keychain", "Über den iCloud-Schlüsselbund")) } footer: {
                    if store.linkAvailable {
                        Text(L("iCloud Keychain can take a minute to bring the keys over. End-to-end encrypted, no server of ours.",
                               "Der iCloud-Schlüsselbund braucht manchmal eine Minute, bis die Schlüssel da sind. Ende-zu-Ende-verschlüsselt, ohne Server von uns."))
                    }
                }
                Section {
                    Button(L("Scan the code …", "Code scannen …")) { scanError = nil; cameraDenied = false; scanning = true }
                    // Without a camera (or with VoiceOver): the code's text, copied on the Mac.
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in handle(texts.first ?? "", pasted: true) }
                    }
                    if let e = scanError { Text(e).foregroundStyle(Color.errorText) }
                    if cameraDenied { Button(L("Open iOS Settings …", "iOS-Einstellungen öffnen …")) { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } }
                } header: { Text(L("QR code or paste", "QR-Code oder Einfügen")) } footer: {
                    Text(L("On the Mac: Settings → iPhone → Show a QR code for the iPhone. The code holds your keys and works once, for \(Int(PhoneLink.qrMaxAge)) seconds; the keys are then kept on this iPhone only. Scan it only from your own screen; never share a photo of it.",
                           "Auf dem Mac: Einstellungen → iPhone → QR-Code fürs iPhone zeigen. Der Code enthält deine Schlüssel und gilt \(Int(PhoneLink.qrMaxAge)) Sekunden und nur einmal; die Schlüssel bleiben dann nur auf diesem iPhone. Scanne ihn nur vom eigenen Bildschirm; teile kein Foto davon."))
                }
                Section {
                    Button(L("Delete keys typed or scanned here …", "Eingetippte und gescannte Schlüssel löschen …"), role: .destructive) { confirmForget = true }
                } footer: {
                    Text(L("Removes every key typed or scanned here. To make a key useless everywhere, delete it at Vercel, Render or GitHub.",
                           "Entfernt jeden hier eingetragenen oder gescannten Schlüssel. Um einen Schlüssel überall unbrauchbar zu machen, lösche ihn bei Vercel, Render oder GitHub."))
                }
            }
            .navigationTitle(L("Connect to the Mac", "Mit dem Mac verbinden"))
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { if foundByPaste { UIPasteboard.general.items = []; foundByPaste = false } }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .confirmationDialog(L("Delete the keys on this iPhone?", "Schlüssel auf diesem iPhone löschen?"), isPresented: $confirmForget, titleVisibility: .visible) {
                Button(L("Delete", "Löschen"), role: .destructive) {
                    // As "Remove all keys" in Settings: with the lock or "Face ID only" on, the holder of an unlocked phone must prove it first (IDEEN-74 ui, bugs).
                    Task {
                        let d = UserDefaults.standard
                        var allowed = !(d.bool(forKey: "lockOnOpen") || d.bool(forKey: "biometricsOnly"))
                        if !allowed { allowed = await store.authenticate(L("Delete the keys on this iPhone", "Schlüssel auf diesem iPhone löschen")) }
                        if allowed { store.forgetOwnKeys() }
                        else { AccessibilityNotification.Announcement(L("Nothing deleted", "Nichts gelöscht")).post() }
                    }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
            // While nothing came from the Mac, look again every five seconds.
            .task {
                guard store.linkAvailable else { return }
                while !Task.isCancelled && store.linked == nil {
                    try? await Task.sleep(for: .seconds(5))
                    await store.refreshLink()
                    if store.linked != nil { await store.reload() }
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                // A wrong or old code keeps the camera open, with the reason over the picture.
                QRScanner { text in
                    // A good code closes the camera and shows what it holds before anything is saved.
                    guard let why = reason(text) else { scanning = false; return nil }
                    return why
                } cancel: { error, denied in
                    scanning = false
                    scanError = error; cameraDenied = denied
                }
                .ignoresSafeArea()
            }
        }
    }

    private func check() async {
        checking = true; defer { checking = false }
        store.useLinkAgain()    // the person wants the Mac link back, also after "Remove all keys"
        await store.refreshLink()
        nothingYet = store.linked == nil
        if store.linked != nil { await store.reload(); dismiss() }
    }

    /// A pasted code: a wrong one says why here.
    private func handle(_ text: String, pasted: Bool = false) {
        scanError = reason(text)
        foundByPaste = pasted && found != nil
        // A pasted code that was refused (old, used, empty) still holds keys: do not leave it on the pasteboard.
        if pasted, found == nil, text.contains("deploycenter-link:") { UIPasteboard.general.items = [] }
        if let e = scanError {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            AccessibilityNotification.Announcement(e).post()
        }
    }

    /// Takes a good code into the preview (`found`) and returns nil; else why it was not taken.
    private func reason(_ text: String) -> String? {
        switch PhoneLink.read(qr: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .keys(let k):
            // A code carries a fresh id: one that was used here is refused (a photo of the screen, a second scan).
            if UsedCodes.isUsed(k.once) {
                return L("This code was already used. Show a new one on the Mac (Settings → iPhone).", "Dieser Code wurde schon benutzt. Zeig auf dem Mac einen neuen (Einstellungen → iPhone).")
            }
            found = k; scanError = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return nil
        case .notOurs: return L("That is not a Deploy Center code. Scan the code in the Mac app under Settings → iPhone.", "Das ist kein Deploy-Center-Code. Scanne den Code aus der Mac-App unter Einstellungen → iPhone.")
        case .newerVersion: return L("This code comes from a newer Mac app. Update Deploy Center on this iPhone.",
                                     "Dieser Code kommt von einer neueren Mac-App. Aktualisiere Deploy Center auf diesem iPhone.")
        case .expired: return L("This code has expired. Show a new one on the Mac (and check that both clocks are right).",
                                "Dieser Code ist abgelaufen. Zeig auf dem Mac einen neuen (und prüfe, dass beide Uhren stimmen).")
        case .empty: return L("The code holds no Vercel or Render key. Add one in the Mac app first.", "Der Code enthält keinen Vercel- oder Render-Schlüssel. Trag in der Mac-App erst einen ein.")
        }
    }

    /// "Vercel, Render and GitHub, from the Mac at 14:05": what a code holds, never the keys.
    static func describe(_ k: LinkedKeys) -> String {
        var parts: [String] = []
        if !k.vercel.isEmpty { parts.append(k.vercelTeam.isEmpty ? "Vercel" : L("Vercel (with team)", "Vercel (mit Team)")) }
        if !k.render.isEmpty { parts.append("Render") }
        if !k.github.isEmpty { parts.append("GitHub") }
        let time = k.updated.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return parts.joined(separator: ", ") + L(", from the Mac at \(time).", ", vom Mac um \(time).")
    }
}

/// The ids of QR codes taken on this iPhone (the last 20): a code works once.
enum UsedCodes {
    private static let key = "usedQRCodes"
    static func isUsed(_ id: String?) -> Bool {
        guard let id, !id.isEmpty else { return false }
        return (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(id)
    }
    static func mark(_ id: String?) {
        guard let id, !id.isEmpty else { return }
        var ids = UserDefaults.standard.stringArray(forKey: key) ?? []
        if !ids.contains(id) { ids.append(id) }
        UserDefaults.standard.set(Array(ids.suffix(20)), forKey: key)
    }
}

/// The camera, reading one QR code.
struct QRScanner: UIViewControllerRepresentable {
    /// Returns why the code was not taken (the camera stays open), or nil when it was.
    let found: (String) -> String?
    let cancel: (String?, Bool) -> Void      // message, and whether camera access was refused

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController(); c.found = found; c.cancel = cancel; return c
    }
    func updateUIViewController(_ c: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var found: ((String) -> String?)?
        var cancel: ((String?, Bool) -> Void)?
        private let session = AVCaptureSession()
        /// start/stopRunning block: both go through one serial queue, in order, never on the main thread.
        private let sessionQueue = DispatchQueue(label: "app.deploycenter.ios.camera", qos: .userInitiated)
        private var preview: AVCaptureVideoPreviewLayer?
        private var camera: AVCaptureDevice?
        private var done = false
        private let hint = UILabel()
        /// The camera reports the same code many times a second: each rejected one is answered once.
        private var rejected: String?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            let close = button(L("Cancel", "Abbrechen")) { [weak self] in self?.finish { $0.cancel?(nil, false) } }
            let toggle: () -> Void = { [weak self] in self?.toggleTorch() }
            // What to do, for everyone and for VoiceOver: the camera picture alone says nothing.
            hint.text = L("Point the camera at the code on the Mac.", "Richte die Kamera auf den Code am Mac.")
            hint.textColor = .white
            hint.font = .preferredFont(forTextStyle: .body)
            hint.adjustsFontForContentSizeCategory = true
            hint.numberOfLines = 0
            hint.textAlignment = .center
            hint.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            hint.layer.cornerRadius = 10
            hint.clipsToBounds = true
            hint.translatesAutoresizingMaskIntoConstraints = false
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    // Canceled while iOS asked: start nothing.
                    guard !self.done else { return }
                    guard ok else {
                        self.finish { $0.cancel?(L("No camera access. Allow it in Settings → Deploy Center, or paste the code.",
                                                   "Kein Zugriff auf die Kamera. Erlaube ihn unter Einstellungen → Deploy Center, oder füge den Code ein."), true) }
                        return
                    }
                    self.start()
                    self.view.addSubview(close)
                    // At least 44 pt, like the flashlight (IDEEN-15 E50).
                    var c = [close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                             close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                             close.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
                             close.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 12)]
                    if self.camera?.hasTorch == true {
                        let torch = self.button(L("Light", "Licht"), toggle)
                        torch.accessibilityLabel = L("Flashlight", "Taschenlampe")
                        // State for VoiceOver, and a target of at least 44 pt (IDEEN-12 C47).
                        torch.accessibilityValue = L("off", "aus")
                        self.torchButton = torch
                        self.view.addSubview(torch)
                        c += [torch.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                              torch.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                              torch.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
                              torch.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor, constant: 12)]
                    }
                    self.view.addSubview(self.hint)
                    let g = self.view.safeAreaLayoutGuide
                    c += [self.hint.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 24),
                          self.hint.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -24),
                          self.hint.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -32)]
                    NSLayoutConstraint.activate(c)
                    UIAccessibility.post(notification: .screenChanged, argument: self.hint)
                }
            }
        }

        private func button(_ title: String, _ action: @escaping () -> Void) -> UIButton {
            let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in action() })
            b.setTitleColor(.white, for: .normal)
            b.titleLabel?.font = .preferredFont(forTextStyle: .headline)
            b.titleLabel?.adjustsFontForContentSizeCategory = true
            b.translatesAutoresizingMaskIntoConstraints = false
            return b
        }

        private func start() {
            guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam),
                  session.canAddInput(input) else {
                finish { $0.cancel?(L("No camera on this device. Paste the code instead.", "Dieses Gerät hat keine Kamera. Füge den Code stattdessen ein."), false) }; return
            }
            camera = cam
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else {
                finish { $0.cancel?(L("The camera cannot read codes here. Paste the code instead.", "Die Kamera kann hier keine Codes lesen. Füge den Code stattdessen ein."), false) }; return
            }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            out.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.frame = view.bounds; layer.videoGravity = .resizeAspectFill
            view.layer.insertSublayer(layer, at: 0)
            preview = layer
            rotate()
            sessionQueue.async { [session] in session.startRunning() }
        }

        // iPad and landscape: the preview follows the view and the way the device is held.
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
            rotate()
        }

        private func rotate() {
            guard let c = preview?.connection else { return }
            let angle: CGFloat
            let o: UIInterfaceOrientation?
            if #available(iOS 26, *) { o = view.window?.windowScene?.effectiveGeometry.interfaceOrientation }
            else { o = view.window?.windowScene?.interfaceOrientation }
            switch o ?? .portrait {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        }

        private weak var torchButton: UIButton?

        private func toggleTorch() {
            guard let cam = camera, cam.hasTorch, (try? cam.lockForConfiguration()) != nil else { return }
            cam.torchMode = cam.torchMode == .on ? .off : .on
            cam.unlockForConfiguration()
            torchButton?.accessibilityValue = cam.torchMode == .on ? L("on", "an") : L("off", "aus")
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let s = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, s != rejected else { return }
            guard let why = found?(s) else { finish { _ in }; return }
            rejected = s
            hint.text = why
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            UIAccessibility.post(notification: .announcement, argument: why)
        }

        private func finish(_ f: (ScannerController) -> Void) {
            guard !done else { return }
            done = true
            // The light would stay on after the camera closed.
            if let cam = camera, cam.hasTorch, cam.torchMode == .on, (try? cam.lockForConfiguration()) != nil {
                cam.torchMode = .off; cam.unlockForConfiguration()
            }
            sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
            f(self)
        }
    }
}
