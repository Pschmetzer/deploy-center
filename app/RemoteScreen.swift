// Deploy Center — the Mac screen on the iPhone (docs/REMOTE.md, package 7). Off unless the class "screen" is switched on. A session starts only
// after `screen.open` from a paired phone (signed, Face ID on the phone) was accepted by `deploys remote exec`: then this file opens a TLS 1.3
// listener with a certificate made for this session, writes where to connect into the Keychain channel (`screen.info`, valid 60 s, one token),
// and only the phone that signs token + challenge + certificate with its key gets frames. Peers outside the own network are refused.
// Until a connection has signed in it holds no place: each gets its own challenge and 15 s, may send one `auth` and nothing else
// (ScreenGate), and whatever it does wrong closes that connection only, never the session. A session nobody signs in to ends by itself.
// A menu bar item says "iPhone is watching" and ends it; a session ends after 30 minutes, on revoke or when the phone goes.

import AppKit
import Network
import ScreenCaptureKit
import CoreImage
import CryptoKit
import Security

/// One screen frame on its way at a time: of those that come meanwhile only the newest waits, so a slow network
/// never fills the memory or shows the phone an old screen, and the last picture still arrives. Pure.
struct FrameSlot {
    private var busy = false, next: Data?
    /// A new frame: what to send now, nil while one is under way.
    mutating func offer(_ d: Data) -> Data? {
        if busy { next = d; return nil }
        busy = true; return d
    }
    /// The one under way is gone: the frame that waited, if any.
    mutating func sent() -> Data? {
        let d = next; next = nil; busy = d != nil
        return d
    }
}

@MainActor
final class RemoteScreen: NSObject, ObservableObject {
    static let shared = RemoteScreen()
    static let limit: TimeInterval = 1800
    /// screen.info holds 60 s, an answer may take 15 s more: a session nobody signed in to by then ends.
    static let signInLimit: TimeInterval = 75

    @Published var watching: String?
    private var listener: NWListener?
    private var conn: NWConnection?
    private var stream: SCStream?
    private var output: FrameOut?
    private var frames = FrameSlot()
    private var item: NSStatusItem?
    private var timer: Timer?
    private var token = "", dev = "", control = false, fp = "", buffer = Data(), authed = false, deadline = Date.distantPast, signInBy = Date.distantPast
    /// This session: a timer of an earlier one never touches a later one.
    private var session = UUID()
    /// Connections that have not signed in yet, each with its own challenge and buffer. None of them is `conn`.
    private var pending: [ObjectIdentifier: Pending] = [:]
    private var refusals = 0

