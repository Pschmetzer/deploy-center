// Deploy Center — a project that was just paused (a spend limit, say) serves nothing: said once, not only shown in its row.

import Foundation

extension Store {
    /// Rows that served at the last read and are paused now. A first read and a new row say nothing. Pure.
    nonisolated static func newlyPaused(old: [Item], fresh: [Item]) -> [Item] {
        let served = Set(old.filter { !$0.paused }.map(\.id))
        return fresh.filter { $0.paused && served.contains($0.id) }
    }

    /// One message for all of one read; a click opens the first row. Nothing is resumed by itself.
    func announcePaused(_ paused: [Item]) {
        guard let first = paused.first else { return }
        let host = first.platform.rawValue, names = paused.map(\.name).joined(separator: ", ")
        let title = paused.count == 1
            ? L("\(first.name) is paused – its site is offline", "\(first.name) ist pausiert – die Seite ist offline")
            : L("\(paused.count) projects are paused – their sites are offline", "\(paused.count) Projekte sind pausiert – ihre Seiten sind offline")
        let body = L("\(host) paused: \(names). Resume by hand when you want them back.",
                     "\(host) hat pausiert: \(names). Fortsetzen nur von Hand.")
        say(title, body, ok: false, project: first.name, row: Self.key(first))
        tellChannels(title, body)
    }

    /// Your own channels (`deploys notify`: your command, your phone's webhook), masked like the app's notification.
    private func tellChannels(_ title: String, _ body: String) {
        guard !Demo.on else { return }
        let (t, b) = Notify.neutralText(title, body, failed: true, neutral: UserDefaults.standard.bool(forKey: PrefKeys.neutralNotifications))
        let text = LogTools.maskSecrets(t + (b.isEmpty ? "" : ": " + b))
        Task {
            do { _ = try await Tool.run(["notify", text], timeout: 60) }
            catch { Log.write("notify: \(LogTools.maskSecrets(error.localizedDescription))") }
        }
    }
}
