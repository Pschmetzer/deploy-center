// Toast, the covers for screen recording and the lock, and the welcome page.

import CoreSpotlight
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// A short note at the bottom. VoiceOver hears it; errors stay until closed, other notes for a few seconds
/// (longer for long texts, Switch Control and VoiceOver), counted only while the app is in front and nobody holds the note.
struct Toast: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var store: PhoneStore
    let text: String
    /// False for the copy on a sheet: the window's toast already told VoiceOver.
    var announce = true
    /// The project the window shows: a tap on its own note would change nothing.
    var selected: String? = nil
    /// Esc closes it, unless something else on screen answers to Esc (the undo bar, a sheet).
    var escCloses = false
    /// The pointer on the note: its time stands still (IDEEN-74 ui 1615).
    @State private var holding = false

    private var project: PhoneProject? { store.messageProject.flatMap { k in store.projects.first { $0.key == k } } }
    private var opens: Bool { store.messageProject != nil && store.messageProject != selected }

    var body: some View {
        // At the largest text sizes the text goes above the buttons (IDEEN-74 ui 1605).
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                // The kind of note without reading it, and not by colour alone (IDEEN-74 ui 1598, 1599).
                if store.messageIsError { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText).accessibilityHidden(true) }
                else if store.messageIsSuccess { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.successText).accessibilityHidden(true) }
                if opens, let key = store.messageProject {
                    Button { store.openKey = key; store.clearMessage() } label: {
                        HStack(spacing: 6) {
                            Text(text).font(.callout).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(project.map { L("Opens \($0.shownName)", "Öffnet \($0.shownName)") } ?? L("Opens the project", "Öffnet das Projekt"))
                    .accessibilityInputLabels([L("Open", "Öffnen"), text])
                } else {
                    Text(text).font(.callout)
                }
            }
            HStack(spacing: 4) {
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                action
                Button { store.clearMessage() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .keyboardShortcut(escCloses ? KeyboardShortcut.cancelAction : nil)
                    .accessibilityLabel(L("Close message", "Meldung schließen"))
                    .accessibilityInputLabels([L("Close", "Schließen"), L("Dismiss", "Ausblenden")])
            }
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 2)
        .background(fill, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            // "Increase contrast": an opaque note with an edge, not text on material (IDEEN-74 ui 1619).
            if contrast == .increased { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.6), lineWidth: 1) }
        }
        // Copy an error into a ticket or a chat (IDEEN-74 ui 1603).
        .contextMenu { Button(L("Copy", "Kopieren"), systemImage: "doc.on.doc") { Clip.copy(text) } }
        // Not a 1,200 pt wide bar on an iPad in landscape (IDEEN-74 ui 1608).
        .frame(maxWidth: 560)
        .padding(.horizontal, 16).padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        // The pointer on the note stops its time; a long press opens "Copy" (IDEEN-74 ui 1615).
        .onHover { holding = $0 }
        // A swipe down closes it (IDEEN-74 ui 1606).
        .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.height > 30 { store.clearMessage() } })
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .task(id: store.messageSerial) {
            if announce { Self.post(store.messageIsError ? L("Error: ", "Fehler: ") + text : text, high: store.messageIsError) }
            guard !store.messageIsError else { return }
            // Switch Control needs longer to reach the close button (IDEEN-12 C48); VoiceOver gets a long time, not forever (IDEEN-74 ui 1621).
            var left = ToastTiming.seconds(characters: text.count, slow: UIAccessibility.isSwitchControlRunning, voiceOver: UIAccessibility.isVoiceOverRunning)
            while left > 0 {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                // A note that came while the app was away is still there when it comes back (IDEEN-74 ui 1617).
                if UIApplication.shared.applicationState == .active && !holding { left -= 0.25 }
            }
            if store.message == text { store.clearMessage() }
        }
    }

    private var fill: AnyShapeStyle {
        reduceTransparency || contrast == .increased ? AnyShapeStyle(Color(.secondarySystemBackground)) : AnyShapeStyle(.regularMaterial)
    }

    /// With the bordered style's padding the button is 44 pt high.
    private static func toastLabel(_ text: String) -> some View { Text(text).frame(minWidth: 44, minHeight: 30) }

    /// The step that helps after an error: the build log of a failed build, a new read after a failed one (IDEEN-74 ui 1604).
    @ViewBuilder private var action: some View {
        if let key = store.messageRetryKey {
            // Opens the question again (gate, then Face ID): the button itself starts nothing.
            Button(L("Try again", "Erneut versuchen")) { store.clearMessage(); store.confirmDeployKey = key }.buttonStyle(.bordered).controlSize(.small)
        } else if store.messageOffersReload {
            Button { store.clearMessage(); Task { await store.reload() } } label: { Self.toastLabel(L("Reload", "Neu laden")) }.buttonStyle(.bordered)
        } else if store.messageIsError, let key = store.messageProject, store.projects.contains(where: { $0.key == key && $0.failed }) {
            Button { store.logKey = key; store.clearMessage() } label: { Self.toastLabel(L("Log", "Log")) }.buttonStyle(.bordered)
        } else if store.messageIsError, store.messageProject == nil, !store.errors.isEmpty {
            Button { store.clearMessage(); Task { await store.reload() } } label: { Self.toastLabel(L("Try again", "Erneut versuchen")) }.buttonStyle(.bordered)
        } else if store.messageIsSuccess, let p = project, p.provider == .render, p.paused {
            // The way back from "Pause": the same action as in the detail, with its own Face ID question.
            Button { store.clearMessage(); Task { await store.serviceAction(p, .resume) } } label: { Self.toastLabel(L("Resume", "Fortsetzen")) }
                .buttonStyle(.bordered).disabled(store.running[p.key] != nil)
        }
    }

    /// Errors with high priority: VoiceOver does not cut them off for the next thing it reads (IDEEN-74 ui 1611).
    static func post(_ text: String, high: Bool) {
        guard high else { AccessibilityNotification.Announcement(text).post(); return }
        UIAccessibility.post(notification: .announcement,
                             argument: NSAttributedString(string: text, attributes: [.accessibilitySpeechAnnouncementPriority: UIAccessibilityPriority.high]))
    }
}

