// Deploy Center — In a project's details: one deploy at a chosen time (`deploys deploy-at`), and the planned one
// with its Cancel button. Nothing is planned without a click and a confirmation.

import SwiftUI

struct PlannedDeploy: Decodable, Equatable {
    let platform: String
    let name: String
    let at: Double

    static func of(_ list: [PlannedDeploy], platform: String, name: String) -> PlannedDeploy? {
        list.first { $0.platform == platform && $0.name == name }
    }
    /// "2026-12-24 18:00" in local time, as `deploy-at` reads it.
    static func argument(_ d: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
    /// The heading of the folded section: a waiting plan shows without opening it.
    static func title(_ p: PlannedDeploy?) -> String {
        guard let p else { return L("Deploy later", "Später deployen") }
        let t = uiTimeOrDay(Date(timeIntervalSince1970: p.at))
        return L("Deploy later – planned: \(t)", "Später deployen – geplant: \(t)")
    }
}

struct DeployLaterSection: View {
    @ObservedObject var store: Store
    let item: Item
    @State private var open = false
    @State private var when = Date().addingTimeInterval(3600)
    @State private var planned: PlannedDeploy?
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        if item.deployable && !store.observer {
            DisclosureGroup(PlannedDeploy.title(planned), isExpanded: $open) {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = planned {
                        HStack {
                            let t = uiTimeOrDay(Date(timeIntervalSince1970: p.at))
                            Text(L("Planned: \(t)", "Geplant: \(t)"))
                            Spacer()
                            Button(L("Cancel the plan", "Plan abbrechen")) { cancel() }
                        }
                    }
                    HStack {
                        DatePicker(L("Start", "Start"), selection: $when,
                                   in: Date()...Date().addingTimeInterval(7 * 86400 - 300))
                        Button(planned == nil ? L("Plan …", "Planen …") : L("Change …", "Ändern …")) { confirming = true }
                    }
                    Text(L("Once, only if the branch has not moved by then. The Mac has to be awake.",
                           "Einmalig, nur wenn der Branch bis dahin unverändert ist. Der Mac muss wach sein."))
                        .font(.caption).foregroundStyle(.secondary)
                    if let error { ErrorText(error) }
                }
                .font(.callout)
            }
            // With the details, not only once unfolded; again on unfolding.
            .task(id: "\(item.id) \(open)") { await reload() }
            .confirmationDialog(L("Plan a deploy of \(Demo.mask(item.name))?", "Deploy von \(Demo.mask(item.name)) planen?"),
                                isPresented: $confirming, titleVisibility: .visible) {
                Button(L("Plan", "Planen")) {
                    // A planned deploy goes live by itself later: it is asked for now.
                    Task {
                        guard await OwnerCheck.confirmLive(1, critical: store.isCritical(item)) else { return }
                        store.planDeploy([item], time: PlannedDeploy.argument(when)) { Task { await reload() } }
                    }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            } message: {
                Text(L("Goes live at \(uiTimeOrDay(when)) with the commit seen now.",
                       "Geht um \(uiTimeOrDay(when)) mit dem jetzt gesehenen Commit live."))
            }
        }
    }

    private func reload() async {
        do {
            let list = try await Tool.json(["deploy-at", "list", "--json"], as: [PlannedDeploy].self, timeout: 20)
            planned = PlannedDeploy.of(list, platform: item.platform.cli, name: item.name)
            error = nil
        } catch { fail(error) }
    }

    /// A script's error can name projects: stand-ins in demo mode.
    private func fail(_ e: Error) { error = Demo.scrub(LogTools.maskSecrets(e.localizedDescription), items: store.allItems) }

    private func cancel() {
        guard Store.safeArg(item.name) else { return }
        Task {
            do {
                _ = try await Tool.run(["deploy-at", "cancel", "\(item.platform.cli):\(item.name)"], timeout: 30)
                await reload()
            } catch { fail(error) }
        }
    }
}
