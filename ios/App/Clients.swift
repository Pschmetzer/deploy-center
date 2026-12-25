// Deploy Center for iPhone — The three REST APIs, called directly with the person's own tokens.
// The calls follow the `deploys` CLI of the Mac app, so both decide "waiting" the same way.

import CryptoKit
import Foundation

typealias JSON = [String: Any]

struct APIError: LocalizedError {
    let status: Int
    let message: String
    /// GitHub answers a spent rate limit with 403 and X-RateLimit-Remaining: 0, others with 429.
    /// The status stays as it came: callers decide by it.
    var rateLimited = false
    /// When the limit is free again, if the answer said so (`Retry-After`, `x-ratelimit-reset`).
    var retryAt: Date? = nil

    /// What to do about it, not only the HTTP code.
    var errorDescription: String? {
        // Thrown with the time it is free again (HTTP.limitText).
        if rateLimited && !message.isEmpty { return message }
        if rateLimited || status == 429 { return L("Rate limit reached. Try again later.", "Limit erreicht. Versuch es später noch einmal.") }
        switch status {
        case 0: return message
        case 401: return L("The key was refused: wrong or expired (HTTP 401). Check it in Settings.",
                           "Der Schlüssel wurde abgelehnt: falsch oder abgelaufen (HTTP 401). In den Einstellungen prüfen.")
        case 403: return L("The key lacks the rights for this (HTTP 403): \(message)",
                           "Dem Schlüssel fehlen die Rechte dafür (HTTP 403): \(message)")
        case 404: return L("Not found (HTTP 404): \(message)", "Nicht gefunden (HTTP 404): \(message)")
        case 500...: return L("The service has a problem (HTTP \(status)). Try again later.",
                              "Der Dienst hat ein Problem (HTTP \(status)). Versuch es später noch einmal.")
        default: return "HTTP \(status): \(message)"
        }
    }
    /// A key problem the person can fix in Settings.
    var isAuth: Bool { !rateLimited && (status == 401 || status == 403) }
}

