// Deploy Center for iPhone — the Mac screen (docs/REMOTE.md, package 7). "Open" sends `screen.open` (signed, Face ID) through the Keychain
// channel; the Mac answers with `screen.info` (addresses of its own network, port, the certificate's fingerprint, a one-time token). The
// phone connects over TLS 1.3 and trusts exactly that certificate (no CA), answers the Mac's challenge with a signature of its key and then
// gets JPEG frames. A tap or drag is sent back only when the Mac has control switched on.
import SwiftUI
import Network
import CryptoKit

@MainActor
final class ScreenSession: ObservableObject {
    @Published var image: UIImage?
    @Published var status = ""
    @Published var control = false
    @Published var live = false
    private var conn: NWConnection?
    /// The connection stood once: an end now ends the session; before that the next address is tried.
    private var connected = false
    private var info: ScreenInfo?
    private var buffer = Data()

    func open() async {
        status = L("Asking the Mac …", "Frage den Mac …"); image = nil
        guard await RemoteOutbox.shared.send("screen.open", title: L("Open the Mac screen", "Mac-Bildschirm öffnen")) != nil else { status = RemoteOutbox.shared.problem ?? ""; return }
        for _ in 0..<30 {
            try? await Task.sleep(for: .seconds(2))
            if let d = PhoneLink.readItem("screen.info"), let i = try? JSONDecoder().decode(ScreenInfo.self, from: d), i.dev == RemoteOutbox.shared.deviceID, i.usable(now: Int(Date().timeIntervalSince1970)) { info = i; connect(i, hostIndex: 0); return }
        }
        status = L("The Mac did not answer. Is sharing the screen switched on there?", "Der Mac hat nicht geantwortet. Ist das Teilen des Bildschirms dort eingeschaltet?")
    }

    private func connect(_ i: ScreenInfo, hostIndex: Int) {
        guard hostIndex < i.hosts.count else { status = L("No address of the Mac could be reached (same Wi-Fi or Tailscale?).", "Keine Adresse des Mac war erreichbar (gleiches WLAN oder Tailscale?)."); return }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let pinned = i.fp
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, done in
            let t = sec_trust_copy_ref(trust).takeRetainedValue()
            let chain = (SecTrustCopyCertificateChain(t) as? [SecCertificate]) ?? []
            done(chain.first.map { ScreenAuth.fingerprint(certDER: SecCertificateCopyData($0) as Data) == pinned } ?? false)
        }, .main)
        let c = NWConnection(host: NWEndpoint.Host(i.hosts[hostIndex]), port: NWEndpoint.Port(rawValue: UInt16(i.port))!, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
        conn = c; buffer = Data(); connected = false
        c.stateUpdateHandler = { [weak self] s in
            Task { @MainActor in
                guard let self, c === self.conn else { return }
                switch s {
                case .ready: self.connected = true; self.status = L("Connected, waiting for the Mac …", "Verbunden, warte auf den Mac …")
                case .failed, .waiting:
                    if self.connected { self.close(L("The connection to the Mac was lost.", "Die Verbindung zum Mac ist abgebrochen.")) }
                    else { c.cancel(); self.conn = nil; self.connect(i, hostIndex: hostIndex + 1) }
                default: break
                }
            }
        }
        c.start(queue: .main); receive(c)
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, done, err in
            Task { @MainActor in
                guard let self, c === self.conn else { return }
                if let data { self.buffer.append(data); self.handle(c) }
                if done || err != nil {
                    if self.live { self.close(L("The Mac ended it.", "Der Mac hat beendet.")) }
                    else if self.connected { self.close(L("The Mac ended it before a picture came. Is this iPhone paired and screen sharing still on?",
                                                        "Der Mac hat beendet, bevor ein Bild kam. Ist dieses iPhone gekoppelt und das Teilen noch an?")) }
                } else { self.receive(c) }
            }
        }
    }

    private func handle(_ c: NWConnection) {
        guard let msgs = ScreenMsg.decode(&buffer), let i = info else { close(L("Bad data.", "Ungültige Daten.")); return }
        for (t, p) in msgs {
            switch t {
            case .challenge:
                guard let sig = try? RemoteIdentity.sign(ScreenAuth.message(token: i.token, nonce: p, certFingerprint: i.fp)),
                      let d = try? JSONSerialization.data(withJSONObject: ["dev": i.dev, "token": i.token, "sig": sig.base64EncodedString()]) else { close(L("Could not sign.", "Signieren fehlgeschlagen.")); return }
                c.send(content: ScreenMsg.encode(.auth, d), completion: .contentProcessed { _ in })
            case .ready:
                control = ((try? JSONSerialization.jsonObject(with: p)) as? [String: Any])?["control"] as? Bool ?? false
                live = true; status = ""
            case .frame: if let img = UIImage(data: p) { image = img }
            case .bye: close(L("The Mac ended it.", "Der Mac hat beendet.")); return
            default: break
            }
        }
    }

    func send(_ i: ScreenInput) { guard control else { return }; conn?.send(content: ScreenMsg.encode(.input, i.json), completion: .contentProcessed { _ in }) }

    func close(_ why: String = "") {
        conn?.send(content: ScreenMsg.encode(.bye, Data("{}".utf8)), completion: .contentProcessed { _ in })
        conn?.cancel(); conn = nil; live = false; info = nil
        image = nil; control = false    // no stale picture or text field: the reason shows in its place
        status = why
    }
}

