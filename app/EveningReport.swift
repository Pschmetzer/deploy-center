// Deploy Center — Settings > Deploy: the evening report. A switch and the time (`deploys evening schedule on HH:MM|off`,
// launchd; off until switched on) and the latest report (`deploys evening last --json`): PRs merged per owner, went
// live, failed, fixed by autofix, still open. The report itself and its notification come from the script; this view
// only switches it and shows what it saved. Nothing here deploys or merges.

import SwiftUI

/// `deploys evening last --json`. Every field is optional, so an older or newer script still decodes.
struct EveningReport: Decodable, Equatable {
    struct Owner: Decodable, Equatable { let owner: String; let merged: Int? }
    struct Merged: Decodable, Equatable { let total: Int?; let source: String?; let owners: [Owner]?; let byDeployCenter: Int? }
    struct Named: Decodable, Equatable { let name: String? }
    struct Fixed: Decodable, Equatable { let project: String? }
    let since: String?
    let until: String?
    let merged: Merged?
    let live: [Named]?
    let failed: [Named]?
    let autofixed: [Fixed]?
    let open: Int?
}

/// Pure: the lines the settings show for one report.
enum EveningReportText {
    static func lines(_ r: EveningReport) -> [String] {
        let owners = (r.merged?.owners ?? []).map { "\(Demo.mask($0.owner)) \($0.merged ?? 0)" }.joined(separator: ", ")
        let m = r.merged?.total ?? 0
        return [
            L("PRs merged: \(m)", "PRs gemergt: \(m)") + (owners.isEmpty ? "" : " (\(owners))"),
            L("Went live: \(r.live?.count ?? 0)", "Live gegangen: \(r.live?.count ?? 0)"),
            L("Failed: \(r.failed?.count ?? 0)", "Fehlgeschlagen: \(r.failed?.count ?? 0)"),
            L("Fixed by autofix: \(r.autofixed?.count ?? 0)", "Vom Autofix repariert: \(r.autofixed?.count ?? 0)"),
            r.open.map { L("Still open: \($0)", "Noch offen: \($0)") } ?? L("Still open: not read", "Noch offen: nicht gelesen"),
        ]
    }

    /// "2026-12-12 20:00" from the report's end (UTC in the file), in the Mac's time zone.
    static func when(_ r: EveningReport) -> String? {
        guard let u = r.until, let d = ISO8601DateFormatter().date(from: u) else { return nil }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
}

struct EveningReportSettings: View {
    private struct Status: Decodable { let scheduled: Bool?; let at: String? }
    @State private var on = false
    @State private var time = AutoDeploySettings.time("20:00")
    @State private var report: EveningReport?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Section {
            Toggle(L("Every evening: a notification with the figures of the day", "Jeden Abend: eine Mitteilung mit den Zahlen des Tages"),
                   isOn: Binding(get: { on }, set: { v in Task { await apply(on: v) } }))
            DatePicker(L("At", "Um"), selection: Binding(get: { time }, set: { t in time = t; if on { Task { await apply(on: true) } } }),
                       displayedComponents: .hourAndMinute)
            Text(L("PRs merged per owner, went live, failed, fixed by autofix, still open. Reads only; off until switched on. In the terminal: deploys evening.",
                   "Gemergte PRs je Owner, live gegangen, fehlgeschlagen, vom Autofix repariert, noch offen. Liest nur; aus, bis eingeschaltet. Im Terminal: deploys evening."))
                .font(.caption).foregroundStyle(.secondary)
            if let r = report {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Latest report", "Letzter Bericht") + (EveningReportText.when(r).map { " · \($0)" } ?? "")).font(.callout.weight(.semibold))
                    ForEach(EveningReportText.lines(r), id: \.self) { Text($0).font(.callout) }
                }
                .accessibilityElement(children: .combine)
            }
            Button(L("Make today's report now", "Heutigen Bericht jetzt erstellen")) { Task { await makeNow() } }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        } header: {
            Text(L("Evening report", "Abendbericht"))
        }
        .disabled(busy)
        .task { await reload() }
    }

    private func reload() async {
        if let d = try? await Tool.run(["evening", "schedule", "status", "--json"], timeout: 30),
           let s = try? JSONDecoder().decode(Status.self, from: d) {
            on = s.scheduled ?? false
            if let a = s.at { time = AutoDeploySettings.time(a) }
        }
        if let d = try? await Tool.run(["evening", "last", "--json"], timeout: 30) {
            report = try? JSONDecoder().decode(EveningReport.self, from: d)
        }
    }

    private func apply(on v: Bool) async {
        busy = true; defer { busy = false }
        do {
            let out = try await Tool.run(v ? ["evening", "schedule", "on", AutoDeploySettings.text(time)] : ["evening", "schedule", "off"], timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").last.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }

    /// A click: the report of the day so far, saved and shown here, without a notification.
    private func makeNow() async {
        busy = true; defer { busy = false }
        do { _ = try await Tool.run(["evening", "--no-notify"], timeout: 120); message = nil }
        catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await reload()
    }
}