/// What a refused GitHub call needs, from its answer's headers. Vercel and Render keys have no scopes to name.
enum NeededRights {
    /// <fineGrained> (X-Accepted-GitHub-Permissions): "contents=read", several needed with ",", other ways with ";".
    /// <classic> (X-Accepted-OAuth-Scopes): scopes of which one is enough. Nil when neither names one, or the text
    /// holds anything else than GitHub's names.
    static func text(fineGrained: String?, classic: String?) -> String? {
        func parts(_ s: String?, _ separator: Character) -> [String] {
            guard let s, s.count <= 200, s.allSatisfy({ ($0.isASCII && $0.isLetter) || "_=,; :".contains($0) }) else { return [] }
            return s.split(separator: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let sets = parts(fineGrained, ";").map { parts($0, ",").joined(separator: " + ") }
        if !sets.isEmpty {
            let list = sets.joined(separator: L(" or ", " oder "))
            return L("The token needs the permission \(list).", "Das Token braucht das Recht \(list).")
        }
        let scopes = parts(classic, ",")
        guard !scopes.isEmpty else { return nil }
        let list = scopes.joined(separator: L(" or ", " oder "))
        return L("The token needs the scope \(list).", "Das Token braucht den Scope \(list).")
    }
}

/// A POST that failed without a clear "no": the request may have arrived and started a build anyway.
/// A lost connection, a timeout and a 5xx from the service or a gateway (502, 504) all qualify.
func deployMayHaveStarted(_ error: Error) -> Bool {
    if let u = error as? URLError { return u.code != .cancelled }
    if let e = error as? APIError { return e.status >= 500 && !e.rateLimited }
    return false
}

/// What to say when the answer to "cancel" got lost: the host may have stopped the build all the same. Nil when the
/// host answered (or was never asked): then the error itself is the message.
func lostCancelText(_ error: Error, _ name: String) -> String? {
    guard deployMayHaveStarted(error) else { return nil }
    return L("No answer to the cancel of \(name). Check whether the build still runs.",
             "Keine Antwort auf den Abbruch von \(name). Prüfe, ob der Build noch läuft.")
}

/// What `follow` does with a failed poll.
enum PollFailure: Equatable {
    case stop                 // a refused key or a deploy that is gone: polling will not help
    case wait(TimeInterval)   // rate limited until then
    case retry                // a transient error: the next poll tries again
    /// A 404 right after the start can still be the provider catching up: the first 15 s do not count.
    static func decide(_ error: Error, elapsed: TimeInterval, now: Date = Date()) -> PollFailure {
        guard let e = error as? APIError else { return .retry }
        if e.rateLimited { return .wait(max(1, e.retryAt.map { $0.timeIntervalSince(now) } ?? 0)) }
        if e.isAuth || e.status == 401 { return .stop }
        if e.status == 404 && elapsed > 15 { return .stop }
        return .retry
    }
}

/// A read that was given up because its view went away (or the pull was repeated): no error to show.
func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

/// A network error in words; everything else as it describes itself.
func explain(_ error: Error) -> String {
    if let u = error as? URLError {
        switch u.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return L("No connection to the internet.", "Keine Verbindung zum Internet.")
        case .timedOut: return L("No answer in time. Try again.", "Keine Antwort in der Zeit. Versuch es noch einmal.")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return L("The service cannot be reached.", "Der Dienst ist nicht erreichbar.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected:
            // An untrusted certificate in a company network: TLS inspection by a proxy (IDEEN-74 I673).
            if let hint = NetGuard.tlsHint(urlErrorCode: u.code.rawValue), u.code == .serverCertificateUntrusted { return hint }
            return L("The secure connection failed. A network with a login page or a proxy can cause this.",
                     "Die sichere Verbindung ist fehlgeschlagen. Ein Netz mit Anmeldeseite oder ein Proxy kann der Grund sein.")
        case .cancelled: return L("Canceled.", "Abgebrochen.")
        case .cannotParseResponse, .badServerResponse:
            return L("The answer could not be read. Try again.", "Die Antwort konnte nicht gelesen werden. Versuch es noch einmal.")
        case .internationalRoamingOff:
            return L("Data roaming is off, so there is no connection.", "Datenroaming ist aus, daher gibt es keine Verbindung.")
        case .callIsActive:
            return L("A phone call is active and blocks the data connection. Try again after it.", "Ein Anruf blockiert die Datenverbindung. Versuch es danach noch einmal.")
        default: break
        }
    }
    // HTML from a login page or a proxy instead of JSON.
    if error is DecodingError || (error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == 3840 {
        return L("The answer is not JSON. Is this network asking for a login?", "Die Antwort ist kein JSON. Verlangt dieses Netz eine Anmeldung?")
    }
    return error.localizedDescription
}

/// Follows a redirect only to the same host over HTTPS; to any other host none is followed, so the key in the
/// Authorization header never goes there (IDEEN-74 I707–I709). The decision is NetGuard's, tested on its own.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = RedirectGuard()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        let from = task.originalRequest?.url
        guard NetGuard.followRedirect(from: from, to: request.url) else { return nil }
        var next = request
        if NetGuard.redirectHeaders(next.allHTTPHeaderFields ?? [:], from: from, to: request.url)["Authorization"] == nil {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return next
    }
}

/// One small HTTP helper: Bearer token, JSON in and out. GETs are retried twice on 5xx, 429 and a
/// dropped connection; a POST never, it may already have started a build.
struct HTTP {
    let base: String
    let token: String
    var extraHeaders: [String: String] = [:]
    /// Ask with `If-None-Match` and reuse the answer on 304 (GitHub: with a token, a 304 does not count against the limit).
    var conditional = false
    /// Tests pass a session that answers from recorded JSON.
    var session: URLSession = HTTP.defaultSession

    /// No disk cache: GitHub sends `max-age=60`, so a cached branch head could hide a fresh push,
    /// and answers with commit texts would otherwise lie on the disk. ETags are kept in memory only.
    /// Waits for a connection instead of failing at once.
    static let defaultSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.waitsForConnectivity = true
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 60
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        c.httpAdditionalHeaders = ["User-Agent": "DeployCenter-iOS/\(v)"]
        return URLSession(configuration: c)
    }()
    /// For what must not wait for a network: writes (a deploy that starts a minute later is a surprise) and
    /// the background refresh (about 30 s in all).
    static let noWaitSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 60
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        c.httpAdditionalHeaders = ["User-Agent": "DeployCenter-iOS/\(v)"]
        return URLSession(configuration: c)
    }()
    /// Set for the background refresh (about 30 s in all): shorter waits, so one slow call cannot use it up.
    @TaskLocal static var inBackground = false
    /// Longer waits than this are not slept through: the call fails with the time.
    static var longestWait: Double { inBackground ? 2 : 8 }
    /// The company's timeout for slow proxies (MDM requestTimeoutSeconds, IDEEN-74 I674) holds in the foreground.
    static var timeout: TimeInterval { inBackground ? 10 : NetGuard.timeout(managed: ManagedConfig.current.requestTimeoutSeconds, own: 30) }
    /// A dropped connection is tried again (GETs only).
    private static let retryable: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed]

    func request(_ method: String, _ path: String, body: Any? = nil) async throws -> Any {
        try await send(method, path, body: body).json
    }

    /// An id, repository or commit from an API answer goes into paths: none may step out of its segment ("..", "#").
    static func safePath(_ path: String) -> Bool {
        !path.contains("#") && !path.prefix(while: { $0 != "?" }).split(separator: "/").contains { $0 == ".." || $0 == "." }
    }

    func send(_ method: String, _ path: String, body: Any? = nil) async throws -> (json: Any, response: HTTPURLResponse?) {
        guard Self.safePath(path), let url = URL(string: base + path) else { throw APIError(status: 0, message: L("Bad URL.", "Ungültige URL.")) }
        var r = URLRequest(url: url, timeoutInterval: Self.timeout)
        r.httpMethod = method
        // No header at all without a token: GitHub answers an empty "Bearer " with 401.
        if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in extraHeaders { r.setValue(v, forHTTPHeaderField: k) }
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        // Tests pass their own session: only the default one is swapped.
        let via = session === HTTP.defaultSession && (method != "GET" || Self.inBackground) ? HTTP.noWaitSession : session
        let tag = conditional && method == "GET" ? ETags.shared.key(url, token) : nil
        let cached = tag.flatMap { ETags.shared.get($0) }
        if let cached { r.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        var attempt = 0
        while true {
            attempt += 1
            let fresh: Data, resp: URLResponse
            let started = Date()
            // A redirect is followed only to the same host over HTTPS (RedirectGuard, IDEEN-74 I707).
            do { (fresh, resp) = try await via.data(for: r, delegate: RedirectGuard.shared) }
            catch let e as URLError {
                NetLog.shared.note(method: method, url: url, status: 0, ms: Int(Date().timeIntervalSince(started) * 1000), bytes: 0,
                                   kind: NetGuard.kind(urlErrorCode: e.code.rawValue).rawValue)
                if NetGuard.mayRetry(method: method), attempt < 3, Self.retryable.contains(e.code),
                   let wait = NetGuard.backoff(attempt: attempt, retryAfter: nil, longest: Self.longestWait, jitter: Double.random(in: 0...1)) {
                    try await Task.sleep(for: .seconds(wait)); continue
                }
                throw e
            }
            let http = resp as? HTTPURLResponse
            NetLog.shared.note(method: method, url: url, status: http?.statusCode ?? 0, ms: Int(Date().timeIntervalSince(started) * 1000), bytes: fresh.count)
            // An answer this large is not read on (a broken proxy, or a network that wants the memory): I704.
            if NetGuard.tooLarge(bytes: fresh.count, expected: resp.expectedContentLength) {
                throw APIError(status: 0, message: NetGuard.tooLargeText)
            }
            // A Wi-Fi login page instead of the API's JSON: say so instead of "not JSON" (I735).
            if let http, NetGuard.captivePortal(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), body: fresh) {
                throw APIError(status: 0, message: NetGuard.captiveText)
            }
            if let http, let h = url.host { KeyHealth.note(host: h) { http.value(forHTTPHeaderField: $0) } }
            ServerClock.note(http?.value(forHTTPHeaderField: "Date"))
            var code = http?.statusCode ?? 0
            var data = fresh
            // Unchanged since the last read: the answer kept in memory.
            if code == 304, let cached { code = 200; data = cached.data }
            let limited = code == 429 || Self.rateLimited(http)
            // Never retry a POST: it may already have started a build.
            if NetGuard.mayRetry(method: method), attempt < 3, limited || code >= 500,
               let wait = NetGuard.backoff(attempt: attempt + 1, retryAfter: Self.retryAfter(http), longest: Self.longestWait, jitter: Double.random(in: 0...1)) {
                try await Task.sleep(for: .seconds(wait)); continue
            }
            guard (200..<300).contains(code) else {
                if limited {
                    throw APIError(status: code, message: Self.limitText(http), rateLimited: true,
                                   retryAt: Self.retryAfter(http).map { Date().addingTimeInterval($0) })
                }
                let obj = try? JSONSerialization.jsonObject(with: data) as? JSON
                let raw = ((obj?["error"] as? JSON)?["message"] as? String) ?? (obj?["message"] as? String)
                    ?? Self.plainBody(data)
                // An error text can echo a token or a header: it goes through the log masking before a toast shows it (IDEEN-12 C18).
                var msg = LogMask.mask(String(raw.prefix(300))) ?? ""
                // A refused right: GitHub says in a header which one the call needs.
                if code == 403, !limited, let need = NeededRights.text(fineGrained: http?.value(forHTTPHeaderField: "x-accepted-github-permissions"),
                                                                       classic: http?.value(forHTTPHeaderField: "x-accepted-oauth-scopes")) {
                    msg = msg.isEmpty ? need : msg + " · " + need
                }
                throw APIError(status: code, message: msg, rateLimited: limited)
            }
            if let tag, http?.statusCode == 200, let etag = http?.value(forHTTPHeaderField: "etag") {
                ETags.shared.set(tag, etag: etag, data: data)
            }
            if data.isEmpty { return (JSON(), http) }
            return (try JSONSerialization.jsonObject(with: data), http)
        }
    }

    /// GitHub's primary limit comes as 403 (or 429) with `x-ratelimit-remaining: 0`.
    /// The start of a plain-text error body. An HTML page (a proxy or CDN error) says nothing: empty then.
    static func plainBody(_ data: Data) -> String {
        let t = (String(data: data.prefix(200), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("<") ? "" : t
    }
    static func rateLimited(_ r: HTTPURLResponse?) -> Bool {
        guard let r, r.statusCode == 403 || r.statusCode == 429 else { return false }
        return r.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" || r.value(forHTTPHeaderField: "retry-after") != nil
    }
    /// Seconds to wait: `Retry-After` (seconds or a date), else GitHub's `x-ratelimit-reset` (epoch seconds).
    static func retryAfter(_ r: HTTPURLResponse?) -> Double? {
        guard let r else { return nil }
        if let v = r.value(forHTTPHeaderField: "retry-after") {
            if let s = Double(v.trimmingCharacters(in: .whitespaces)) { return max(0, s) }
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let d = f.date(from: v) { return max(0, d.timeIntervalSinceNow) }
        }
        if r.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0",
           let reset = r.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init) {
            return max(0, reset - Date().timeIntervalSince1970)
        }
        return nil
    }
    static func limitText(_ r: HTTPURLResponse?) -> String {
        guard let wait = retryAfter(r) else { return L("Rate limit reached. Try again later.", "Abruflimit erreicht. Später erneut versuchen.") }
        let at = Date().addingTimeInterval(wait).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        return L("Rate limit reached, free again at \(at).", "Abruflimit erreicht, wieder frei um \(at).")
    }
    func get(_ path: String) async throws -> Any { try await request("GET", path) }
}

