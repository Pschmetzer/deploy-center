// Deploy Center for iPhone — The offer of a wall display in Guided Access or Single App Mode (IDEEN-74 Q 1130), and the
// switch that keeps the screen on. The rule: WallMode.swift.

import SwiftUI
import UIKit

/// Above the list, once: "This iPad is in Guided Access …". Nothing changes until the person taps.
struct WallModeOffer: View {
    @AppStorage(GuidedAccessHint.wallKey) private var wall = false
    @AppStorage(GuidedAccessHint.dismissedKey) private var dismissed = false
    @State private var guided = UIAccessibility.isGuidedAccessEnabled

    var body: some View {
        Group {
            if GuidedAccessHint.offer(guidedAccess: guided, wallMode: wall, dismissed: dismissed) {
                Section {
                    Label(L("This device is in Guided Access or Single App Mode. Use it as a wall display and keep the screen on?",
                            "Dieses Gerät ist im geführten Zugriff oder Einzel-App-Modus. Als Wandanzeige nutzen und den Bildschirm anlassen?"),
                          systemImage: "display")
                    Button(L("Keep the screen on", "Bildschirm anlassen")) { wall = true; dismissed = true }
                    Button(L("Not now", "Jetzt nicht"), role: .cancel) { dismissed = true }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.guidedAccessStatusDidChangeNotification)) { _ in
            guided = UIAccessibility.isGuidedAccessEnabled
        }
    }
}

/// Keeps the screen on while the wall display is on and the app is in front and unlocked; off again otherwise.
struct WallModeKeeper: ViewModifier {
    @AppStorage(GuidedAccessHint.wallKey) private var wall = false
    @Environment(\.scenePhase) private var phase
    let locked: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: GuidedAccessHint.keepAwake(wallMode: wall, active: phase == .active, locked: locked), initial: true) { _, on in
                UIApplication.shared.isIdleTimerDisabled = on
            }
            // A screen on the wall has nobody to pull it down: it reads again every five minutes.
            .task(id: GuidedAccessHint.keepAwake(wallMode: wall, active: phase == .active, locked: locked)) {
                guard GuidedAccessHint.keepAwake(wallMode: wall, active: phase == .active, locked: locked) else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(300))
                    if !Task.isCancelled { await PhoneStore.shared.reload() }
                }
            }
    }
}

/// The switch in Settings.
struct WallModeToggle: View {
    @AppStorage(GuidedAccessHint.wallKey) private var wall = false
    var body: some View {
        Toggle(isOn: $wall) {
            Text(L("Wall display: screen on, updates itself", "Wandanzeige: Bildschirm an, lädt selbst neu"))
            Text(L("For a team iPad in Guided Access or Single App Mode. Only while the app is in front and unlocked.",
                   "Für ein Team-iPad im geführten Zugriff oder Einzel-App-Modus. Nur solange die App vorn und entsperrt ist."))
        }
    }
}
