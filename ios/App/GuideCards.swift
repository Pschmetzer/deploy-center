// The cards above the list that explain it: a three-step tour in the demo, else one TipKit tip at a time.

import SwiftUI
import TipKit

struct SwipeTip: Tip {
    var title: Text { Text(L("Swipe a project", "Wische über ein Projekt")) }
    var message: Text? { Text(L("Right: pin. Left: deploy (the app asks first).", "Nach rechts: anheften. Nach links: deployen (mit Rückfrage).")) }
    var image: Image? { Image(systemName: "hand.draw") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct MenuTip: Tip {
    var title: Text { Text(L("Touch and hold a project", "Ein Projekt gedrückt halten")) }
    var message: Text? { Text(L("In the menu: deploy, roll back, open the domain, dashboard.", "Im Menü: Deployen, Zurückrollen, Domain öffnen, Dashboard.")) }
    var image: Image? { Image(systemName: "hand.tap") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}
struct WidgetTip: Tip {
    var title: Text { Text(L("Add a widget", "Widget hinzufügen")) }
    var message: Text? { Text(L("See what waits or failed on your Home Screen: touch and hold an empty spot, then Edit → Add Widget.", "Sieh auf dem Home-Bildschirm, was wartet oder fehlschlug: eine freie Stelle gedrückt halten, dann Bearbeiten → Widget hinzufügen.")) }
    var image: Image? { Image(systemName: "square.grid.2x2") }
    var options: [any TipOption] { MaxDisplayCount(1) }
}

struct GuideCards: View {
    @ObservedObject var store: PhoneStore
    @Binding var selection: String?
    @AppStorage("showTips") private var showTips = true
    @AppStorage("demoTourDone") private var tourDone = false
    @State private var tips = TipGroup(.ordered) { SwipeTip(); MenuTip(); WidgetTip() }

    private var screenshots: Bool {
        #if DEBUG
        Screenshots.running(ProcessInfo.processInfo.arguments)
        #else
        false
        #endif
    }

    var body: some View {
        if screenshots {
            EmptyView()
        } else if store.demo {
            if !tourDone, let failed = store.projects.first(where: \.failed) { tour(failed) }
        } else if showTips {
            // TipKit is set up in RootView: an empty group here would never run a task of its own.
            if let t = tips.currentTip as? SwipeTip { TipView(t) }
            if let t = tips.currentTip as? MenuTip { TipView(t) }
            if let t = tips.currentTip as? WidgetTip { TipView(t) }
        }
    }

    private func tour(_ failed: PhoneProject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Demo tour", "Demo-Rundgang")).font(.headline)
            Label(L("Open \(failed.shownName): its last build failed.", "Öffne \(failed.shownName): der letzte Build ist fehlgeschlagen."), systemImage: "1.circle")
            Label(L("Tap “Why it failed (log)”: the error is marked and keys are masked.", "Tippe auf „Warum es fehlschlug (Log)“: der Fehler ist markiert, Schlüssel sind maskiert."), systemImage: "2.circle")
            Label(L("Go back and deploy a waiting project: swipe left on it. The demo starts nothing real.", "Geh zurück und deploye ein wartendes Projekt: nach links wischen. Die Demo startet nichts Echtes."), systemImage: "3.circle")
            HStack {
                Button(L("Open \(failed.shownName)", "\(failed.shownName) öffnen")) { selection = failed.key }
                Spacer()
                Button(L("Close tour", "Rundgang schließen")) { tourDone = true }
            }
            .buttonStyle(.borderless)
        }
        .font(.footnote)
        .padding(.vertical, 4)
    }
}