/// GitHub's ETags and the answers they belong to, in memory only (gone when the app quits).
/// Keyed by token and URL, so an answer read with one token never serves another.
final class ETags: @unchecked Sendable {
    static let shared = ETags()
    private let lock = NSLock()
    private var items: [String: (etag: String, data: Data)] = [:]
    private var order: [String] = []
    private let limit = 500
    /// A `compare` answer can hold 250 commits: the count alone does not bound the memory.
    private let byteLimit = 4_000_000
    private var bytes = 0

    /// Two tokens never share an entry, and the token itself is not part of the key: a piece of its SHA-256.
    func key(_ url: URL, _ token: String) -> String {
        SHA256.hex(token).prefix(16) + " " + url.absoluteString
    }
    func get(_ k: String) -> (etag: String, data: Data)? { lock.lock(); defer { lock.unlock() }; return items[k] }
    func set(_ k: String, etag: String, data: Data) {
        lock.lock(); defer { lock.unlock() }
        if let old = items[k] { bytes -= old.data.count } else { order.append(k) }
        items[k] = (etag, data); bytes += data.count
        while order.count > limit || (bytes > byteLimit && order.count > 1) {
            let gone = order.removeFirst()
            if let o = items.removeValue(forKey: gone) { bytes -= o.data.count }
        }
    }
    func removeAll() { lock.lock(); items = [:]; order = []; bytes = 0; lock.unlock() }
}

