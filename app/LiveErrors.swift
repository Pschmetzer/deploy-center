// Deploy Center — the errors of the running sites as issues (deploys live-errors, docs/LIVE-ERRORS.md): a tab of the Info
// Center. All the work is in lib/x-live-errors.sh; this view only calls it.

import SwiftUI

struct LiveErrorReport: Decodable {
    struct Failing: Decodable { let project: String; let error: String }
    struct Issue: Decodable, Identifiable {
        let id: Int
        let project: String
        let repo: String?
        let title: String
        let source: String
        let status: String
        let regressed: Bool?
        let count: Int
        let first: String
        let last: String
        let `where`: [String]
        let stack: [String]
        let days: [String: Int]
        let fixStatus: String?
        let prUrl: String?

        /// "vercel:shop" is "shop".
        var name: String { project.split(separator: ":", maxSplits: 1).last.map(String.init) ?? project }
        /// The log writes "2026-12-25T02:14:27.087", always UTC.
        var lastDate: Date? { ISO8601DateFormatter().date(from: String(last.prefix(19)) + "Z") }
    }
    let scheduled: Bool
    let fix: Bool
    let lastRun: Double?
    let failing: [Failing]
    let issues: [Issue]
}

struct LiveErrorsView: View {
    /// The search field of the Info Center.
    var query = ""
    @State private var report: LiveErrorReport?
    @State private var showAll = false
    @State private var selected: Int?
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false

    static func listed(_ issues: [LiveErrorReport.Issue], query: String) -> [LiveErrorReport.Issue] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? issues : issues.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.project.localizedCaseInsensitiveContains(q) }
    }

    private var issues: [LiveErrorReport.Issue] { Self.listed(report?.issues ?? [], query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controls
            if let message { Text(verbatim: message).font(.caption).foregroundStyle(failed ? .red : .secondary).textSelection(.enabled) }
            if let f = report?.failing, !f.isEmpty {
                Text(L("Log not readable: \(f.map(\.project).joined(separator: ", "))", "Log nicht lesbar: \(f.map(\.project).joined(separator: ", "))"))
                    .font(.caption).foregroundStyle(.orange).help(f.map { "\($0.project): \($0.error)" }.joined(separator: "\n"))
            }
            HSplitView {
                List(issues, selection: $selected) { row($0).tag($0.id) }
                    .frame(minWidth: 400, idealWidth: 520)
                    .overlay { if issues.isEmpty { Text(report == nil ? L("Loading …", "Lädt …") : L("No live errors.", "Keine Live-Fehler.")).foregroundStyle(.secondary) } }
                detail.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .task(id: showAll) { await reload() }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(L("Read the logs now", "Logs jetzt lesen")) { Task { await run(["live-errors", "run"], timeout: 600) } }.disabled(busy)
            if busy { ProgressView().controlSize(.small) }
            Toggle(L("Every 15 minutes", "Alle 15 Minuten"), isOn: setting(report?.scheduled ?? false, "schedule"))
            Toggle(L("Claude fixes them", "Claude behebt sie"), isOn: setting(report?.fix ?? false, "fix"))
                .help(L("Every hour open errors go to a bug scan with Claude Code on this Mac. It opens a pull request.",
                        "Jede Stunde gehen offene Fehler an einen Bug-Scan mit Claude Code auf diesem Mac. Er öffnet einen Pull Request."))
            Spacer()
            Toggle(L("Resolved and ignored too", "Auch erledigte und ignorierte"), isOn: $showAll)
        }.toggleStyle(.checkbox)
    }

    private func setting(_ on: Bool, _ command: String) -> Binding<Bool> {
        Binding(get: { on }, set: { v in Task { await run(["live-errors", command, v ? "on" : "off"]) } })
    }

    private func row(_ i: LiveErrorReport.Issue) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: i.title).lineLimit(1)
            HStack(spacing: 10) {
                Text(verbatim: i.name)
                Text(verbatim: "\(i.count)×")
                if let d = i.lastDate { Text(d, format: .relative(presentation: .named)) }
                if i.regressed == true { Text(L("came back", "wieder da")).foregroundStyle(.red) }
                if i.status != "open" { Text(Self.status(i.status)) }
                if i.fixStatus == "pr" { Text(L("fix PR", "Fix-PR")).foregroundStyle(Color.successText) }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    static func status(_ s: String) -> String {
        switch s {
        case "resolved": return L("resolved", "erledigt")
        case "ignored": return L("ignored", "ignoriert")
        default: return L("open", "offen")
        }
    }

    @ViewBuilder private var detail: some View {
        if let i = report?.issues.first(where: { $0.id == selected }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: i.title).font(.headline).textSelection(.enabled)
                    Text(verbatim: "#\(i.id) · \(i.name) · \(i.source == "browser" ? "Browser" : "Server") · \(Self.status(i.status))").foregroundStyle(.secondary)
                    HStack {
                        if i.status == "open" {
                            Button(L("Resolve", "Erledigt")) { Task { await run(["live-errors", "resolve", String(i.id)]) } }
                                .help(L("Comes back when a later release shows it again.", "Kommt zurück, wenn ein späteres Release ihn wieder zeigt."))
                            Button(L("Ignore", "Ignorieren")) { Task { await run(["live-errors", "ignore", String(i.id)]) } }
                        } else {
                            Button(L("Open again", "Wieder öffnen")) { Task { await run(["live-errors", "reopen", String(i.id)]) } }
                        }
                        if let u = i.prUrl.flatMap(URL.init(string:)) { Link(L("Fix pull request", "Fix-Pull-Request"), destination: u) }
                    }.disabled(busy)
                    if i.fixStatus == "clean" {
                        Text(L("Claude found nothing to change in the code: this one needs a person.", "Claude hat im Code nichts zu ändern gefunden: Hier muss ein Mensch ran.")).foregroundStyle(.orange)
                    }
                    if !i.where.isEmpty { Text(verbatim: i.where.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled) }
                    if !i.stack.isEmpty { Text(verbatim: i.stack.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled) }
                    ForEach(i.days.sorted { $0.key > $1.key }, id: \.key) { d in
                        HStack { Text(verbatim: d.key).monospacedDigit(); Text(verbatim: "\(d.value)×").foregroundStyle(.secondary) }.font(.caption)
                    }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(L("Pick an error.", "Wähle einen Fehler.")).foregroundStyle(.secondary).padding(12)
        }
    }

    private func reload() async {
        guard !Demo.on else { return }
        do { report = try await Tool.json(["live-errors", "list"] + (showAll ? ["--all"] : []) + ["--json"], as: LiveErrorReport.self, timeout: 30) }
        catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
    }

    private func run(_ args: [String], timeout: Double = 60) async {
        busy = true; defer { busy = false }
        do {
            let out = String(data: try await Tool.run(args, timeout: timeout), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            message = out.isEmpty ? nil : LogTools.maskSecrets(out); failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await reload()
    }
}
