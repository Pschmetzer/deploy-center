// Deploy Center — the running script call of a settings section: busy, what it said and whether it failed.

import Foundation

@MainActor final class ScriptJob: ObservableObject {
    /// The guard section's, kept outside the view: closing Settings neither loses the result nor frees
    /// the buttons while the script still works.
    static let guardSection = ScriptJob()
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false

    func say(_ text: String?, failed: Bool = false) { message = text; self.failed = failed }
    /// An error may carry a token or a URL with a password: masked before it is shown.
    func fail(_ error: Error) { say(LogTools.maskSecrets(error.localizedDescription), failed: true) }

    /// Busy while `work` runs and `then` reads the state again. What `work` returns is the message (nil: none);
    /// when it throws, the error is, and `then` runs all the same.
    func run(_ work: @MainActor () async throws -> String?, then: @MainActor () async -> Void = {}) async {
        busy = true; defer { busy = false }
        do { say(try await work()) } catch { fail(error) }
        await then()
    }

    /// What the script printed, trimmed, with secrets masked.
    static func output(_ args: [String], timeout: Double) async throws -> String {
        let out = String(data: try await Tool.run(args, timeout: timeout), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return LogTools.maskSecrets(out)
    }
}
