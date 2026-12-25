// Deploy Center for iPhone and iPad — Parts of the window around the list: the covers (also over sheets),
// the first load, the empty detail column and the undo bar (IDEEN-74 ui, section D).

import SwiftUI
import UIKit

/// Tells SwiftUI about the window it sits in: its own capture state (screen recording, mirroring, AirPlay; also for a
/// second Stage Manager window or an external display, unlike `UIScreen.main.isCaptured`) and the window itself.
struct WindowProbe: UIViewRepresentable {
    let changed: (_ window: UIWindow?, _ captured: Bool) -> Void
    func makeUIView(context: Context) -> ProbeView { ProbeView(changed: changed) }
    func updateUIView(_ view: ProbeView, context: Context) { view.changed = changed }

    final class ProbeView: UIView {
        var changed: (UIWindow?, Bool) -> Void
        init(changed: @escaping (UIWindow?, Bool) -> Void) {
            self.changed = changed
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            registerForTraitChanges([UITraitSceneCaptureState.self]) { (view: ProbeView, _: UITraitCollection) in view.send() }
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func didMoveToWindow() { super.didMoveToWindow(); send() }
        /// After the current update: SwiftUI state must not change while a view is being updated.
        func send() {
            let w = window, captured = traitCollection.sceneCaptureState == .active
            DispatchQueue.main.async { self.changed(w, captured) }
        }
    }
}

/// Notes every touch on the window without taking it: it never begins, so buttons, lists and scrolling get the touch as
/// before. Feeds the lock after a time without a touch (IDEEN-74 F451).
final class TouchSeen: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var seen: @MainActor () -> Void = {}
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        seen()
        state = .failed
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// One per window.
    static func install(on window: UIWindow?, seen: @escaping @MainActor () -> Void) {
        guard let window else { return }
        if let t = window.gestureRecognizers?.compactMap({ $0 as? TouchSeen }).first { t.seen = seen; return }
        let t = TouchSeen(target: nil, action: nil); t.seen = seen
        window.addGestureRecognizer(t)
    }
}

/// A weak handle on the window, for "is this the window in front?".
final class WindowRef {
    weak var window: UIWindow?
    /// One window, or the key one: only it shows notes and opens what a link or a notification asks for.
    var isKey: Bool { UIApplication.shared.connectedScenes.count <= 1 || (window?.isKeyWindow ?? true) }
}

/// The lock and the recording cover. On the window and on every sheet, since a sheet lies above the window's overlay;
/// what lies under a cover is hidden from VoiceOver too, so no name is read out behind it (IDEEN-74 ui 1552, 1553, bugs).
struct PrivacyCovers: ViewModifier {
    @ObservedObject var store: PhoneStore
    @Environment(\.scenePhase) private var phase
    /// What the scenes say at start; the window probe below keeps it current for this window.
    @State private var captured = UIApplication.shared.connectedScenes.contains { ($0 as? UIWindowScene)?.traitCollection.sceneCaptureState == .active }

