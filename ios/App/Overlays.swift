// Toast, the covers for screen recording and the lock, and the welcome page.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// A short note at the bottom. VoiceOver hears it; errors (and everything while VoiceOver runs)
/// stay until closed, other notes for a few seconds.
struct Toast: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var store: PhoneStore
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            if store.messageIsError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true) }
            if let key = store.messageProject {
                Button { store.openKey = key; store.message = nil } label: { Text(text).font(.callout).multilineTextAlignment(.leading) }
                    .buttonStyle(.plain)
                    .accessibilityHint(L("Opens the project", "Öffnet das Projekt"))
            } else {
                Text(text).font(.callout)
            }
            Button { store.message = nil } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Close message", "Meldung schließen"))
                .accessibilityInputLabels([L("Close", "Schließen"), L("Dismiss", "Ausblenden")])
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 2)
        .background(reduceTransparency ? AnyShapeStyle(Color(.secondarySystemBackground)) : AnyShapeStyle(.regularMaterial), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16).padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .task(id: store.messageSerial) {
            AccessibilityNotification.Announcement(store.messageIsError ? L("Error: ", "Fehler: ") + text : text).post()
            guard !store.messageIsError, !UIAccessibility.isVoiceOverRunning else { return }
            // Switch Control needs longer to reach the close button (IDEEN-12 C48).
            let slow = UIAccessibility.isSwitchControlRunning
            try? await Task.sleep(for: .seconds(slow ? 20 : 5))
            if store.message == text { store.message = nil }
        }
    }
}

/// Shown while the screen is recorded or mirrored.
struct CapturedCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "record.circle").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(L("Hidden while the screen is recorded or shared", "Verdeckt, solange der Bildschirm aufgenommen oder geteilt wird"))
                    .font(.headline).multilineTextAlignment(.center)
            }.padding()
        }
    }
}

struct LockCover: View {
    @ObservedObject var store: PhoneStore
    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Deploy Center").font(.headline)
                if store.locked {
                    Button(L("Unlock with \(store.unlockName)", "Mit \(store.unlockName) entsperren")) { Task { await store.unlock() } }.buttonStyle(.borderedProminent)
                }
            }
        }
        .task { await store.unlock() }   // at launch; on return the scene phase asks
    }
}

struct Welcome: View {
    @ObservedObject var store: PhoneStore
    @Binding var settings: Bool
    @Binding var connect: Bool
    /// The guide goes on once there is an account. Set by a tap, not on appear: the page also shows for a
    /// moment to someone who is connected already, while the Mac's keys are still being read.
    private func startGuide() { UserDefaults.standard.set(true, forKey: SetupStep.pendingKey) }
    var body: some View {
        ContentUnavailableView {
            Label(L("Your deploys, on the go", "Deine Deploys, unterwegs"), systemImage: "paperplane.fill")
        } description: {
            Text(L("Step 1 of \(SetupStep.count): connect an account.", "Schritt 1 von \(SetupStep.count): Konto verbinden.")).font(.headline)
            Text(L("Connect to Deploy Center on your Mac (it shows a code to scan), or add a Vercel token or a Render API key. Keys go only to Vercel, Render and GitHub and stay in the keychain. A GitHub token is optional; private repos need it for their commits and pull requests.",
                   "Verbinde dich mit Deploy Center auf deinem Mac (er zeigt einen Code zum Scannen), oder füge ein Vercel-Token oder einen Render-API-Key hinzu. Schlüssel gehen nur an Vercel, Render und GitHub und bleiben im Schlüsselbund. Ein GitHub-Token ist optional; private Repos brauchen es für ihre Commits und Pull Requests."))
            Text(L("When you create the Vercel token, pick the team whose projects you want to see. A Render API key sees every workspace of its account.",
                   "Wähle beim Anlegen des Vercel-Tokens das Team, dessen Projekte du sehen willst. Ein Render-API-Key sieht alle Arbeitsbereiche seines Kontos."))
                .font(.footnote)
        } actions: {
            Button(L("Connect to the Mac", "Mit dem Mac verbinden")) { startGuide(); connect = true }.buttonStyle(.borderedProminent)
            Button(L("Enter a token or key", "Token oder Key eingeben")) { startGuide(); settings = true }
            Link(L("Create a Vercel token", "Vercel-Token anlegen"), destination: URL(string: "https://vercel.com/account/tokens")!)
            Link(L("Create a Render API key", "Render-API-Key anlegen"), destination: URL(string: "https://dashboard.render.com/u/settings#api-keys")!)
            Button(L("Try the demo", "Demo ausprobieren")) { store.demo = true }
        }
    }
}