extension Dictionary where Key == String, Value == Any {
    subscript(path p: String) -> Any? {
        var cur: Any? = self
        for k in p.split(separator: ".") { cur = (cur as? JSON)?[String(k)] }
        return cur
    }
    func str(_ p: String) -> String? { self[path: p] as? String }
    func int(_ p: String) -> Int? { (self[path: p] as? NSNumber)?.intValue }
}

/// Made once: a load reads hundreds of dates. ISO8601DateFormatter is safe to share between threads.
private let isoFractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
}()
private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
}()

func isoDate(_ s: String?) -> Date? {
    guard let s else { return nil }
    return isoFractional.date(from: s) ?? isoPlain.date(from: s)
}

/// The first line of a commit message, without hidden or direction-changing characters (TextSafety, IDEEN-74 F499).
func firstLine(_ s: String?) -> String? { s.map { TextSafety.clean(String($0.split(separator: "\n").first ?? "")) } }

/// A repo URL or "owner/name": the "owner/name" on GitHub, or the host it lives on instead.
enum RepoRef {
    static func parse(_ s: String) -> (github: String?, otherHost: String?) {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("/") { t.removeLast() }
        if t.hasSuffix(".git") { t.removeLast(4) }
        // user@host:owner/name (scp style), or scheme://[user[:password]@]host[:port]/owner/name
        let scheme = t.range(of: "://")
        let scp = scheme == nil && t.contains("@") && t.contains(":")
        guard scheme != nil || scp else { return (t.isEmpty ? nil : t, nil) }
        let authority: String, path: String
        if let r = scheme {
            let rest = String(t[r.upperBound...])
            authority = String(rest.prefix { $0 != "/" })
            path = String(rest.dropFirst(authority.count + 1))
        } else {
            authority = String(t.prefix { $0 != ":" })
            path = String(t.dropFirst(authority.count + 1))
        }
        // The host alone: no user or password in front, no port behind.
        var host = String(authority.split(separator: "@", omittingEmptySubsequences: false).last ?? "")
        if !scp, let c = host.firstIndex(of: ":") { host = String(host[..<c]) }
        let h = host.lowercased().replacingOccurrences(of: "www.", with: "")
        if h == "github.com" { return (path.isEmpty ? nil : path, nil) }
        let name = h.contains("gitlab") ? "GitLab" : h.contains("bitbucket") ? "Bitbucket" : host
        return (nil, name)
    }
}

