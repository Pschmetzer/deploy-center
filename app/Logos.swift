// Deploy Center — Site logos: fetched from the site itself, kept on disk for a week.

import SwiftUI
import AppKit
import CryptoKit

// MARK: - Logos

extension NSImage {
    /// Mostly light and partly transparent: drawn on white it would vanish.
    var isLightOnClear: Bool {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var lum = 0.0, weight = 0.0, clear = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            if a < 0.1 { clear += 1; continue }
            // premultiplied: divide by alpha to get the colour back
            let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
            lum += (0.2126 * r + 0.7152 * g + 0.0722 * b) * a; weight += a
        }
        return clear > n * n / 8 && weight > 0 && lum / weight > 0.85
    }
}

/// Fetches the icon from the site itself (link rel="apple-touch-icon"/"icon", then the usual paths).
/// Without a domain or an icon: a letter on a colour derived from the name.
actor LogoCache {
    static let shared = LogoCache()
    /// With the time it was put here: a menu bar app runs for weeks, so memory expires like the file (`freshFor`).
    private var cache: [String: (image: NSImage?, at: Date)] = [:]
    private func memo(_ domain: String) -> NSImage?? {
        guard let hit = cache[domain] else { return nil }
        if Date().timeIntervalSince(hit.at) >= Self.freshFor(domain) { cache[domain] = nil; return nil }
        return .some(hit.image)
    }
    /// "Reload icon": forgets memory and file, the next `image(for:)` asks the site again.
    func reload(_ domain: String) {
        cache[domain] = nil; failedAt[domain] = nil
        try? FileManager.default.removeItem(at: Self.file(domain))
    }

    /// Logos are kept on disk for a week; an empty file remembers "this site has none".
    private static let dir = Store.cacheDir.appendingPathComponent("logos", isDirectory: true)
    /// 5 to 9 days, fixed per domain: logos fetched together do not all expire on the same day.
    private static func freshFor(_ domain: String) -> TimeInterval {
        let spread = domain.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 5
        return TimeInterval(5 + spread) * 24 * 3600
    }
    /// At most this many sites are asked at the same time; a list of 40 does not open 40 at once.
    private static let parallel = 4
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private func acquire() async {
        if running < Self.parallel { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    private func release() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
    /// The page is only read for its <link> tags; an icon is small.
    private static let pageLimit = 64 * 1024, iconLimit = 1024 * 1024

    /// Once at start: logos of sites not seen for a month go, so the folder does not grow for ever.
    nonisolated static func sweep() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for f in files {
            let at = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if Date().timeIntervalSince(at) > 30 * 24 * 3600 { try? fm.removeItem(at: f) }
        }
    }

    /// After a network error the site is asked again at the earliest after this long.
    private static let retryAfter: TimeInterval = 10 * 60
    private var failedAt: [String: Date] = [:]

    /// Frontend and backend of one site ask for the same logo at once: the second waits for the first.
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    func image(for domain: String) async -> NSImage? {
        if let hit = memo(domain) { return hit }
        if let running = inFlight[domain] { return await running.value }
        let task = Task { await self.load(domain) }
        inFlight[domain] = task
        let img = await task.value
        inFlight[domain] = nil
        return img
    }

    private func load(_ domain: String) async -> NSImage? {
        if let hit = memo(domain) { return hit }
        if let at = failedAt[domain], Date().timeIntervalSince(at) < Self.retryAfter { return stale(domain) }
        let file = Self.file(domain)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let at = attrs[.modificationDate] as? Date, Date().timeIntervalSince(at) < Self.freshFor(domain),
           let data = try? Data(contentsOf: file) {
            let img = data.isEmpty ? nil : NSImage(data: data)
            cache[domain] = (img, at)
            return img
        }
        await acquire()
        let (img, data, transient) = await fetch(domain)
        release()
        if img == nil && transient {
            // Offline, a timeout, 429 or 5xx: that says nothing about the site. Keep what is on disk
            // (even if older than a week) and ask again later instead of remembering "none" for a week.
            failedAt[domain] = Date()
            return stale(domain)
        }
        failedAt[domain] = nil
        cache[domain] = (img, Date())
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        try? (data ?? Data()).write(to: file, options: .atomic)
        return img
    }

    /// A hash of the domain as the file name: "..", slashes or odd characters in a configured domain never reach the path (IDEEN-11 219).
    private static func file(_ domain: String) -> URL {
        let h = SHA256.hash(data: Data(domain.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h)
    }

    /// The logo on disk, however old.
    private func stale(_ domain: String) -> NSImage? {
        guard let data = try? Data(contentsOf: Self.file(domain)), !data.isEmpty else { return nil }
        return NSImage(data: data)
    }

    /// Only https to a public host: a page's <link> (or a redirect) must not make the app ask
    /// localhost, the local network or a file.
    nonisolated static func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") || !host.contains(".") { return false }
        // IP literals: no loopback, private, link-local or unique-local ranges.
        if host.contains(":") { return false }   // IPv6 literal: never needed for an icon
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            let (a, b) = (parts[0], parts[1])
            if a == 10 || a == 127 || a == 0 || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)) { return false }
        }
        return true
    }

    /// The names resolve to public addresses: a host that looks public but points at localhost or the
    /// local network is refused. A name that does not resolve passes (the request fails by itself).
    nonisolated static func resolvesPublic(_ host: String) -> Bool {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return true }
        defer { freeaddrinfo(first) }
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let ai = p {
            if let sa = ai.pointee.ai_addr {
                if sa.pointee.sa_family == sa_family_t(AF_INET) {
                    let v4 = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                    if !publicV4(v4) { return false }
                } else if sa.pointee.sa_family == sa_family_t(AF_INET6) {
                    let b = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
                    if b.count == 16 {
                        if b[0..<15].allSatisfy({ $0 == 0 }) && (b[15] == 0 || b[15] == 1) { return false }      // :: and ::1
                        if b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) { return false }         // fc00::/7, fe80::/10
                        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {                // ::ffff:a.b.c.d
                            let v4 = UInt32(b[12]) << 24 | UInt32(b[13]) << 16 | UInt32(b[14]) << 8 | UInt32(b[15])
                            if !publicV4(v4) { return false }
                        }
                    }
                }
            }
            p = ai.pointee.ai_next
        }
        return true
    }
    private nonisolated static func publicV4(_ v: UInt32) -> Bool {
        let a = Int(v >> 24), b = Int((v >> 16) & 0xFF)
        return !(a == 10 || a == 127 || a == 0 || a >= 224 || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)))
    }

    /// Its own session: no shared cookies or cache with the rest of the app, nothing kept on disk.
    private static let session = URLSession(configuration: .ephemeral)

    /// Refuses a redirect to an address that `allowed` would refuse.
    private final class Guard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let u = request.url, LogoCache.allowed(u), LogoCache.resolvesPublic(u.host ?? "") else { return nil }
            return request
        }
    }

    /// The body on 200 (at most `limit` bytes, else nothing; with `cut` the first `limit` bytes:
    /// a front page's <head> is enough for the icon links); `transient` when the answer says
    /// nothing about the site (no answer, 429, 5xx).
    private func get(_ url: URL, limit: Int, cut: Bool = false) async -> (data: Data?, transient: Bool) {
        guard Self.allowed(url) else { return (nil, false) }
        // getaddrinfo blocks for seconds on a slow resolver: on a GCD thread, so neither this actor nor a thread of
        // Swift's small cooperative pool waits for it.
        let host = url.host ?? ""
        let isPublic = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .utility).async { c.resume(returning: Self.resolvesPublic(host)) }
        }
        guard isPublic else { return (nil, false) }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("DeployCenter (logo fetch; https://github.com/Pschmetzer/deploy-center)", forHTTPHeaderField: "User-Agent")
        guard let (bytes, resp) = try? await Self.session.bytes(for: req, delegate: Guard()),
              let http = resp as? HTTPURLResponse else { return (nil, true) }
        if http.statusCode == 429 || http.statusCode >= 500 { return (nil, true) }
        guard http.statusCode == 200 else { return (nil, false) }
        if !cut, http.expectedContentLength > Int64(limit) { bytes.task.cancel(); return (nil, false) }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(truncatingIfNeeded: http.expectedContentLength))))
        do {
            for try await b in bytes {
                data.append(b)
                if data.count >= limit, cut { bytes.task.cancel(); break }
                if data.count > limit { bytes.task.cancel(); return (nil, false) }
            }
        } catch { if !cut || data.isEmpty { return (nil, true) } }
        return (data.isEmpty ? nil : data, false)
    }

    /// The cache key of the repo owner's picture on GitHub, shown where the project's site has no icon.
    nonisolated static func ownerKey(_ repo: String?) -> String? {
        guard let repo, GitHost(repo: repo) == .github else { return nil }
        let parts = GitHost.web(repo).split(separator: "/")   // "https:", "github.com", owner, name
        guard parts.count >= 4, parts[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return "owner:" + parts[2].lowercased()
    }

    private func fetch(_ domain: String) async -> (NSImage?, Data?, transient: Bool) {
        if domain.hasPrefix("owner:") {
            guard let url = URL(string: "https://github.com/\(domain.dropFirst(6)).png?size=128") else { return (nil, nil, false) }
            let r = await get(url, limit: Self.iconLimit)
            if let data = r.data, let img = NSImage(data: data), img.size.width > 0 { return (img, data, false) }
            return (nil, nil, r.transient)
        }
        guard let base = URL(string: "https://\(domain)/") else { return (nil, nil, false) }
        var candidates: [URL] = []
        let page = await get(base, limit: Self.pageLimit, cut: true)
        if page.transient { return (nil, nil, true) }
        // Cut at the limit, maybe inside a character: decoded leniently.
        if let html = page.data, case let text = String(decoding: html, as: UTF8.self), !text.isEmpty {
            candidates += Self.iconLinks(in: text).compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }.filter(Self.allowed)
        }
        candidates += ["apple-touch-icon.png", "favicon.svg", "favicon.png", "favicon.ico"]
            .compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        var transient = false
        for url in candidates.prefix(8) {
            let r = await get(url, limit: Self.iconLimit)
            transient = transient || r.transient
            if let data = r.data, let img = NSImage(data: data), img.size.width > 0 { return (img, data, false) }
        }
        return (nil, nil, transient)
    }

    /// apple-touch-icon first: it is large and square.
    static func iconLinks(in html: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"<link[^>]+>"#, options: .caseInsensitive) else { return [] }
        let ns = html as NSString
        var touch: [String] = [], icons: [String] = []
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            let lower = tag.lowercased()
            guard lower.contains("icon"), let href = attr("href", in: tag) else { continue }
            if lower.contains("apple-touch-icon") { touch.append(href) } else { icons.append(href) }
        }
        return touch + icons
    }

    private static func attr(_ name: String, in tag: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: name + #"\s*=\s*["']([^"']+)["']"#, options: .caseInsensitive),
              let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) else { return nil }
        return (tag as NSString).substring(with: m.range(at: 1))
    }
}