struct RemoteScreenView: View {
    @StateObject private var s = ScreenSession()
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 8) {
            if let img = s.image {
                GeometryReader { geo in
                    let fit = Self.fit(img.size, in: geo.size)
                    Image(uiImage: img).resizable().scaledToFit().frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                            guard s.control, fit.width > 0 else { return }
                            func n(_ p: CGPoint) -> (Double, Double) { (min(1, max(0, (p.x - fit.minX) / fit.width)), min(1, max(0, (p.y - fit.minY) / fit.height))) }
                            let a = n(v.startLocation), b = n(v.location)
                            if hypot(v.translation.width, v.translation.height) < 8 { s.send(.tap(x: a.0, y: a.1)) } else { s.send(.drag(x: a.0, y: a.1, x2: b.0, y2: b.1)) }
                        })
                }
                if s.control {
                    HStack {
                        TextField(L("Type on the Mac", "Am Mac tippen"), text: $typed).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button(L("Send", "Senden")) { if !typed.isEmpty { s.send(.text(String(typed.prefix(200)))); typed = "" } }
                        Button("↑") { s.send(.scroll(dy: 200)) }; Button("↓") { s.send(.scroll(dy: -200)) }
                    }.padding(.horizontal)
                }
            } else {
                Spacer()
                Text(s.status.isEmpty ? L("Opens your Mac's screen on this iPhone. Needs \"Share the screen\" switched on at the Mac, Face ID here, and the same network or Tailscale. It ends after 30 minutes.",
                                          "Zeigt den Bildschirm deines Mac auf diesem iPhone. Braucht am Mac den Schalter „Bildschirm teilen“, hier Face ID und das gleiche Netz oder Tailscale. Endet nach 30 Minuten.") : s.status)
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                Spacer()
            }
            Button(s.live ? L("Close", "Schließen") : L("Open the Mac screen", "Mac-Bildschirm öffnen"), role: s.live ? .destructive : nil) {
                if s.live { s.close() } else { Task { await s.open() } }
            }.buttonStyle(.borderedProminent).padding(.bottom)
        }
        .navigationTitle(L("Mac screen", "Mac-Bildschirm"))
        .onDisappear { if s.live { s.close() } }
    }

    /// Where the picture sits inside the box (the touch is a fraction of the picture, not of the box).
    static func fit(_ image: CGSize, in box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let k = min(box.width / image.width, box.height / image.height)
        let w = image.width * k, h = image.height * k
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }
}
