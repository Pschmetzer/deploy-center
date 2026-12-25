// Deploy Center — what every Settings section with a script call keeps: busy while it runs, then one line that says
// what came back, red when it failed.

import Foundation

@MainActor final class SectionJob: ObservableObject {
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false

    func say(_ text: String) { message = text; failed = false }
    /// An error text may carry a token: masked before it is shown.
    func fail(_ text: String) { message = LogTools.maskSecrets(text); failed = true }

    /// Busy while `work` runs.
    func during(_ work: @MainActor () async -> Void) async {
        busy = true; defer { busy = false }
        await work()
    }

    /// One `deploys` call, busy until `then` has read the state again. With `show` its output becomes the message
    /// (`empty` when there is none), else a success leaves no message. `clean` masks what is shown, also an error.
    func run(_ args: [String], timeout: Double, show: Bool = false, empty: String? = nil,
             clean: (String) -> String = { LogTools.maskSecrets($0) }, then: @MainActor () async -> Void) async {
        await during {
            do {
                let out = String(data: try await Tool.run(args, timeout: timeout), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                message = show ? (out.isEmpty ? empty : clean(out)) : nil
                failed = false
            } catch { message = clean(error.localizedDescription); failed = true }
            await then()
        }
    }
}
