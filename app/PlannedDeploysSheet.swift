// Deploy Center — The sheet with the planned one-off deploys (from the main window's More menu).

import SwiftUI
import AppKit

/// The one-off deploys planned with `deploys deploy-at`, each with Cancel. Nothing is planned or started here.
struct PlannedDeploysSheet: View {
    let observer: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var list: [PlannedDeploy]?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Planned deploys", "Geplante Deploys")).font(.headline)
            if let error {
                Text(error).font(.caption).foregroundStyle(Color.warningText).textSelection(.enabled)
            }
            if let list {
                if list.isEmpty {
                    Text(L("No deploy is planned.", "Es ist kein Deploy geplant.")).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(list, id: \.key) { p in line(p) }
                        }
                    }
                    .frame(maxHeight: 260)
                }
            } else if error == nil {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            HStack {
                Spacer()
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 440)
        .task { await reload() }
    }

    private func line(_ p: PlannedDeploy) -> some View {
        HStack {
            Text(Demo.mask(p.name) + " (\(p.platform))").lineLimit(1)
            Spacer()
            Text(uiTimeOrDay(Date(timeIntervalSince1970: p.at))).foregroundStyle(.secondary).monospacedDigit()
            if !observer { Button(L("Cancel the plan", "Plan abbrechen")) { cancel(p) }.controlSize(.small) }
        }
    }

    private func reload() async {
        do {
            list = try await Tool.json(["deploy-at", "list", "--json"], as: [PlannedDeploy].self, timeout: 20)
            error = nil
        } catch let e { error = LogTools.maskSecrets(e.localizedDescription) }
    }

    private func cancel(_ p: PlannedDeploy) {
        guard !observer, Store.safeArg(p.name) else { return }
        Task {
            do {
                _ = try await Tool.run(["deploy-at", "cancel", p.key], timeout: 30)
                await reload()
            } catch let e { error = LogTools.maskSecrets(e.localizedDescription) }
        }
    }
}

extension PlannedDeploy {
    /// "vercel:shop", as `deploy-at cancel` takes it.
    var key: String { "\(platform):\(name)" }
}
