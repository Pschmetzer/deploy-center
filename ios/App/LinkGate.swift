// Deploy Center for iPhone — Every link a view opens passes SafeLink first (IDEEN-74 F494, F496): the hosts' own pages
// and the projects' domains open at once, another host asks first with its name, an http: link never opens. Other
// schemes (mail, the system's settings) are the app's own and go on as before.

import SwiftUI
import UIKit

struct LinkGate: ViewModifier {
    @ObservedObject var store: PhoneStore
    @State private var pending: URL?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                switch url.scheme?.lowercased() {
                case "https":
                    switch SafeLink.verdict(url, known: store.projects.compactMap(\.domain)) {
                    case .open: return .systemAction
                    case .ask: pending = url; return .handled
                    case .refuse: refused(); return .discarded
                    }
                case "http", "javascript", "data", "file": refused(); return .discarded
                default: return .systemAction
                }
            })
            .alert(pending.flatMap(\.host).map(SafeLink.question) ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button(L("Open", "Öffnen")) { if let u = pending { UIApplication.shared.open(u) }; pending = nil }
                Button(L("Cancel", "Abbrechen"), role: .cancel) { pending = nil }
            } message: {
                Text(verbatim: pending?.absoluteString ?? "")
            }
    }

    private func refused() {
        store.say(L("This link was not opened: only https links without hidden characters open.",
                    "Dieser Link wurde nicht geöffnet: Es öffnen nur https-Links ohne versteckte Zeichen."), error: true)
    }
}

extension View {
    func linkGate(_ store: PhoneStore) -> some View { modifier(LinkGate(store: store)) }
}
