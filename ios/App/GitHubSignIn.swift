// Deploy Center for iPhone — "Sign in with GitHub" (device flow), offered when the company's managed configuration
// names an OAuth client id: a code to type at github.com instead of copying a token. The token lands in the field and
// is saved like a typed one.

import SwiftUI

struct GitHubSignIn: View {
    let clientId: String
    let done: (String) -> Void
    @State private var flow = DeviceFlow()
    @State private var run: Task<Void, Never>?

    var body: some View {
        switch flow.state {
        case .waiting(let code, let url, _, _):
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Type this code at GitHub:", "Diesen Code bei GitHub eingeben:")).font(.footnote)
                Text(code).font(.title2.monospaced().bold()).textSelection(.enabled)
                Link(L("Open GitHub …", "GitHub öffnen …"), destination: url)
                Button(L("Cancel", "Abbrechen"), role: .cancel) { run?.cancel(); flow = DeviceFlow() }
            }
        default:
            Button(L("Sign in with GitHub …", "Mit GitHub anmelden …")) { start() }.font(.footnote)
            if case .failed(let why) = flow.state { Text(why).font(.footnote).foregroundStyle(Color.warningText) }
        }
    }

    private func start() {
        run?.cancel()
        run = Task {
            let result = await ClientDeviceFlow.run(clientId: clientId) { flow = $0 }
            if Task.isCancelled { return }
            flow = result.flow
            if let token = result.token { done(token) }
        }
    }
}
