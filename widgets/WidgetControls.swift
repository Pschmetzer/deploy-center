// Deploy Center — Widgets: the Control Center controls (iPhone and iPad).

#if os(iOS)
import SwiftUI
import WidgetKit
import AppIntents

/// Control Center and the Action button: reads the list again. A tap opens the app, which reads it (the extension holds no keys).
struct RefreshControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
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
/// Private mode before a presentation: one tap hides project names, authors and commit titles everywhere.
struct PrivateModeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.private") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://private")!)) {
                Label(w("Hide names", "Namen verbergen"), systemImage: "eye.slash")
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Hide names", "Namen verbergen"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Hides project names, authors and commit titles for a presentation.", "Verbirgt Projektnamen, Autoren und Commit-Titel für eine Präsentation."))))
    }
}

struct WaitingControl: ControlWidget {
    struct Value: ControlValueProvider {
        var previewValue: Int { 3 }
        /// -1: not known (no snapshot yet, no account, or an old one): never "0 PRs" then.
        func currentValue() async throws -> Int {
            guard let s = DeploySnapshot.read(), s.connected != false, !s.isStale(at: Date()), !s.waitingUnknown else { return -1 }
            return s.waitingPRs
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.waiting", provider: Value()) { n in
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://")!)) {
                if n < 0 { Label(w("Open Deploy Center", "Deploy Center öffnen"), systemImage: "paperplane") }
                else { Label(w.n(n, ("PR waiting", "PR wartet"), ("PRs waiting", "PRs warten")), systemImage: n > 0 ? "arrow.up.circle.fill" : "checkmark.circle") }
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Waiting PRs", "Wartende PRs"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Opens Deploy Center.", "Öffnet Deploy Center."))))
    }
}

/// Whether the speed mode is on, as the paired Mac last said. Shows only: the iPhone switches it in the app's
/// remote control, which asks first. A tap opens the app.
struct SpeedStateControl: ControlWidget {
    struct Value: ControlValueProvider {
        var previewValue: Int { 1 }
        /// 1 on, 0 off, -1 not known (no iPhone link, an older Mac app, or numbers of another day).
        func currentValue() async throws -> Int {
            guard let a = DeploySnapshot.read()?.autopilot, Calendar.current.isDateInToday(a.day), let on = a.speedOn else { return -1 }
            return on ? 1 : 0
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: DeploySnapshot.speedStateControlKind, provider: Value()) { v in
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://")!)) {
                if v < 0 { Label(w("Speed mode unknown", "Speed-Modus unbekannt"), systemImage: "bolt.badge.clock") }
                else { Label(v == 1 ? w("Speed mode on", "Speed-Modus an") : w("Speed mode off", "Speed-Modus aus"), systemImage: v == 1 ? "bolt.fill" : "bolt") }
            }
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Speed mode state", "Speed-Modus-Stand"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("What your Mac last said. Opens Deploy Center.", "Was dein Mac zuletzt gemeldet hat. Öffnet Deploy Center."))))
    }
}

#endif