/// The deploy a rollback goes back to, for the question before it: commit, first line of its message, time.
struct RollbackTarget: Equatable {
    let id: String
    let sha: String?
    var title: String? = nil
    var at: Date? = nil
}

/// One deploy in a project's history (newest first in lists).
/// How often a followed deploy is asked for: every 6 s at first (short builds end soon), every 15 s after two
/// minutes, every 30 s after ten. Fewer than 100 asks in 20 minutes instead of 200: kinder to the battery
/// and to the provider's rate limit.
enum PollEvery {
    static func seconds(elapsed: TimeInterval) -> Double { elapsed < 120 ? 6 : elapsed < 600 ? 15 : 30 }
}

/// How long this project's builds usually take: the median of the finished ones in the history. Nil with
/// fewer than three (then the progress shows the old five-minute guess).
enum BuildTime {
    static func typical(_ records: [DeployRecord]) -> TimeInterval? {
        let d = records.compactMap { r -> TimeInterval? in
            // Only builds that came through: a canceled one stopped early and would shorten the usual time.
            guard ["ready", "live", "deactivated"].contains(r.state.lowercased()), let a = r.at, let b = r.finishedAt else { return nil }
            let t = b.timeIntervalSince(a)
            return t >= 5 && t <= 3600 ? t : nil
        }.sorted()
        return d.count >= 3 ? d[d.count / 2] : nil
    }
    /// Progress for the system bar: never full before the end, and not stuck at 95 % for a slow build.
    static func fraction(elapsed: TimeInterval, typical: TimeInterval?) -> Double {
        let t = max(typical ?? 300, 10)
        return min(elapsed / t, 0.95)
    }
}

