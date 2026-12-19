// Deploy Center for iPhone — The camera of "Connect to the Mac": reads one QR code inside a viewfinder.
// Moved out of ConnectMac.swift (IDEEN-74 ui 1377-1402).

import AVFoundation
import SwiftUI
import UIKit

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
        /// Configuring, start and stop block: all go through one serial queue, in order, never on the main thread.
        private let sessionQueue = DispatchQueue(label: "app.deploycenter.ios.camera", qos: .userInitiated)
        private var preview: AVCaptureVideoPreviewLayer?
        private var output: AVCaptureMetadataOutput?
        private var camera: AVCaptureDevice?
        private var done = false
        private let hint = UILabel()
        private let hintBox = UIView()
        private let hintScroll = UIScrollView()
        /// Where to aim: codes outside it (another one at the edge of the picture) are not read.
        private let finder = UIView()
        private lazy var close = button(L("Cancel", "Abbrechen")) { [weak self] in self?.finish { $0.cancel?(nil, false) } }
        private weak var torchButton: UIButton?
        /// The camera reports the same code many times a second: each rejected one is answered once.
        private var rejected: String?
        private var resetHint: DispatchWorkItem?
        private var aim: String {
            // With VoiceOver, pasting is the easier way: say so.
            UIAccessibility.isVoiceOverRunning
                ? L("Point the camera at the code on the Mac. Easier with VoiceOver: copy the code on the Mac and paste it.",
                    "Richte die Kamera auf den Code am Mac. Einfacher mit VoiceOver: Code am Mac kopieren und einfügen.")
                : L("Point the camera at the code on the Mac.", "Richte die Kamera auf den Code am Mac.")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            // The way out is there at once, also while iOS asks for the camera or the camera is slow to start.
            view.addSubview(close)
            close.accessibilityHint = L("Closes the camera", "Schließt die Kamera")
            setUpFinder()
            setUpHint()
            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                close.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                close.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -20),
                close.topAnchor.constraint(equalTo: g.topAnchor, constant: 12),
            ])
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: AVCaptureSession.wasInterruptedNotification, object: session)
            NotificationCenter.default.addObserver(self, selector: #selector(resumed), name: AVCaptureSession.interruptionEndedNotification, object: session)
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
                }
            }
        }

        private func setUpFinder() {
            finder.translatesAutoresizingMaskIntoConstraints = false
            finder.layer.borderColor = UIColor.white.cgColor
            finder.layer.borderWidth = 3
            finder.layer.cornerRadius = 24
            finder.isUserInteractionEnabled = false
            finder.isAccessibilityElement = false
            view.addSubview(finder)
            let side = finder.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.65)
            side.priority = .defaultHigh
            NSLayoutConstraint.activate([
                finder.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                finder.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                finder.heightAnchor.constraint(equalTo: finder.widthAnchor),
                side,
                // Landscape and iPad: the square fits the shorter side.
                finder.widthAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.55),
                finder.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            ])
        }

        private func setUpHint() {
            // What to do, for everyone and for VoiceOver: the camera picture alone says nothing.
            hint.text = aim
            hint.textColor = .white
            hint.font = .preferredFont(forTextStyle: .body)
            hint.adjustsFontForContentSizeCategory = true
            hint.numberOfLines = 0
            hint.textAlignment = .center
            hint.translatesAutoresizingMaskIntoConstraints = false
            // A box with its own margin, dark enough for 4.5:1 over a bright picture.
            hintBox.backgroundColor = UIColor.black.withAlphaComponent(0.72)
            hintBox.layer.cornerRadius = 12
            hintBox.translatesAutoresizingMaskIntoConstraints = false
            hintScroll.translatesAutoresizingMaskIntoConstraints = false
            hintScroll.addSubview(hint)
            hintBox.addSubview(hintScroll)
            view.addSubview(hintBox)
            let g = view.safeAreaLayoutGuide
            // At the largest text sizes the box stops at a third of the screen and scrolls: the picture stays in view.
            let fit = hintScroll.heightAnchor.constraint(equalTo: hint.heightAnchor)
            fit.priority = .defaultLow
            NSLayoutConstraint.activate([
                hintBox.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 24),
                hintBox.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -24),
                hintBox.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -32),
                hintScroll.topAnchor.constraint(equalTo: hintBox.topAnchor, constant: 12),
                hintScroll.bottomAnchor.constraint(equalTo: hintBox.bottomAnchor, constant: -12),
                hintScroll.leadingAnchor.constraint(equalTo: hintBox.leadingAnchor, constant: 12),
                hintScroll.trailingAnchor.constraint(equalTo: hintBox.trailingAnchor, constant: -12),
                hintScroll.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.33),
                fit,
                hint.topAnchor.constraint(equalTo: hintScroll.contentLayoutGuide.topAnchor),
                hint.bottomAnchor.constraint(equalTo: hintScroll.contentLayoutGuide.bottomAnchor),
                hint.leadingAnchor.constraint(equalTo: hintScroll.contentLayoutGuide.leadingAnchor),
                hint.trailingAnchor.constraint(equalTo: hintScroll.contentLayoutGuide.trailingAnchor),
                hint.widthAnchor.constraint(equalTo: hintScroll.frameLayoutGuide.widthAnchor),
            ])
        }

        private func button(_ title: String, _ action: @escaping () -> Void) -> UIButton {
            // A capsule behind the title: readable over a bright picture too.
            var config = UIButton.Configuration.filled()
            config.title = title
            config.baseForegroundColor = .white
            config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.6)
            config.cornerStyle = .capsule
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a; a.font = .preferredFont(forTextStyle: .headline); return a
            }
            let b = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
            b.translatesAutoresizingMaskIntoConstraints = false
            return b
        }

        private func start() {
            guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam) else {
                finish { $0.cancel?(L("No camera on this device. Paste the code instead.", "Dieses Gerät hat keine Kamera. Füge den Code stattdessen ein."), false) }; return
            }
            camera = cam
            let out = AVCaptureMetadataOutput()
            output = out
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.frame = view.bounds; layer.videoGravity = .resizeAspectFill
            view.layer.insertSublayer(layer, at: 0)
            preview = layer
            rotate()
            addTorch(cam)
            // The session is set up off the main thread, in one configuration: opening does not stutter.
            sessionQueue.async { [weak self, session] in
                session.beginConfiguration()
                let ok = session.canAddInput(input) && session.canAddOutput(out)
                if ok { session.addInput(input); session.addOutput(out) }
                session.commitConfiguration()
                guard ok else {
                    DispatchQueue.main.async {
                        self?.finish { $0.cancel?(L("The camera cannot read codes here. Paste the code instead.", "Die Kamera kann hier keine Codes lesen. Füge den Code stattdessen ein."), false) }
                    }
                    return
                }
                out.setMetadataObjectsDelegate(self, queue: .main)
                out.metadataObjectTypes = [.qr]
                Self.zoom(cam)
                session.startRunning()
                DispatchQueue.main.async {
                    guard let self, !self.done else { return }
                    self.limitToFinder()
                    // Blind people need to know when to aim.
                    UIAccessibility.post(notification: .announcement, argument: L("Camera ready", "Kamera bereit"))
                }
            }
        }

        /// Newer iPhones focus badly up close: a little zoom lets the code be held further away.
        nonisolated private static func zoom(_ cam: AVCaptureDevice) {
            let minFocus = Float(cam.minimumFocusDistance)    // millimetres, -1 when unknown
            guard minFocus > 0, (try? cam.lockForConfiguration()) != nil else { return }
            // A 6 cm code fills the finder at the minimum focus distance with this factor (Apple's sample uses the same idea).
            let wanted = CGFloat(max(1, min(2, minFocus / 100)))
            cam.videoZoomFactor = min(wanted, cam.activeFormat.videoMaxZoomFactor)
            cam.unlockForConfiguration()
        }

        private func addTorch(_ cam: AVCaptureDevice) {
            guard cam.hasTorch else { return }
            let torch = button(L("Light", "Licht")) { [weak self] in self?.toggleTorch() }
            torch.configuration?.image = UIImage(systemName: "flashlight.off.fill")
            torch.configuration?.imagePadding = 6
            torch.accessibilityLabel = L("Flashlight", "Taschenlampe")
            // State for VoiceOver and for the eye, and a target of at least 44 pt (IDEEN-12 C47).
            torch.accessibilityValue = L("off", "aus")
            torchButton = torch
            view.addSubview(torch)
            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                torch.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                torch.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                torch.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 20),
                torch.topAnchor.constraint(equalTo: g.topAnchor, constant: 12),
                torch.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -12),
            ])
            // VoiceOver: what to do first, then the light, then the way out.
            view.accessibilityElements = [hint, torch, close]
        }

        private func limitToFinder() {
            guard let preview, let output else { return }
            let rect = preview.metadataOutputRectConverted(fromLayerRect: finder.frame)
            sessionQueue.async { output.rectOfInterest = rect }
        }

        // iPad and landscape: the preview follows the view and the way the device is held.
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
            rotate()
            if session.isRunning { limitToFinder() }
            if view.accessibilityElements == nil { view.accessibilityElements = [hint, close] }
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

        private func toggleTorch() {
            guard let cam = camera, cam.hasTorch, (try? cam.lockForConfiguration()) != nil else { return }
            cam.torchMode = cam.torchMode == .on ? .off : .on
            cam.unlockForConfiguration()
            let on = cam.torchMode == .on
            torchButton?.accessibilityValue = on ? L("on", "an") : L("off", "aus")
            torchButton?.configuration?.image = UIImage(systemName: on ? "flashlight.on.fill" : "flashlight.off.fill")
        }

        // Hardware keyboard: Esc and ⌘. close the camera.
        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeByKey)),
             UIKeyCommand(input: ".", modifierFlags: .command, action: #selector(closeByKey))]
        }
        override var canBecomeFirstResponder: Bool { true }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); becomeFirstResponder() }
        @objc private func closeByKey() { finish { $0.cancel?(nil, false) } }

        /// Split View and Slide Over stop the camera: say why the picture is black.
        @objc private func interrupted(_ note: Notification) {
            let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            let reason = raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            DispatchQueue.main.async {
                let text = reason == .videoDeviceNotAvailableWithMultipleForegroundApps
                    ? L("The camera works in full screen only. Use the app full screen, or paste the code.", "Die Kamera geht nur im Vollbild. App im Vollbild nutzen oder den Code einfügen.")
                    : L("The camera is paused by iOS. Close other apps that use it, or paste the code.", "iOS hat die Kamera angehalten. Andere Apps mit Kamera schließen oder den Code einfügen.")
                self.show(text)
            }
        }
        @objc private func resumed() { DispatchQueue.main.async { self.show(self.aim, announce: false) } }

        private func show(_ text: String, announce: Bool = true) {
            hint.text = text
            if announce { UIAccessibility.post(notification: .announcement, argument: text) }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done else { return }
            // Several codes in the picture: a Deploy Center code wins over the others.
            let texts = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            guard let s = texts.first(where: { $0.contains("deploycenter-link:") }) ?? texts.first, s != rejected else { return }
            guard let why = found?(s) else { hit(); return }
            rejected = s
            show(why)
            if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            // After 4 s back to the aim, and the same code may be read again (a clock put right, a new code).
            resetHint?.cancel()
            let reset = DispatchWorkItem { [weak self] in
                guard let self, !self.done else { return }
                self.rejected = nil
                self.show(self.aim, announce: false)
            }
            resetHint = reset
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: reset)
        }

        /// A good code: the finder lights up green for a moment (not with Reduce Motion), then the camera closes.
        private func hit() {
            done = true
            guard !UIAccessibility.isReduceMotionEnabled else { done = false; finish { _ in }; return }
            finder.layer.borderColor = UIColor.systemGreen.cgColor
            UIView.animate(withDuration: 0.2) { self.finder.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.25) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.done = false; self.finish { _ in } }
        }

        private func finish(_ f: (ScannerController) -> Void) {
            guard !done else { return }
            done = true
            resetHint?.cancel()
            // The light would stay on after the camera closed.
            if let cam = camera, cam.hasTorch, cam.torchMode == .on, (try? cam.lockForConfiguration()) != nil {
                cam.torchMode = .off; cam.unlockForConfiguration()
            }
            sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
            f(self)
        }
    }
}