    @MainActor private final class Pending {
        let c: NWConnection; let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) }); var buffer = Data()
        init(_ c: NWConnection) { self.c = c }
    }

    /// `screen.open` was accepted for this phone. Everything that can fail ends in `stop` with its reason in the journal.
    func open(dev: String) async {
        guard watching == nil, listener == nil else { return }
        let st = (try? await Tool.run(["remote", "screen", "status"], timeout: 20)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        guard st["dev"] as? String == dev, let exp = st["exp"] as? Int, exp > Int(Date().timeIntervalSince1970) else { return }
        guard CGPreflightScreenCaptureAccess() else { CGRequestScreenCaptureAccess(); await note("refused: Screen Recording is not allowed for Deploy Center"); return }
        control = (st["control"] as? Bool ?? false) && AXIsProcessTrusted()
        self.dev = dev; token = ScreenAuth.newToken(); authed = false; buffer = Data(); pending = [:]; refusals = 0; session = UUID()
        do {
            let (identity, certDER) = try Self.makeIdentity()
            fp = ScreenAuth.fingerprint(certDER: certDER)
            guard let secIdentity = sec_identity_create(identity) else { throw NSError(domain: "screen", code: 2, userInfo: [NSLocalizedDescriptionKey: "identity"]) }
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secIdentity)
            let l = try NWListener(using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
            l.stateUpdateHandler = { [weak self] s in Task { @MainActor in self?.listenerState(s) } }
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in self?.accept(c) } }
            listener = l; l.start(queue: .main)
            deadline = Date().addingTimeInterval(Self.limit); signInBy = Date().addingTimeInterval(Self.signInLimit)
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

    /// A new connection gets a challenge and 15 s of its own. It takes the session only once it has signed in.
    private func accept(_ c: NWConnection) {
        guard listener != nil, conn == nil, pending.count < ScreenGate.maxPending, case let .hostPort(host, _) = c.endpoint,
              ScreenNet.allowed(host: "\(host)".split(separator: "%").first.map(String.init) ?? "") else { c.cancel(); return }
        let p = Pending(c), key = ObjectIdentifier(c), sid = session
        pending[key] = p
        c.stateUpdateHandler = { [weak self, weak c] s in
            switch s {
            case .failed, .cancelled: if let c { Task { @MainActor in await self?.gone(c) } }
            default: break
            }
        }
        c.start(queue: .main)
        c.send(content: ScreenMsg.encode(.challenge, p.nonce), completion: .contentProcessed { _ in })
        receive(c)
        // Bound to this session and this connection: it closes only this one, and only if it is still waiting.
        DispatchQueue.main.asyncAfter(deadline: .now() + ScreenGate.answerSeconds) { [weak self] in
            Task { @MainActor in
                guard let self, self.session == sid, self.pending[key]?.c === c else { return }
                self.drop(c, "no valid answer in 15 s")
            }
        }
    }

    /// A connection ended: the phone's ends the session, a waiting one is only forgotten.
    private func gone(_ c: NWConnection) async {
        if c === conn { await stop("the phone went") } else if pending[ObjectIdentifier(c)]?.c === c { pending[ObjectIdentifier(c)] = nil }
    }

    /// Closes a connection that has not signed in. The session goes on; the journal names the first few refusals.
    private func drop(_ c: NWConnection, _ reason: String?) {
        let key = ObjectIdentifier(c)
        guard pending[key]?.c === c else { return }
        pending[key] = nil; c.cancel()
        if let reason, refusals < 5 { refusals += 1; Task { await note("refused a connection: \(reason)") } }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            Task { @MainActor in
                guard let self else { return }
                if c === self.conn {
                    if let data { self.buffer.append(data); await self.handle() }
                } else if let p = self.pending[ObjectIdentifier(c)], p.c === c {
                    if let data { p.buffer.append(data); await self.handlePending(p) }
                } else { return }   // closed in the meantime
                if c === self.conn {
                    if done || err != nil { await self.stop("the phone went") } else { self.receive(c) }
                } else if self.pending[ObjectIdentifier(c)]?.c === c {
                    if done || err != nil { self.drop(c, nil) } else { self.receive(c) }
                }
            }
        }
    }

    /// Before the sign-in: one `auth` and nothing else. A wrong one closes this connection, not the session.
    private func handlePending(_ p: Pending) async {
        switch ScreenGate.beforeSignIn(&p.buffer) {
        case .wait: return
        case .close: drop(p.c, "data other than the sign-in")
        case .auth(let payload):
            guard signedIn(payload, nonce: p.nonce) else { drop(p.c, "a sign-in that does not fit"); return }
            pending[ObjectIdentifier(p.c)] = nil
            for o in pending.values { o.c.cancel() }; pending = [:]   // the place is taken: the others go
            conn = p.c; buffer = Data(); authed = true; token = ""   // one use: the token is gone
            PhoneLink.deleteItem("screen.info")
            await startCapture()
        }
    }

    private func signedIn(_ payload: Data, nonce: Data) -> Bool {
        guard !authed, !token.isEmpty, let o = try? JSONSerialization.jsonObject(with: payload) as? [String: String],
              let pem = try? String(contentsOfFile: Self.devicePEM(dev), encoding: .utf8), let key = try? RemoteKey.publicKey(pem: pem) else { return false }
        return ScreenAuth.verify(dev: o["dev"] ?? "", token: o["token"] ?? "", sig: o["sig"] ?? "", nonce: nonce, certFingerprint: fp, expectDev: dev, expectToken: token, key: key)
    }

    /// After the sign-in: the phone's own messages. Only the signed-in phone gets here.
    private func handle() async {
        guard let msgs = ScreenMsg.decode(&buffer) else { await stop("bad data from the phone"); return }
        for (t, p) in msgs {
            switch t {
            case .input where control: perform(ScreenInput.parse(p))
            case .bye: await stop("the phone ended it"); return
            default: break
            }
        }
    }

    private func send(_ t: ScreenMsg, _ d: Data) { conn?.send(content: ScreenMsg.encode(t, d), completion: .contentProcessed { _ in }) }

    private func offer(_ jpeg: Data) { if let d = frames.offer(jpeg) { sendFrame(d) } }

    private func sendFrame(_ jpeg: Data) {
        guard let c = conn else { return }
        c.send(content: ScreenMsg.encode(.frame, jpeg), completion: .contentProcessed { [weak self] _ in
            Task { @MainActor [weak self] in
                // A connection of an earlier session frees nothing in this one.
                guard let self, c === self.conn, let next = self.frames.sent() else { return }
                self.sendFrame(next)
            }
        })
    }

    // MARK: capture

    private func startCapture() async {
        // Remembered before the awaits: stop() (revoke, the phone leaving) gives the session a new id, and then nothing below may be set.
        let sid = session
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard session == sid else { return }
            // The main display: perform() turns the phone's taps into points on it, so the picture must be of it too.
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { await stop("no display"); return }
            let scale = min(1.0, 1280.0 / Double(display.width))
            let cfg = SCStreamConfiguration()
            cfg.width = Int(Double(display.width) * scale); cfg.height = Int(Double(display.height) * scale)
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 5); cfg.showsCursor = true; cfg.queueDepth = 3
            frames = FrameSlot()
            let out = FrameOut { [weak self] jpeg in Task { @MainActor in self?.offer(jpeg) } }
            let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: nil)
            try s.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "screen.frames"))
            try await s.startCapture()
            // Ended while the capture was starting: the new stream is stopped at once and nothing is set (else the Mac records on with nobody watching).
            guard session == sid else { try? await s.stopCapture(); return }
            stream = s; output = out
            send(.ready, (try? JSONSerialization.data(withJSONObject: ["w": cfg.width, "h": cfg.height, "control": control])) ?? Data())
            watching = dev; showItem(); await note("the phone watches")
        } catch { if session == sid { await stop("capture failed: \(error.localizedDescription)") } }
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
        case let .key(key):
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: key.code, keyDown: down)?.post(tap: .cghidEventTap) }
        }
    }

    // MARK: ending, the menu bar notice, the journal

    private func tick() {
        if Date() > deadline { Task { await stop("the 30 minutes are over") } }
        if !authed, Date() > signInBy { Task { await stop("no phone signed in in time") } }
        if FileManager.default.fileExists(atPath: Self.dir + "/screen.stop") { try? FileManager.default.removeItem(atPath: Self.dir + "/screen.stop"); Task { await stop("ended from the iPhone or the Mac") } }
        if !FileManager.default.fileExists(atPath: Self.devicePEM(dev)) { Task { await stop("the phone was removed") } }
    }

    func stop(_ reason: String) async {
        guard listener != nil || conn != nil || stream != nil || !pending.isEmpty else { return }
        listener?.cancel(); listener = nil; session = UUID()
        for p in pending.values { p.c.cancel() }; pending = [:]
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

    /// Without "memory only" macOS files every imported key and certificate in the login keychain and keeps them.
    nonisolated static func importOptions(_ pass: String) -> [String: Any] {
        [kSecImportExportPassphrase as String: pass, kSecImportToMemoryOnly as String: true]
    }

    /// A key and a certificate for this session only (one day; on disk only in a temporary folder that is removed at once).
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
        let fail = NSError(domain: "screen", code: 1, userInfo: [NSLocalizedDescriptionKey: "identity"])
        // No force cast: the item is checked to be a SecIdentity before it is used as one.
        guard SecPKCS12Import(try Data(contentsOf: URL(fileURLWithPath: x)) as CFData, importOptions(pass) as CFDictionary, &items) == errSecSuccess,
              let d = (items as? [[String: Any]])?.first, let item = d[kSecImportItemIdentity as String] else { throw fail }
        let ref = item as AnyObject
        guard CFGetTypeID(ref) == SecIdentityGetTypeID() else { throw fail }
        let identity = unsafeDowncast(ref, to: SecIdentity.self)
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { throw fail }
        return (identity, SecCertificateCopyData(cert) as Data)
    }
}
