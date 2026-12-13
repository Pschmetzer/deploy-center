// Deploy Center — the first opening in the morning shows what last night's check found, once per run.

import SwiftUI

enum NightlyCard {
    static let key = "nightlyCardSeen"

    /// Before noon, a run of the last 18 hours not shown yet.
    static func due(lastRun: Double?, seen: Double, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let r = lastRun, r > seen, now.timeIntervalSince1970 - r < 18 * 3600 else { return false }
        return calendar.component(.hour, from: now) < 12
    }

    static func lines(_ r: NightlyReport, mask: (String) -> String = { $0 }) -> [String] {
        let found = r.repos.filter { $0.newFindings > 0 || $0.newLeaks > 0 }.map { repo in
            var line = mask(repo.repo) + ": " + L("\(repo.newFindings) new findings", "\(repo.newFindings) neue Funde")
            if repo.newLeaks > 0 { line += L(", \(repo.newLeaks) new leaks", ", \(repo.newLeaks) neue Lecks") }
            return line
        }
        let failed = (r.failing ?? []).map { mask($0) + ": " + L("check failed", "Prüfung fehlgeschlagen") }
        let all = found + failed
        return all.isEmpty ? [L("\(r.repos.count) repos checked, nothing new.", "\(r.repos.count) Repos geprüft, nichts Neues.")] : all
    }
}

struct NightlyCardSheet: ViewModifier {
    @State private var report: NightlyReport?

    func body(content: Content) -> some View {
        content
            .task {
                guard !Demo.on,
                      let r = try? await Tool.json(["nightly", "status"], as: NightlyReport.self, timeout: 20),
                      NightlyCard.due(lastRun: r.lastRun, seen: UserDefaults.standard.double(forKey: NightlyCard.key)) else { return }
                report = r
            }
            .sheet(isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Last night's check", "Die Prüfung von letzter Nacht")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    if let r = report {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(NightlyCard.lines(r, mask: Demo.mask), id: \.self) { Text($0).textSelection(.enabled) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 260)
                    }
                    HStack {
                        Button(L("Open the nightly check", "Nächtliche Prüfung öffnen")) {
                            SettingsNav.prepare(.claude, anchor: "nightly"); close(); openSettings()
                        }
                        Spacer()
                        Button(L("Done", "Fertig")) { close() }.keyboardShortcut(.defaultAction)
                    }
                }.padding(16).frame(width: 440)
            }
    }

    @Environment(\.openSettings) private var openSettings

    /// Seen only once the person closed it: a card another sheet kept away comes again.
    private func close() {
        UserDefaults.standard.set(report?.lastRun ?? 0, forKey: NightlyCard.key)
        report = nil
    }
}

extension View {
    func nightlyCard() -> some View { modifier(NightlyCardSheet()) }
}
