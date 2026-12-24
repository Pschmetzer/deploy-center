// Small helpers of the settings page: the swipe-down question, hiding names from anywhere, the text colors.

import SwiftUI
import UIKit

/// Tells when someone tried to swipe the sheet away while `interactiveDismissDisabled` holds it (IDEEN-74 ui 1192).
/// It stands in as the sheet's presentation delegate and hands every call on to SwiftUI's own one, so dismissing and
/// `isPresented` keep working as before; it only adds the attempt.
struct DismissAttempt: UIViewControllerRepresentable {
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Watcher { Watcher() }
    func updateUIViewController(_ vc: Watcher, context: Context) { vc.onAttempt = onAttempt; vc.attach() }

    final class Watcher: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onAttempt: () -> Void = {}
        private var original: UIAdaptivePresentationControllerDelegate?    // kept: the presentation controller holds it weakly
        private weak var watched: UIPresentationController?

        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); attach() }

        /// The sheet is the outermost parent of this controller; its presentation controller is the one swiped.
        func attach() {
            var top: UIViewController = self
            while let p = top.parent { top = p }
            guard let pc = top.presentationController, pc !== watched else { return }
            if let d = pc.delegate, d !== self { original = d }
            watched = pc
            pc.delegate = self
        }

        func presentationControllerShouldDismiss(_ p: UIPresentationController) -> Bool {
            original?.presentationControllerShouldDismiss?(p) ?? true
        }
        func presentationControllerDidAttemptToDismiss(_ p: UIPresentationController) {
            original?.presentationControllerDidAttemptToDismiss?(p)
            onAttempt()
        }
        func presentationControllerWillDismiss(_ p: UIPresentationController) { original?.presentationControllerWillDismiss?(p) }
        func presentationControllerDidDismiss(_ p: UIPresentationController) { original?.presentationControllerDidDismiss?(p) }
        func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
            original?.adaptivePresentationStyle?(for: controller, traitCollection: traitCollection) ?? controller.presentationStyle
        }
    }
}

/// Hiding the names from the settings switch or from the keyboard (⌥⌘H, IDEEN-74 ui 1227): every row, widget and
/// Spotlight entry reads the name again. Showing them again asks for Face ID first, as the switch does.
@MainActor
enum NameMaskSwitch {
    static let key = "maskNames"

    static func changed(_ on: Bool, store: PhoneStore) {
        store.projects = store.projects    // every row and title reads the name again
        store.writeSnapshot()               // widgets, quick actions, Spotlight
        // A Live Activity keeps the name it started with: it goes.
        if on { LiveDeploy.endAll() }
        AccessibilityNotification.Announcement(on ? L("Names hidden in the list, widgets and Spotlight", "Namen in Liste, Widgets und Spotlight verborgen")
                                                  : L("Names shown again", "Namen wieder sichtbar")).post()
    }

    /// The keyboard command: hides at once, shows only after Face ID.
    static func toggle(store: PhoneStore) {
        let d = UserDefaults.standard
        if !d.bool(forKey: key) { d.set(true, forKey: key); changed(true, store: store); return }
        Task {
            if await store.authenticate(L("Show the project names", "Projektnamen zeigen")) { d.set(false, forKey: key); changed(false, store: store) }
        }
    }
}

extension Color {
    /// Orange for small text: the system orange is about 2.3:1 on white; this one reaches 4.5:1 in light mode and is the system orange in dark mode.
    /// With "Increase Contrast" the light colors are darker still (7:1); the system colors brighten by themselves (IDEEN-74 ui 1212).
    static let warningText = Color(UIColor { t in t.userInterfaceStyle == .dark ? .systemOrange : (t.accessibilityContrast == .high ? Contrast.highWarning : Contrast.warning).ui })
    /// Red, green and blue for small text: the system colors are under 4.5:1 on white (see Contrast).
    static let errorText = Color(UIColor { t in t.userInterfaceStyle == .dark ? .systemRed : (t.accessibilityContrast == .high ? Contrast.highError : Contrast.error).ui })
    static let successText = Color(UIColor { t in t.userInterfaceStyle == .dark ? .systemGreen : (t.accessibilityContrast == .high ? Contrast.highSuccess : Contrast.success).ui })
    static let activeText = Color(UIColor { t in t.userInterfaceStyle == .dark ? .systemBlue : (t.accessibilityContrast == .high ? Contrast.highActive : Contrast.active).ui })
}

extension Contrast.RGB { var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) } }
