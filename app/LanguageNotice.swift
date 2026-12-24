// Deploy Center — told once when the app shows another language than the Mac prefers, with the way back.

import SwiftUI

enum LanguageNotice {
    static let key = "languageNoticeShown"

    static func due(shown: Bool, running: AppLanguage, mac: AppLanguage) -> Bool { !shown && running != mac }

    static func title(running: AppLanguage, mac: AppLanguage) -> String {
        func name(_ l: AppLanguage) -> String { l == .de ? L("German", "Deutsch") : L("English", "Englisch") }
        return L("The app is in \(name(running)), the Mac in \(name(mac))", "Die App steht auf \(name(running)), der Mac auf \(name(mac))")
    }
}

struct LanguageNoticeAlert: ViewModifier {
    @ObservedObject var store: Store
    @AppStorage(LanguageNotice.key) private var shown = false
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                if !Demo.on, LanguageNotice.due(shown: shown, running: .running, mac: AppLanguage.system.resolved) {
                    showing = true
                }
            }
            .alert(LanguageNotice.title(running: .running, mac: AppLanguage.system.resolved), isPresented: $showing) {
                Button(L("Keep it", "So lassen"), role: .cancel) { shown = true }
                Button(L("Use the Mac's language (restarts)", "Sprache des Macs nutzen (startet neu)")) {
                    shown = true
                    AppLanguage.system.save()
                    relaunchApp(running: store.allItems.filter { $0.state.isActive }.count, rollbacks: store.rollbackCountdowns.count)
                }
            } message: {
                Text(L("Change it any time in \(SettingsTab.general.path) → Language.", "Änderbar in \(SettingsTab.general.path) → Sprache."))
            }
    }
}

extension View {
    func languageNotice(_ store: Store) -> some View { modifier(LanguageNoticeAlert(store: store)) }
}
