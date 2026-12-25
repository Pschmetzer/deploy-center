// Deploy Center — Asks Vercel who a token belongs to before it is saved for the iPhone (PhoneLinkMac.swift).
// One read of /v2/user; the token goes only there, in the header, and is never logged.

import Foundation

enum VercelTokenCheck {
    struct Refused: LocalizedError {
        let errorDescription: String?
    }

    /// The account the token signs in as; throws with the reason.
    static func account(_ token: String) async throws -> String {
        var r = URLRequest(url: URL(string: "https://api.vercel.com/v2/user")!, timeoutInterval: 20)
        r.setValue("Bearer " + token.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: r)
        return try name(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    static func name(status: Int, body: Data) throws -> String {
        if status == 401 || status == 403 {
            throw Refused(errorDescription: L("Vercel does not accept this token.", "Vercel nimmt dieses Token nicht an."))
        }
        let user = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["user"] as? [String: Any]
        guard status == 200, let who = (user?["username"] ?? user?["email"]) as? String else {
            throw Refused(errorDescription: L("Vercel did not say who this token is (HTTP \(status)).", "Vercel sagt nicht, wem dieses Token gehört (HTTP \(status))."))
        }
        return who
    }
}