/// Shown while the screen is recorded or mirrored.
struct CapturedCover: View {
    @ObservedObject var store: PhoneStore
    /// Mirroring shows a second screen; a recording does not (IDEEN-74 ui 1626).
    private var mirrored: Bool { UIScreen.screens.count > 1 }
    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 12) {
                VStack(spacing: 12) {
                    Image(systemName: mirrored ? "rectangle.on.rectangle" : "record.circle").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(L("Hidden while the screen is recorded or shared", "Verdeckt, solange der Bildschirm aufgenommen oder geteilt wird"))
                        .font(.headline).multilineTextAlignment(.center)
                    // Why the app is empty (IDEEN-74 ui 1623).
                    Text(L("Project names stay out of the recording. Stop it to continue.", "Projektnamen bleiben aus der Aufnahme. Beende sie, um weiterzumachen."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
                // For a presentation: on purpose and after Face ID, or with made-up projects (IDEEN-74 ui 1624, 1628).
                if ManagedConfig.current.screenshotGuard(user: false) {
                    Label(L("Blocked by your organization", "Von deiner Organisation gesperrt"), systemImage: "lock.shield")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button(L("Show for this recording …", "Für diese Aufnahme zeigen …")) {
                        Task { if await store.authenticate(L("Show the projects while the screen is recorded", "Projekte während der Aufnahme zeigen")) { store.showWhileCaptured = true } }
                    }
                    .buttonStyle(.bordered)
                }
                if ManagedConfig.current.refusal(.demoMode) == nil { Button(L("Switch to the demo", "Zur Demo wechseln")) { store.demo = true } }
            }
            .padding()
        }
        .accessibilityAddTraits(.isModal)
        // Cancelling a deploy stays possible during a recording, without its name (IDEEN-74 ui 1627).
        .safeAreaInset(edge: .bottom) { if let names = store.undoNames { UndoBar(store: store, names: names, hideNames: true) } }
    }
}

struct LockCover: View {
    @ObservedObject var store: PhoneStore
    /// Face ID was cancelled or failed: say so instead of falling back to the cover in silence (IDEEN-74 ui 1631).
    @State private var notUnlocked = false
    @AccessibilityFocusState private var buttonFocus: Bool

    /// Too many tries: the device code comes next (IDEEN-74 ui 1637).
    private var biometryLocked: Bool {
        var error: NSError?
        _ = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return (error as? LAError)?.code == .biometryLockout
    }