    private var lockShown: Bool {
        // Not while Face ID asks: its sheet makes the app inactive too, and the cover would flicker over the question (IDEEN-12 C8).
        store.locked || (PhoneStore.lockOnOpen && !store.demo && ((phase != .active && !store.authenticating) || store.graceExpired))
    }
    private var captureShown: Bool {
        // screenshotProtection (MDM) holds, also against a "show" given before the profile arrived.
        captured && !store.demo && (!store.showWhileCaptured || ManagedConfig.current.screenshotGuard(user: false))
    }
    @AppStorage(PrivacyShield.key) private var alwaysCover = false
    /// "Always hide in the app switcher" without the lock: a plain cover while the app is not active (IDEEN-74 J777).
    private var shieldShown: Bool { alwaysCover && !store.demo && phase != .active && !store.authenticating }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(lockShown || captureShown || shieldShown)
            .overlay {
                if lockShown { LockCover(store: store) }
                // Screen recording or mirroring: the names stay out of it (IDEEN-12 C41).
                else if captureShown { CapturedCover(store: store) }
                else if shieldShown { PrivacyShield() }
            }
            .background(WindowProbe { w, c in
                TouchSeen.install(on: w) { [weak s = store] in s?.lastTouch = Date() }
                // Stage Manager: a window smaller than this cuts the list off.
                w?.windowScene?.sizeRestrictions?.minimumSize = CGSize(width: 320, height: 480)
                if captured != c { captured = c; if !c { store.showWhileCaptured = false } }
            }.allowsHitTesting(false))
            // The lock comes back after a time without a touch while the app is in front (IDEEN-74 F451, F452).
            .task(id: phase == .active) {
                guard phase == .active else { return }
                store.lastTouch = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    if idleDue { store.locked = true }
                }
            }
    }

    private var idleDue: Bool {
        guard PhoneStore.lockOnOpen, !store.demo, !store.locked, !store.authenticating else { return false }
        let d = UserDefaults.standard
        let minutes = d.object(forKey: SessionGuard.idleKey) == nil ? SessionGuard.idleStandard : d.integer(forKey: SessionGuard.idleKey)
        return SessionGuard.idleLocked(lastTouch: store.lastTouch, now: Date(), minutes: minutes, managedMax: ManagedConfig.current.maxLockGraceMinutes)
    }
}

/// The plain cover of "Always hide in the app switcher": nothing to tap, the app is not active while it shows.
struct PrivacyShield: View {
    static let key = "alwaysCover"
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            Image(systemName: "eye.slash").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// "Done" on a page that Settings also pushes, where the back button is enough.
    func doneButton(_ shown: Binding<Bool>) -> some View {
        toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { shown.wrappedValue = false } } }
    }

    /// The filled button in a list row. A list tints a label's symbol in the accent color, which is the button's own color: the
    /// symbol was there but could not be seen. With the label style named, it is drawn like the text.
    func prominentRow() -> some View { labelStyle(.titleAndIcon).buttonStyle(.borderedProminent) }

    func privacyCovers(_ store: PhoneStore) -> some View { modifier(PrivacyCovers(store: store)) }
    /// A sheet of the window: the covers, and the notes that would otherwise lie unseen under it (IDEEN-74 ui 1561).
    /// The window's own toast keeps quiet while a sheet is open, so VoiceOver hears the note once, from here.
    /// `errorsInline`: the sheet shows errors in its own text already (Settings, Mac connection).
    func sheetExtras(_ store: PhoneStore, errorsInline: Bool = false) -> some View { modifier(SheetExtras(store: store, errorsInline: errorsInline)) }
}

struct SheetExtras: ViewModifier {
    @ObservedObject var store: PhoneStore
    let errorsInline: Bool
    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if let m = store.message, !(errorsInline && store.messageIsError) { Toast(store: store, text: m) }
            }
            .privacyCovers(store)
    }
}

/// Before the very first list: grey rows, the words, and after ten seconds a way out (IDEEN-74 ui 1491, 1492, 1564, 1654).
struct FirstLoad: View {
    @ObservedObject var store: PhoneStore
    @State private var seconds: TimeInterval = 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // The Mac's keys come through iCloud Keychain first: no welcome page flashes up meanwhile (IDEEN-74 ui 1654).
                Label { Text(!store.booted && store.linkAvailable ? L("Reading keys from the Mac …", "Lese Schlüssel vom Mac …") : L("Loading projects …", "Projekte werden geladen …")) }
                    icon: { ProgressView() }
                    .padding(.horizontal).padding(.top)
                SkeletonRows(slow: SlowLoad.stage(seconds: seconds)).accessibilityHidden(true)
                if seconds >= 10 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("A host does not answer. You can try again or look around in the demo.",
                               "Ein Anbieter antwortet nicht. Du kannst es erneut versuchen oder dich in der Demo umsehen."))
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            Button(L("Try again", "Erneut versuchen")) { seconds = 0; Task { await store.reload() } }.buttonStyle(.bordered)
                            Button(L("Try the demo", "Demo ausprobieren")) { store.demo = true }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                seconds += 1
            }
        }
    }
}

