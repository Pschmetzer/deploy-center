// Deploy Center — the Claude sessions part of the menu bar menu (SessionControl.swift holds the store and the window).

import SwiftUI

/// One line in the menu, only when sessions report in; it opens the window.
struct SessionControlMenuSection: View {
    @ObservedObject var store = SessionControlStore.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if !store.live.isEmpty {
            Button(SessionControlText.summary(store.sessions) + " …") { openWindow(id: "control"); NSApp.activate(ignoringOtherApps: true) }
            ForEach(SessionControlText.menuItems(store.sessions), id: \.id) { line in
                Button("   " + line.text) { openWindow(id: "control"); NSApp.activate(ignoringOtherApps: true) }
            }
        }
    }
}
