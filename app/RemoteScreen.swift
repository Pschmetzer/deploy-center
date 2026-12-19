// Deploy Center — the Mac screen on the iPhone (docs/REMOTE.md, package 7). Off unless the class "screen" is switched on. A session starts only
// after `screen.open` from a paired phone (signed, Face ID on the phone) was accepted by `deploys remote exec`: then this file opens a TLS 1.3
// listener with a certificate made for this session, writes where to connect into the Keychain channel (`screen.info`, valid 60 s, one token),
// and only the phone that signs token + challenge + certificate with its key gets frames. Peers outside the own network are refused.
// A menu bar item says "iPhone is watching" and ends it; a session ends after 30 minutes, on revoke or when the phone goes.

import AppKit
import Network
import ScreenCaptureKit
import CoreImage
import CryptoKit
import Security

@MainActor
final class RemoteScreen: NSObject, ObservableObject {
    static let shared = RemoteScreen()
    static let limit: TimeInterval = 1800

    @Published var watching: String?
    private var listener: NWListener?
    private var conn: NWConnection?
    private var stream: SCStream?
    private var output: FrameOut?
    private var item: NSStatusItem?
    private var timer: Timer?
    private var token = "", dev = "", control = false, nonce = Data(), fp = "", buffer = Data(), authed = false, deadline = Date.distantPast

    /// `screen.open` was accepted for this phone. Everything that can fail ends in `stop` with its reason in the journal.
    func open(dev: String) async {
        guard watching == nil, listener == nil else { return }
        let st = (try? await Tool.run(["remote", "screen", "status"], timeout: 20)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        guard st["dev"] as? String == dev, let exp = st["exp"] as? Int, exp > Int(Date().timeIntervalSince1970) else { return }
        guard CGPreflightScreenCaptureAccess() else { CGRequestScreenCaptureAccess(); await note("refused: Screen Recording is not allowed for Deploy Center"); return }
        control = (st["control"] as? Bool ?? false) && AXIsProcessTrusted()
        self.dev = dev; token = ScreenAuth.newToken(); authed = false; buffer = Data()
        do {
            let (identity, certDER) = try Self.makeIdentity()
            fp = ScreenAuth.fingerprint(certDER: certDER)
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
            let l = try NWListener(using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
            l.stateUpdateHandler = { [weak self] s in Task { @MainActor in self?.listenerState(s) } }
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.accept(c) } }
            listener = l; l.start(queue: .main)
            deadline = Date().addingTimeInterval(Self.limit)
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
            await note("opened for \(dev), waiting for the phone (control \(control ? "on" : "off"))")
        } catch { await stop("could not start: \(error.localizedDescription)") }
    }

    private func listenerState(_ s: NWListener.State) {
        switch s {
        case .ready:
            guard let port = listener?.port?.rawValue else { return }
            let hosts = Self.addresses()
            let info = ScreenInfo(dev: dev, hosts: hosts, port: Int(port), fp: fp, token: token, exp: Int(Date().timeIntervalSince1970) + 60, control: control)
            if let d = try? JSONEncoder().encode(info) { PhoneLink.writeItem("screen.info", d, label: "Deploy Center: Mac screen for the iPhone") }
        case .failed(let e): Task { await stop("listener failed: \(e)") }
        default: break
        }
    }

