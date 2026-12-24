// Deploy Center — Saving the Render API key from the app.

import Foundation

extension Store {
    func saveRenderKey(_ key: String) async -> String? {
        // The same cleaning as for an account: no quotes, spaces or backslashes; the key never in the error text.
        guard let clean = Accounts.cleanKey(key) else {
            return L("This does not look like a key (no spaces or quotes allowed).", "Das sieht nicht wie ein Schlüssel aus (keine Leerzeichen oder Anführungszeichen).")
        }
        do {
            _ = try await Tool.run(["render", "set-key"], stdin: clean)
            // A failed check keeps the last answer: nil would mean "not set up" and a fresh start.
            await refreshDoctor()
            await load(.render, fresh: true)
            // The new key was stored but Render turns it down: say that, not "saved".
            if let e = loadError[.render], Self.isAuthFailure(e) { return LogTools.maskSecrets(e) }
            TokenAge.save(TokenAge.reset(TokenAge.load(), id: "render"))
            await PhoneLinkModel.shared.pushIfOn()   // the phone would keep the old key until the next start
            return nil
        } catch { return LogTools.maskSecrets(error.localizedDescription.replacingOccurrences(of: clean, with: "…")) }
    }
}
