// Deploy Center for iPhone — The guided start after the first connection: test the connection, add a widget,
// switch on notifications. Step 1 (connect) is the welcome page.

import SwiftUI

struct SetupGuideView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("notify") private var notify = false
    @State private var step = SetupStep.test
    @State private var testing = false
    @State private var tested = false
    @State private var denied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ProgressView(value: Double(step.rawValue), total: Double(SetupStep.count)) {
                        Text(L("Step \(step.rawValue) of \(SetupStep.count)", "Schritt \(step.rawValue) von \(SetupStep.count)"))
                    }
                }
                switch step {
                case .connect, .test: test
                case .widgets: widgets
                case .notifications: notifications
                }
                Section {
                    Button(step.next == nil ? L("Done", "Fertig") : L("Next", "Weiter")) {
                        if let n = step.next { step = n } else { dismiss() }
                    }
                }
            }
            .navigationTitle(L("Getting started", "Erste Schritte"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Skip", "Überspringen")) { dismiss() } } }
        }
    }

    private var test: some View {
        Section {
            Button {
                Task { testing = true; await store.reload(); testing = false; tested = true }
            } label: {
                HStack { Text(L("Test the connection", "Verbindung testen")); if testing { Spacer(); ProgressView() } }
            }
            .disabled(testing)
            if tested && !testing {
                if store.errors.isEmpty && !store.keyRefused {
                    Label(plural(store.projects.count, ("project read", "Projekt gelesen"), ("projects read", "Projekte gelesen")), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.successText)
                }
                ForEach(Array(store.errors.enumerated()), id: \.offset) {
                    Label($0.element, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                }
            }
        } header: { Text(L("Connection", "Verbindung")) } footer: {
            Text(L("Nothing is deployed. If keys from the Mac are missing: Passwords (iCloud Keychain) must be on for this Apple ID on both devices.",
                   "Es wird nichts deployt. Fehlen Schlüssel vom Mac: Auf beiden Geräten müssen Passwörter (iCloud-Schlüsselbund) für diese Apple-ID eingeschaltet sein."))
        }
    }

    private var widgets: some View {
        Section {
            Label(L("Touch and hold an empty spot on the Home Screen until the apps jiggle.", "Halte eine freie Stelle auf dem Home-Bildschirm gedrückt, bis die Apps wackeln."), systemImage: "1.circle")
            Label(L("Tap \"Edit\", then \"Add Widget\".", "Tippe auf „Bearbeiten“, dann „Widget hinzufügen“."), systemImage: "2.circle")
            Label(L("Search for \"Deploy Center\" and pick a kind and size.", "Suche „Deploy Center“ und wähle Art und Größe."), systemImage: "3.circle")
        } header: { Text(L("Add a widget", "Widget hinzufügen")) } footer: {
            Text(L("Widgets show what the app last read: open the app once after adding one; they then update themselves as often as iOS allows.",
                   "Widgets zeigen, was die App zuletzt gelesen hat: die App nach dem Hinzufügen einmal öffnen; danach aktualisieren sie sich selbst, so oft iOS es erlaubt."))
        }
    }

    private var notifications: some View {
        Section {
            if notify {
                Label(L("Notifications are on", "Mitteilungen sind an"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
            } else {
                Button(L("Turn on notifications …", "Mitteilungen einschalten …")) {
                    Task {
                        if await Background.requestPermission() {
                            notify = true; Background.schedule()
                        } else { denied = true }
                    }
                }
            }
            if denied {
                Text(L("Notifications are off for Deploy Center in the iOS Settings. Turn them on in Settings → Notifications → Deploy Center.", "Mitteilungen sind für Deploy Center in den iOS-Einstellungen aus. Einschalten unter Einstellungen → Mitteilungen → Deploy Center."))
                    .foregroundStyle(Color.warningText)
            }
        } header: { Text(L("Notifications", "Mitteilungen")) } footer: {
            Text(L("Tells you when something waits or fails. Checked only when iOS allows it, so a note can come late. Low Power Mode or a turned-off Background App Refresh stops the checks.",
                   "Meldet, wenn etwas wartet oder fehlschlägt. Geprüft nur, wenn iOS es erlaubt, ein Hinweis kann also spät kommen. Stromsparmodus und ausgeschaltete Hintergrundaktualisierung verhindern die Prüfung."))
        }
    }
}
