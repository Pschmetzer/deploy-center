// Deploy Center — the menu bar's per-project actions: a menu in the menu has no right click, so "Deploy …" (asked
// about first), the site and the build log sit in a submenu per project that waits or failed.

import SwiftUI

struct MenuBarProjectActions: View {
    @ObservedObject var store: Store
    let rows: [Item]
    let openMain: () -> Void

    var body: some View {
        if !rows.isEmpty {
            Menu(L("Deploy, site, log", "Deployen, Seite, Log")) {
                ForEach(rows.prefix(12)) { i in
                    Menu(Demo.mask(i.name)) {
                        if ListKeys.canDeploy(i, observer: store.observer) {
                            Button(L("Deploy …", "Deployen …")) { deploy(i) }
                        }
                        if let u = i.link.flatMap(URL.init(string:)) { Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) } }
                        if store.provider(i.platform)?.caps.logs != false {
                            Button(L("Build log …", "Build-Log …")) { store.pendingLog = Store.key(i); openMain() }
                        }
                        Button(L("Show in window", "Im Fenster zeigen")) { store.show(i); openMain() }
                    }
                }
            }
        }
    }

    /// One question, then the same way a row deploys (owner check, deploy window, typed name).
    private func deploy(_ i: Item) {
        let text = DeployConfirm.message([i], platforms: false) + DeployConfirm.headNote([i]) + DeployConfirm.riskNote([i])
            + store.confirmMarks([i])
        guard SafeAlert.confirm(L("Put \(Demo.mask(i.name)) live now?", "\(Demo.mask(i.name)) jetzt live schalten?"), text,
                                action: Wording.goLive) else { return }
        store.deployOne(i, preview: false)
    }
}
