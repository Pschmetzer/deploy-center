// Deploy Center — Widgets: the Control Center controls (iPhone and iPad).

#if os(iOS)
import SwiftUI
import WidgetKit
import AppIntents

/// Control Center and the Action button: reads the list again. A tap opens the app, which reads it (the extension holds no keys).
struct RefreshControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        let w = Words(DeploySnapshot.read())
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.refresh") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://reload")!)) {
                Label(w("Refresh now", "Jetzt aktualisieren"), systemImage: "arrow.clockwise")
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Refresh now", "Jetzt aktualisieren"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Opens Deploy Center and reads your projects again.", "Öffnet Deploy Center und liest deine Projekte neu."))))
    }
}

/// Control Center, lock screen and Action button (iOS 18): the waiting PRs, a tap opens the app.
/// Only reads the snapshot: the extension holds no keys, so it cannot read the accounts itself.
struct WaitingControl: ControlWidget {
    struct Value: ControlValueProvider {
        var previewValue: Int { 3 }
        /// -1: not known (no snapshot yet, no account, or an old one): never "0 PRs" then.
        func currentValue() async throws -> Int {
            guard let s = DeploySnapshot.read(), s.connected != false, !s.isStale(at: Date()) else { return -1 }
            return s.waitingPRs
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = Words(DeploySnapshot.read())
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.waiting", provider: Value()) { n in
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://")!)) {
                if n < 0 { Label(w("Open Deploy Center", "Deploy Center öffnen"), systemImage: "paperplane") }
                else { Label(w.n(n, ("PR waiting", "PR wartet"), ("PRs waiting", "PRs warten")), systemImage: n > 0 ? "arrow.up.circle.fill" : "paperplane") }
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Waiting PRs", "Wartende PRs"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Opens Deploy Center.", "Öffnet Deploy Center."))))
    }
}

#endif