    private func accept(_ c: NWConnection) {
        guard conn == nil, case let .hostPort(host, _) = c.endpoint, ScreenNet.allowed(host: "\(host)".split(separator: "%").first.map(String.init) ?? "") else { c.cancel(); return }
        conn = c; listener?.newConnectionHandler = nil
        c.stateUpdateHandler = { [weak self] s in if case .failed = s { Task { @MainActor in await self?.stop("the phone went") } }; if case .cancelled = s { Task { @MainActor in await self?.stop("the phone went") } } }
        c.start(queue: .main)
        nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        send(.challenge, nonce)
        receive(c)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in if self?.authed == false { Task { @MainActor in await self?.stop("no valid answer in 15 s") } } }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            Task { @MainActor in
                guard let self, c === self.conn else { return }
                if let data { self.buffer.append(data); await self.handle() }
                if done || err != nil { await self.stop("the phone went") } else { self.receive(c) }
            }
        }
    }

    private func handle() async {
        guard let msgs = ScreenMsg.decode(&buffer) else { await stop("bad data from the phone"); return }
        for (t, p) in msgs {
            switch t {
            case .auth where !authed:
                guard let o = try? JSONSerialization.jsonObject(with: p) as? [String: String], let pem = try? String(contentsOfFile: Self.devicePEM(dev), encoding: .utf8),
                      let key = try? RemoteKey.publicKey(pem: pem),
                      ScreenAuth.verify(dev: o["dev"] ?? "", token: o["token"] ?? "", sig: o["sig"] ?? "", nonce: nonce, certFingerprint: fp, expectDev: dev, expectToken: token, key: key)
                else { await stop("the phone could not prove itself"); return }
                authed = true; token = ""   // one use: the token is gone
                PhoneLink.deleteItem("screen.info")
                await startCapture()
            case .input where authed && control: perform(ScreenInput.parse(p))
            case .bye: await stop("the phone ended it"); return
            default: break
            }
        }
    }

    private func send(_ t: ScreenMsg, _ d: Data) { conn?.send(content: ScreenMsg.encode(t, d), completion: .contentProcessed { _ in }) }

    // MARK: capture

    private func startCapture() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { await stop("no display"); return }
            let scale = min(1.0, 1280.0 / Double(display.width))
            let cfg = SCStreamConfiguration()
            cfg.width = Int(Double(display.width) * scale); cfg.height = Int(Double(display.height) * scale)
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 5); cfg.showsCursor = true; cfg.queueDepth = 3
            let out = FrameOut { [weak self] jpeg in Task { @MainActor in self?.send(.frame, jpeg) } }
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: nil)
            try s.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "screen.frames"))
            try await s.startCapture()
            stream = s; output = out
            send(.ready, (try? JSONSerialization.data(withJSONObject: ["w": cfg.width, "h": cfg.height, "control": control])) ?? Data())
            watching = dev; showItem(); await note("the phone watches")
        } catch { await stop("capture failed: \(error.localizedDescription)") }
    }

    private final class FrameOut: NSObject, SCStreamOutput {
        let emit: (Data) -> Void; let ctx = CIContext(); var busy = false
        init(_ e: @escaping (Data) -> Void) { emit = e }
        func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, !busy, let px = CMSampleBufferGetImageBuffer(b) else { return }
            busy = true; defer { busy = false }
            let img = CIImage(cvPixelBuffer: px)
            if let d = ctx.jpegRepresentation(of: img, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.5]) { emit(d) }
        }
    }

    // MARK: control (its own switch; needs Accessibility)

    private func perform(_ i: ScreenInput?) {
        guard let i else { return }
        let b = CGDisplayBounds(CGMainDisplayID())
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: b.minX + x * b.width, y: b.minY + y * b.height) }
        func mouse(_ type: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap) }
        switch i {
        case let .tap(x, y): mouse(.leftMouseDown, pt(x, y)); mouse(.leftMouseUp, pt(x, y))
        case let .drag(x, y, x2, y2):
            mouse(.leftMouseDown, pt(x, y)); mouse(.leftMouseDragged, pt(x2, y2)); mouse(.leftMouseUp, pt(x2, y2))
        case let .scroll(dy): CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(dy), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        case let .text(t):
            for u in t.utf16 {
                var c = u
                let d = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true), up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)
                d?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c); up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                d?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: ending, the menu bar notice, the journal

    private func tick() {
        if Date() > deadline { Task { await stop("the 30 minutes are over") } }
        if FileManager.default.fileExists(atPath: Self.dir + "/screen.stop") { try? FileManager.default.removeItem(atPath: Self.dir + "/screen.stop"); Task { await stop("ended from the iPhone or the Mac") } }
        if !FileManager.default.fileExists(atPath: Self.devicePEM(dev)) { Task { await stop("the phone was removed") } }
    }

    func stop(_ reason: String) async {
        guard listener != nil || conn != nil || stream != nil else { return }
        listener?.cancel(); listener = nil
        if let c = conn { send(.bye, Data(#"{"reason":"ended"}"#.utf8)); c.cancel() }; conn = nil
        try? await stream?.stopCapture(); stream = nil; output = nil
        timer?.invalidate(); timer = nil
        if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil }
        PhoneLink.deleteItem("screen.info")
        _ = try? await Tool.run(["remote", "screen", "revoke"], timeout: 20)
        let was = dev; watching = nil; token = ""; authed = false; dev = ""
        _ = was
        await note("ended: \(reason)")
    }

    private func showItem() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        i.button?.title = "● " + L("iPhone is watching", "iPhone sieht zu")
        let m = NSMenu()
        let end = NSMenuItem(title: L("Disconnect now", "Jetzt trennen"), action: #selector(endNow), keyEquivalent: ""); end.target = self
        m.addItem(end); i.menu = m; item = i
    }
    @objc private func endNow() { Task { await stop("ended on the Mac") } }

    private func note(_ s: String) async { _ = try? await Tool.run(["remote", "screen", "note", s], timeout: 20) }

    // MARK: pieces

    nonisolated static var dir: String { (ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"] ?? NSHomeDirectory() + "/.config/deploys") + "/remote" }
    nonisolated static func devicePEM(_ dev: String) -> String { dir + "/devices/\(dev).pem" }

    /// The addresses of this Mac a phone on the same network or Tailscale can reach; nothing public.
    nonisolated static func addresses() -> [String] {
        var out: [String] = []; var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0 else { return [] }
        defer { freeifaddrs(ifa) }
        var p = ifa
        while let c = p?.pointee {
            if c.ifa_addr.pointee.sa_family == UInt8(AF_INET), Int32(c.ifa_flags) & IFF_UP != 0, Int32(c.ifa_flags) & IFF_LOOPBACK == 0 {
                var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(c.ifa_addr, socklen_t(c.ifa_addr.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let s = String(cString: h); if ScreenNet.allowed(host: s), !out.contains(s) { out.append(s) }
                }
            }
            p = c.ifa_next.map { UnsafeMutablePointer(mutating: $0) }
        }
        return out
    }

    /// A key and a certificate for this session only (one day, never written outside a temporary folder that is removed at once).
    nonisolated static func makeIdentity() throws -> (SecIdentity, Data) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dc-screen-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pass = ScreenAuth.newToken()
        func openssl(_ a: [String]) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl"); p.arguments = a; p.environment = ["DCP": pass]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit(); if p.terminationStatus != 0 { throw NSError(domain: "screen", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "openssl"]) }
        }
        let k = tmp.appendingPathComponent("k.pem").path, c = tmp.appendingPathComponent("c.pem").path, x = tmp.appendingPathComponent("i.p12").path
        try openssl(["ecparam", "-genkey", "-name", "prime256v1", "-noout", "-out", k])
        try openssl(["req", "-new", "-x509", "-key", k, "-sha256", "-days", "1", "-subj", "/CN=deploy-center-screen", "-out", c])
        try openssl(["pkcs12", "-export", "-inkey", k, "-in", c, "-out", x, "-passout", "env:DCP"])
        var items: CFArray?
        guard SecPKCS12Import(try Data(contentsOf: URL(fileURLWithPath: x)) as CFData, [kSecImportExportPassphrase as String: pass] as CFDictionary, &items) == errSecSuccess,
              let d = (items as? [[String: Any]])?.first, let id = d[kSecImportItemIdentity as String] else { throw NSError(domain: "screen", code: 1, userInfo: [NSLocalizedDescriptionKey: "identity"]) }
        let identity = id as! SecIdentity
        var cert: SecCertificate?; SecIdentityCopyCertificate(identity, &cert)
        return (identity, SecCertificateCopyData(cert!) as Data)
    }
}