/// The detail column without a selected project: what the list holds says what to show (IDEEN-74 ui 1503, 1504, 1571).
struct DetailPlaceholder: View {
    @ObservedObject var store: PhoneStore
    let open: (String) -> Void
    var body: some View {
        if store.loadedAt != nil && store.projects.isEmpty && store.hasAccount && !store.demo && store.errors.isEmpty {
            ContentUnavailableView(L("No projects in this account", "Keine Projekte in diesem Konto"), systemImage: "tray",
                                   description: Text(L("No projects in this account. Check the token's scope.",
                                                       "Keine Projekte in diesem Konto. Prüfe den Bereich des Tokens.")))
        } else if !store.projects.isEmpty && store.projects.allSatisfy({ $0.group == .live }) && store.projects.unreadNote(store.stale) == nil {
            ContentUnavailableView(L("Everything is live – nothing to do", "Alles live – nichts zu tun"), systemImage: "checkmark.circle",
                                   description: Text(L("No project waits or failed.", "Kein Projekt wartet oder ist fehlgeschlagen.")))
        } else {
            ContentUnavailableView {
                Label(L("No project selected", "Kein Projekt ausgewählt"), systemImage: "square.stack.3d.up")
            } description: {
                Text(L("Projects that wait or failed are at the top.", "Wartende und fehlgeschlagene Projekte stehen oben."))
            } actions: {
                if let first = store.projects.first(where: { $0.group != .live }) {
                    Button(L("Open the first waiting one", "Erstes wartendes öffnen")) { open(first.key) }.buttonStyle(.bordered)
                }
            }
        }
    }
}

/// "shop-web starts in a moment … Cancel deploy", while deploys wait out the undo window (IDEEN-72 C61).
struct UndoBar: View {
    @ObservedObject var store: PhoneStore
    let names: [String]
    /// The names stay out of a screen recording: the bar still offers to cancel (IDEEN-74 ui 1627).
    var hideNames = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AccessibilityFocusState private var focused: Bool

    private var text: String {
        hideNames ? (names.count == 1 ? L("A deploy starts in a moment …", "Ein Deploy startet gleich …") : L("\(names.count) deploys start in a moment …", "\(names.count) Deploys starten gleich …"))
            : UndoWords.text(names)
    }
    private func cancel() { store.undoKeys = [] }

    var body: some View {
        // At the largest text sizes the words go above the button: the name is not cut to three letters (IDEEN-74 ui 1546).
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        VStack(spacing: 0) {
            // `.bar` hardly stands out from a white list in light mode (IDEEN-74 ui 1572).
            Divider()
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text).font(.callout)
                    // How long there is to cancel (IDEEN-74 ui 1542).
                    if let until = store.undoUntil, until > Date() {
                        Text(timerInterval: Date()...until, countsDown: true).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel(L("Time left to cancel", "Zeit zum Abbrechen"))
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button(L("Cancel deploy", "Deploy abbrechen"), action: cancel)
                    .buttonStyle(.borderedProminent)
                    // Esc on an iPad keyboard (IDEEN-74 ui 1544); ⌘Z below.
                    .keyboardShortcut(.cancelAction)
                    .accessibilityFocused($focused)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.bar)
        .background { Button("", action: cancel).keyboardShortcut("z").opacity(0).accessibilityHidden(true) }
        // Not across both columns of an iPad (IDEEN-74 ui 1539).
        .clipShape(RoundedRectangle(cornerRadius: sizeClass == .regular ? 14 : 0))
        .frame(maxWidth: sizeClass == .regular ? 640 : .infinity)
        .padding(.bottom, sizeClass == .regular ? 8 : 0)
        .onAppear {
            // VoiceOver: say it, and put the focus on the one button there is time for (IDEEN-74 ui 1545).
            AccessibilityNotification.Announcement(hideNames ? text : UndoWords.announcement(names, seconds: store.undoUntil.map { max(1, Int($0.timeIntervalSinceNow.rounded())) } ?? UndoWindow.seconds)).post()
            focused = true
        }
    }
}