struct DeployRecord: Identifiable, Equatable, Codable {
    let id: String
    let state: String
    let at: Date?
    var finishedAt: Date? = nil
    var sha: String? = nil
    var title: String? = nil
    /// What is live now: not offered as "make live again".
    @DefaultFalse var current = false
    /// Who started it (Vercel's user name; Render does not say).
    var creator: String? = nil
    /// Vercel: the dashboard page of this one deploy.
    var inspector: String? = nil
    var failed: Bool { PhoneProject.failedStates.contains(state.lowercased()) && state.lowercased() != "canceled" }
    var wasLive: Bool { ["ready", "live", "deactivated"].contains(state.lowercased()) }
    /// When production last worked, from a production history (requireRollbackPlan).
    static func lastLive(_ history: [DeployRecord]?) -> Date? { history?.filter(\.wasLive).compactMap { $0.finishedAt ?? $0.at }.max() }
    /// Built and once live: can go live again (a rollback to it).
    var reusable: Bool { wasLive && !current }
    var target: RollbackTarget { RollbackTarget(id: id, sha: sha, title: title, at: at) }
}

/// The last good list of deploys per Render service, in memory only (gone when the app quits).
final class RenderDeps: @unchecked Sendable {
    static let shared = RenderDeps()
    private let lock = NSLock()
    private var items: [String: (at: Date, deps: [JSON])] = [:]
    func set(_ id: String, _ deps: [JSON]) { lock.lock(); items[id] = (Date(), deps); lock.unlock() }
    func recent(_ id: String, now: Date = Date(), within: TimeInterval = 600) -> [JSON]? {
        lock.lock(); defer { lock.unlock() }
        guard let e = items[id], now.timeIntervalSince(e.at) <= within else { return nil }
        return e.deps
    }
    func removeAll() { lock.lock(); items = [:]; lock.unlock() }
}

/// When GitHub's rate limit is free again, kept in UserDefaults (the app and the background run share it).
enum RateGate {
    static let key = "githubLimitUntil"
    /// nil when there is no limit or it has passed.
    static var until: Date? {
        guard let d = UserDefaults.standard.object(forKey: key) as? Date, d > Date() else { return nil }
        return d
    }
    /// Remembers the end of a spent limit (at most an hour ahead: a wrong header must not lock GitHub out for a day).
    static func note(_ error: Error, now: Date = Date()) {
        guard let e = error as? APIError, e.rateLimited, let at = e.retryAt else { return }
        UserDefaults.standard.set(min(at, now.addingTimeInterval(3600)), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// What the log screen shows: masked lines around the first error, or why there are none.
struct BuildLog {
    var lines: [String] = []
    var errorAt: Int? = nil
    /// The whole masked log (at most the last 60 000 characters), for "Copy".
    var full = ""
    var problem: String? = nil
    /// Set when this is the copy saved on the phone (no connection, or the read failed).
    var savedAt: Date? = nil
}

/// A preview deploy of one branch.
struct PreviewDeploy: Identifiable, Equatable {
    let id: String
    let url: URL
    let branch: String
    var title: String? = nil
    var at: Date? = nil
    /// Vercel's state: READY, BUILDING, QUEUED, ERROR, CANCELED, BLOCKED; nil when the answer has none.
    var state: String? = nil
    /// The commit, 7 characters.
    var sha: String? = nil
    /// Vercel's custom environment ("staging"); nil for an ordinary preview.
    var environment: String? = nil
    var ready: Bool { state == nil || state == "READY" }
    var broken: Bool { state == "ERROR" || state == "CANCELED" || state == "BLOCKED" }
}

/// Build time per project name, see `Vercel.buildTime`.
struct BuildUsage: Equatable {
    var seconds: [String: Double] = [:]
    var builds = 0
    /// More deploys exist than were read.
    var partial = false
    /// Of `builds`, how many ended in an error or were canceled (their minutes count all the same).
    var failed = 0
    var totalMinutes: Int { Int((seconds.values.reduce(0, +) / 60).rounded()) }
}

/// An open pull request of a project.
struct OpenPull: Identifiable, Equatable {
    enum Checks: Equatable { case passed, running, failed }
    let number: Int
    let title: String
    let author: String
    var draft = false
    var url: URL? = nil
    var sha: String? = nil
    var checks: Checks? = nil
    /// When the pull request was opened (GitHub's `created_at`); nil when the answer has none.
    var createdAt: Date? = nil
    var id: Int { number }
}
