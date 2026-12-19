// Deploy Center for iPhone — the two requests of GitHub's device flow (IDEEN-74 G 538, 541): ask github.com for a sign-in
// code, then ask whether the person entered it. They go to github.com/login/device/code and /login/oauth/access_token
// only (ios/Tests/check-hosts.py allows no other github.com path here) and carry the public client id, never a key.
// What the answers mean is DeviceFlow.swift; the token that comes back goes straight into the keychain.

import Foundation

enum ClientDeviceFlow {
    static let codeURL = URL(string: "https://github.com/login/device/code")!
    static let tokenURL = URL(string: "https://github.com/login/oauth/access_token")!

    static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        let body = fields.map { k, v in
            k + "=" + (v.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    static func request(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = form(fields)
        return r
    }

    static func codeRequest(clientId: String) -> URLRequest {
        request(codeURL, [("client_id", clientId), ("scope", DeviceFlow.scopes)])
    }

    static func tokenRequest(clientId: String, deviceCode: String) -> URLRequest {
        request(tokenURL, [("client_id", clientId), ("device_code", deviceCode),
                           ("grant_type", "urn:ietf:params:oauth:grant-type:device_code")])
    }

    static func send(_ r: URLRequest, session: URLSession = HTTP.noWaitSession) async throws -> JSON {
        let (data, resp) = try await session.data(for: r)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON else {
            throw APIError(status: status, message: L("GitHub's answer could not be read.", "GitHubs Antwort war nicht lesbar."))
        }
        return json
    }

    /// The whole flow: shows the code through `show`, polls until done, returns the token (nil when cancelled or failed;
    /// the reason is in `flow.state`). Cancel by cancelling the task.
    static func run(clientId: String, show: @MainActor (DeviceFlow) -> Void) async -> (token: String?, flow: DeviceFlow) {
        var flow = DeviceFlow()
        do {
            flow.started(try await send(codeRequest(clientId: clientId)), now: Date())
            await show(flow)
            while let wait = flow.nextPoll, let code = flow.deviceCode {
                try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                if let t = flow.polled(try await send(tokenRequest(clientId: clientId, deviceCode: code)), now: Date()) {
                    await show(flow); return (t, flow)
                }
                await show(flow)
            }
        } catch is CancellationError {
            flow.cancel()
        } catch {
            flow.fail((error as? APIError)?.message
                      ?? L("GitHub could not be reached. Try the sign-in again.", "GitHub war nicht erreichbar. Anmeldung neu versuchen."))
        }
        return (nil, flow)
    }
}
