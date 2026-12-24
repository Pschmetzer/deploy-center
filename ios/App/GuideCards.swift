// The cards above the list that explain it: a three-step tour in the demo, else one TipKit tip at a time.

import GameController
import SwiftUI
import TipKit
import WidgetKit

extension Notification.Name {
    /// The swipe tip's "Show me": the list nudges its first row to the side (not with Reduce Motion).
    static let nudgeFirstRow = Notification.Name("nudgeFirstRow")
}

struct SwipeTip: Tip {
    /// Donated at every launch: the tip waits for the second one, so the first look at the list stays calm.
    static let opened = Event(id: "appOpened")
    var title: Text { Text(L("Swipe a project", "Wische über ein Projekt")) }
    var message: Text? {
        // VoiceOver turns swipes into the actions rotor.
        UIAccessibility.isVoiceOverRunning
            ? Text(L("Actions: swipe up or down with one finger, then double-tap.", "Aktionen: mit einem Finger nach oben oder unten wischen, dann doppeltippen."))
            : Text(L("Right: pin. Left: deploy (the app asks first).", "Nach rechts: anheften. Nach links: deployen (mit Rückfrage)."))
    }
    var image: Image? { Image(systemName: "hand.point.left") }
    var rules: [Rule] { #Rule(Self.opened) { $0.donations.count >= 2 } }
    var actions: [Action] {
        UIAccessibility.isVoiceOverRunning ? [] : [Action(id: "show", title: L("Show me", "Zeig es mir"))]
    }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct MenuTip: Tip {
    var title: Text {
        UIDevice.current.userInterfaceIdiom == .pad
            ? Text(L("Touch and hold a project, or right-click", "Ein Projekt gedrückt halten oder rechtsklicken"))
            : Text(L("Touch and hold a project", "Ein Projekt gedrückt halten"))
    }
    var message: Text? { Text(L("In the menu: deploy, roll back, open the domain, dashboard.", "Im Menü: Deployen, Zurückrollen, Domain öffnen, Dashboard.")) }
    var image: Image? { Image(systemName: "hand.tap") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct WidgetTip: Tip {
    /// Set from WidgetCenter: with a widget already on a screen, the tip has nothing to say.
    @Parameter static var hasWidget: Bool = false
    var title: Text { Text(L("Add a widget", "Widget hinzufügen")) }
    var message: Text? { Text(L("See what waits or failed on your Home Screen: touch and hold an empty spot, then Edit → Add Widget.", "Sieh auf dem Home-Bildschirm, was wartet oder fehlschlug: eine freie Stelle gedrückt halten, dann Bearbeiten → Widget hinzufügen.")) }
    var image: Image? { Image(systemName: "square.grid.2x2") }
    var rules: [Rule] { #Rule(Self.$hasWidget) { $0 == false } }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct SearchTip: Tip {
    var title: Text { Text(L("Search with filters", "Mit Filtern suchen")) }
    var message: Text? { Text(L("Type is:failed or platform:render into the search field. A leading - turns a term around.", "Tippe is:failed oder platform:render ins Suchfeld. Ein - davor kehrt einen Begriff um.")) }
    var image: Image? { Image(systemName: "magnifyingglass") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct KeyboardTip: Tip {
    /// Only with a hardware keyboard: the shortcuts mean nothing on glass.
    @Parameter static var hasKeyboard: Bool = false
    var title: Text { Text(L("Keyboard shortcuts", "Tastaturkürzel")) }
    var message: Text? { Text(L("⌘R reloads, ⌘F searches, ⌘1–4 filter the list.", "⌘R lädt neu, ⌘F sucht, ⌘1–4 filtern die Liste.")) }
    var image: Image? { Image(systemName: "keyboard") }
    var rules: [Rule] { #Rule(Self.$hasKeyboard) { $0 == true } }
    var options: [any TipOption] { MaxDisplayCount(1) }
}

/// Whether any Deploy Center widget is on a Home or Lock Screen (the setup guide asks the same).
enum WidgetCheck {
    static func any() async -> Bool {
        await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                if case .success(let all) = result { done.resume(returning: !all.isEmpty) } else { done.resume(returning: false) }
            }
        }
    }
}

/// Keys of the demo tour's progress: opening the failed project and its build log tick steps 1 and 2.
enum DemoTour {
    static let doneKey = "demoTourDone", openedKey = "demoTourOpened", logKey = "demoTourLog"
    /// "Tips in the list" switched on again in Settings brings the tour back from the start.
    static func reset() { for k in [doneKey, openedKey, logKey] { UserDefaults.standard.removeObject(forKey: k) } }
}

struct GuideCards: View {
    @ObservedObject var store: PhoneStore
    @Binding var selection: String?
    @AppStorage("showTips") private var showTips = true
    @AppStorage(DemoTour.doneKey) private var tourDone = false
    @AppStorage(DemoTour.openedKey) private var tourOpened = false
    @AppStorage(DemoTour.logKey) private var tourLog = false
    /// "For admins", on a managed device until it is closed once.
    @AppStorage("adminCardClosed") private var adminCardClosed = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tips = TipGroup(.ordered) { SwipeTip(); MenuTip(); SearchTip(); KeyboardTip(); WidgetTip() }

    private var screenshots: Bool {
        #if DEBUG
        Screenshots.running(ProcessInfo.processInfo.arguments)
        #else
        false
        #endif
    }

    var body: some View {
        if !screenshots && !adminCardClosed && ManagedConfig.current.isManaged { adminCard }
        if screenshots {
            // No tour and no tips in pictures: not even the placeholder names of "Hide project names".
            EmptyView()
        } else if store.demo && !tourDone {
            tour(store.projects.first(where: \.failed))
                .onChange(of: selection) { _, key in
                    if let key, store.projects.first(where: \.failed)?.key == key { tourOpened = true }
                }
        } else if showTips {
            // TipKit is set up in RootView: an empty group here would never run a task of its own.
            // The demo shows the tips too, once the tour is done: the safest place to learn the gestures.
            Group {
                if let t = tips.currentTip as? SwipeTip {
                    TipView(t, arrowEdge: nil) { action in
                        if action.id == "show" { NotificationCenter.default.post(name: .nudgeFirstRow, object: nil) }
                    }
                }
                if let t = tips.currentTip as? MenuTip { TipView(t, arrowEdge: nil) }
                if let t = tips.currentTip as? SearchTip { TipView(t, arrowEdge: nil) }
                if let t = tips.currentTip as? KeyboardTip { TipView(t, arrowEdge: nil) }
                if let t = tips.currentTip as? WidgetTip { TipView(t, arrowEdge: nil) }
            }
            // The iPad's sidebar is narrow: a smaller picture keeps the list in view.
            .tipImageSize(sizeClass == .regular ? CGSize(width: 22, height: 22) : CGSize(width: 32, height: 32))
            .task {
                KeyboardTip.hasKeyboard = GCKeyboard.coalesced != nil
                WidgetTip.hasWidget = await WidgetCheck.any()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in KeyboardTip.hasKeyboard = true }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in KeyboardTip.hasKeyboard = GCKeyboard.coalesced != nil }
        }
    }

    private var adminCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("For admins", "Für Admins")).font(.headline).accessibilityAddTraits(.isHeader)
            Text(L("Your organization manages this app. What it sets, and values it could not read, are under Settings → Managed settings.",
                   "Deine Organisation verwaltet diese App. Was sie festlegt und welche Werte nicht lesbar waren, steht unter Einstellungen → Verwaltete Einstellungen."))
            Link(L("All keys for your MDM", "Alle Schlüssel für dein MDM"),
                 destination: URL(string: "https://github.com/Pschmetzer/deploy-center/blob/main/docs/" + (appIsGerman ? "MDM.de.md" : "MDM.md"))!)
                .frame(minHeight: 44)
            Button(L("Got it", "Verstanden")) { adminCardClosed = true }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .font(.subheadline)
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        .listRowBackground(Color.accentColor.opacity(0.08))
    }

    private func tour(_ failed: PhoneProject?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Demo tour", "Demo-Rundgang")).font(.headline).accessibilityAddTraits(.isHeader)
            if let failed {
                step(1, done: tourOpened, L("Open \(failed.shownName): its last build failed.", "Öffne \(failed.shownName): der letzte Build ist fehlgeschlagen."))
                step(2, done: tourLog, L("Tap “Open the log”: the error is marked and keys are masked.", "Tippe auf „Log öffnen“: der Fehler ist markiert, Schlüssel sind maskiert."))
                step(3, done: false, L("Go back and deploy a waiting project: swipe left on it. The demo starts nothing real.", "Geh zurück und deploye ein wartendes Projekt: nach links wischen. Die Demo startet nichts Echtes."))
                // Large text or a long name: the two buttons go below each other instead of off the edge.
                ViewThatFits(in: .horizontal) {
                    HStack { open(failed); Spacer(); close }
                    VStack(alignment: .leading, spacing: 4) { open(failed); close }
                }
            } else {
                // Nothing failed any more (the demo deploy fixed it): say so instead of vanishing.
                Label(L("Tour finished: nothing has failed any more.", "Rundgang fertig: nichts ist mehr fehlgeschlagen."), systemImage: "checkmark.circle")
                close
            }
            Text(L("Closed it by mistake? Settings → Tips in the list brings it back.", "Aus Versehen geschlossen? Einstellungen → Tipps in der Liste holt ihn zurück."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        // Help, not a project: a light accent behind the card.
        .listRowBackground(Color.accentColor.opacity(0.08))
    }

    private func step(_ n: Int, done: Bool, _ text: String) -> some View {
        Label {
            Text(text).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
        } icon: {
            Image(systemName: done ? "checkmark.circle.fill" : "\(n).circle").foregroundStyle(Color.activeText)
        }
        // VoiceOver: "Step 1, done: …" instead of "one, circle".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(done ? L("Step \(n), done: \(text)", "Schritt \(n), erledigt: \(text)") : L("Step \(n): \(text)", "Schritt \(n): \(text)"))
    }

    private func open(_ failed: PhoneProject) -> some View {
        Button {
            selection = failed.key
            // iPad: the detail opens in the other column; VoiceOver goes there too.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
        } label: {
            Text(L("Open \(failed.shownName)", "\(failed.shownName) öffnen")).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityLabel(L("Open \(failed.shownName)", "\(failed.shownName) öffnen"))
    }

    private var close: some View {
        Button(L("Close tour", "Rundgang schließen")) { tourDone = true }
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityHint(L("Settings → Tips in the list brings it back.", "Einstellungen → Tipps in der Liste holt ihn zurück."))
    }
}