    private func unlock() async {
        await store.unlock()
        notUnlocked = store.locked
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text("Deploy Center").font(.headline)
                    // The state in words: the lock symbol is hidden from VoiceOver (IDEEN-74 ui 1629).
                    if store.locked { Text(L("Locked", "Gesperrt")).font(.subheadline).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
                if store.locked {
                    Button(L("Unlock with \(store.unlockName)", "Mit \(store.unlockName) entsperren")) { Task { await unlock() } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityFocused($buttonFocus)
                    if notUnlocked {
                        Text(biometryLocked ? L("Face ID is locked. Use the device code.", "Face ID ist gesperrt. Nutze den Gerätecode.")
                                            : L("Not unlocked. Tap to try again.", "Nicht entsperrt. Tippe, um es erneut zu versuchen."))
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    // What the lock does, when a grace period is set (IDEEN-74 ui 1638).
                    if LockGrace.minutes > 0 {
                        Text(L("Locks after \(LockGrace.minutes) min in the background", "Sperrt nach \(LockGrace.minutes) Min. im Hintergrund"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .padding()
        }
        .accessibilityAddTraits(.isModal)
        // Only on a real change of the lock, and only when locked: the app switcher's cover asks nothing (IDEEN-74 ui 1635, 1636).
        .task(id: store.locked) {
            guard store.locked else { return }
            buttonFocus = true
            // "Lock now" hands the phone over: the cover waits for a tap instead of asking Face ID at once.
            guard store.askOnLock else { return }
            await unlock()
        }
    }
}

/// Symbols of different widths in one column, so the texts beside them start at the same edge.
struct AlignedSymbols: LabelStyle {
    @ScaledMetric private var width = 28.0
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) { configuration.icon.frame(width: width); configuration.title }
    }
}

struct Welcome: View {
    @ObservedObject var store: PhoneStore
    @Binding var settings: Bool
    @Binding var connect: Bool
    /// The guide goes on once there is an account. Set by a tap, not on appear.
    private func startGuide() { UserDefaults.standard.set(true, forKey: SetupStep.pendingKey) }
    var body: some View {
        // In a scroll view: at the largest text sizes the buttons would be cut off otherwise (IDEEN-74 ui 1639).
        ScrollView {
            ContentUnavailableView {
                Label(L("Your deploys, on the go", "Deine Deploys, unterwegs"), systemImage: "paperplane.fill")
                    .accessibilityAddTraits(.isHeader)
            } description: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Step 1 of \(SetupStep.count): connect an account.", "Schritt 1 von \(SetupStep.count): Konto verbinden.")).font(.headline)
                    ProgressView(value: 1, total: Double(SetupStep.count)).accessibilityHidden(true)
                    // Three short points instead of one long paragraph (IDEEN-74 ui 1645).
                    Label(L("Connect to Deploy Center on your Mac (it shows a code to scan).", "Verbinde dich mit Deploy Center auf deinem Mac (er zeigt einen Code zum Scannen)."),
                          systemImage: "laptopcomputer.and.iphone")
                    Label(L("Or add a Vercel token or a Render API key. Keys go only to Vercel, Render and GitHub and stay in the keychain.",
                            "Oder füge ein Vercel-Token oder einen Render-API-Key hinzu. Schlüssel gehen nur an Vercel, Render und GitHub und bleiben im Schlüsselbund."),
                          systemImage: "key")
                    Label(L("A GitHub token is optional; private repos need it for their commits, pull requests and deploys.",
                            "Ein GitHub-Token ist optional; private Repos brauchen es für Commits, Pull Requests und Deploys."), systemImage: "arrow.triangle.branch")
                    Text(L("When you create the Vercel token, pick the team whose projects you want to see. A Render API key sees every workspace of its account.",
                           "Wähle beim Anlegen des Vercel-Tokens das Team, dessen Projekte du sehen willst. Ein Render-API-Key sieht alle Arbeitsbereiche seines Kontos."))
                        .font(.footnote)
                }
                .labelStyle(AlignedSymbols()).multilineTextAlignment(.leading)
            } actions: {
                Button(L("Connect to the Mac", "Mit dem Mac verbinden")) { startGuide(); connect = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                // Straight to the key fields (IDEEN-74 ui 1648).
                Button(L("Enter a token or key", "Token oder Key eingeben")) { startGuide(); store.settingsSection = SettingsPart.keys; settings = true }
                // Two links in one menu; the arrow says Safari opens (IDEEN-74 ui 1649, 1650).
                Menu {
                    Link(destination: URL(string: "https://vercel.com/account/tokens")!) {
                        Label(L("Create a Vercel token", "Vercel-Token anlegen"), systemImage: "arrow.up.right")
                    }
                    Link(destination: URL(string: "https://dashboard.render.com/u/settings#api-keys")!) {
                        Label(L("Create a Render API key", "Render-API-Key anlegen"), systemImage: "arrow.up.right")
                    }
                } label: {
                    Label(L("Create a key …", "Schlüssel anlegen …"), systemImage: "arrow.up.right")
                }
                .accessibilityHint(L("Opens in Safari", "Öffnet in Safari"))
                VStack(spacing: 2) {
                    Button(L("Try the demo", "Demo ausprobieren")) { store.demo = true }
                    // No fear of a real deploy (IDEEN-74 ui 1651).
                    Text(L("Made-up projects; nothing is deployed. End it at the top of the list.", "Ausgedachte Projekte; nichts wird deployt. Beenden oben in der Liste."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                // Trust before a token is typed (IDEEN-74 ui 1652).
                Link(destination: URL(string: appIsGerman ? "https://deploycenter.app/datenschutz.html" : "https://deploycenter.app/privacy.html")!) {
                    Label(L("What does this app send?", "Was sendet diese App?"), systemImage: "hand.raised")
                }
                .font(.footnote)
                .accessibilityHint(L("Opens in Safari", "Öffnet in Safari"))
            }
        }
    }
}