struct Logo: View {
    let domain: String?
    let name: String
    /// Side of the tile; the main list uses 34, small lists (Daily Tasks) less.
    var size: CGFloat = 34
    /// Its owner's picture stands in where the site has no icon.
    var repo: String? = nil
    @State private var image: NSImage?
    /// Measured once when the logo arrives, not on every redraw.
    @State private var lightOnClear = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("demoMode") private var demoMode = false
    /// Settings → General: off, the app asks no project site for its icon.
    @AppStorage("loadLogos") private var loadLogos = true

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .padding(3)
                    // A white logo on a transparent ground disappears on white; it gets a dark one.
                    // In dark mode a soft grey instead of a bright white tile.
                    .background(RoundedRectangle(cornerRadius: 8).fill(lightOnClear ? Color(white: 0.18) : (scheme == .dark ? Color(white: 0.88) : Color.white)))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(color.gradient)
                Text(Self.initials(name))
                    .font(.system(size: size * (Self.initials(name).count > 1 ? 0.38 : 0.47), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
        // Decoration: the name next to it is read out already.
        .accessibilityHidden(true)
        .contextMenu {
            if let domain, !demoMode, loadLogos {
                Button(L("Reload icon", "Icon neu laden")) {
                    Task {
                        await LogoCache.shared.reload(domain)
                        await show()
                    }
                }
            }
        }
        // In demo mode no real logo, also not the one fetched before demo mode was switched on.
        .task(id: demoMode || !loadLogos ? nil : "\(domain ?? "") \(repo ?? "")") {
            guard !demoMode, loadLogos else { image = nil; return }
            await show()
        }
    }

    /// The site's icon, else its repo owner's picture.
    private func show() async {
        var img: NSImage?
        if let domain { img = await LogoCache.shared.image(for: domain) }
        if img == nil, let key = LogoCache.ownerKey(repo) { img = await LogoCache.shared.image(for: key) }
        lightOnClear = img?.isLightOnClear ?? false
        image = img
    }

    /// Up to two letters, one per word ("acme-web" → "AW"), so projects of one family do not all look alike.
    nonisolated static func initials(_ name: String) -> String {
        name.split(whereSeparator: { "-_. /".contains($0) }).prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    /// Follows the order of the letters too: two names with the same letters get different colors more often.
    private var color: Color {
        let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red, .mint, .cyan]
        let sum = name.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) }
        return palette[Int(sum.magnitude % UInt(palette.count))]
    }
}
