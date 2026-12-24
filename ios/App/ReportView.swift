// Deploy Center for iPhone — the deploy report on screen (IDEEN-74 N): the week, month, quarter or a free period from
// the histories this device has read, to share as text (plain, Slack, Teams), as a PDF or as a mail draft. Reads only.

import SwiftUI
import UIKit

struct ReportView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// 0: the free period.
    @State private var span = 7
    @State private var days = 14
    @State private var template = WeeklyReport.Template.management
    @State private var format = ChatFormat.plain
    @State private var hideNames = false
    @State private var all: [WeeklyReport.Deploy] = []
    @State private var pdf: URL?

    /// The organization turned sharing off: no mail draft and no PDF either.
    private var noShare: Bool { ManagedConfig.current.refusal(.share) != nil }

    private var text: String {
        var o = WeeklyReport.Options()
        o.kind = span == 30 ? .month : span == 90 ? .quarter : .week
        o.days = span == 0 ? days : nil
        o.template = template
        o.hideNames = hideNames || NameMask.on
        o.asOf = store.loadedAt
        return WeeklyReport.text(all, now: Date(), zone: .current, options: o)
    }

    /// The report without the Markdown heading marks, in the chosen chat's markup.
    private var shared: String { format.render(ChatFormat.markup(fromPlain: text.replacingOccurrences(of: "## ", with: ""))) }

    var body: some View {
        let shared = shared
        NavigationStack {
            Form {
                Section {
                    Picker(L("Period", "Zeitraum"), selection: $span) {
                        Text(L("Week", "Woche")).tag(7)
                        Text(L("Month", "Monat")).tag(30)
                        Text(L("Quarter", "Quartal")).tag(90)
                        Text(L("Other", "Andere")).tag(0)
                    }
                    if span == 0 { Stepper(L("\(days) days", "\(days) Tage"), value: $days, in: 1...366) }
                    Picker(L("Length", "Umfang"), selection: $template) {
                        Text(L("Short", "Kurz")).tag(WeeklyReport.Template.short)
                        Text(L("Management", "Überblick")).tag(WeeklyReport.Template.management)
                        Text(L("Technical", "Technisch")).tag(WeeklyReport.Template.technical)
                    }
                    Picker(L("Format", "Format"), selection: $format) { ForEach(ChatFormat.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if !NameMask.on { Toggle(L("Hide project names", "Projektnamen verbergen"), isOn: $hideNames) }
                }
                Section {
                    ShareLink(item: shared) { Label(L("Share as text", "Als Text teilen"), systemImage: "square.and.arrow.up") }.managedShare()
                    Button { if let u = mailDraft(shared) { openURL(u) } } label: { Label(L("Mail draft", "Mail-Entwurf"), systemImage: "envelope") }.disabled(noShare)
                    if let pdf {
                        ShareLink(item: pdf) { Label(L("Share the PDF", "PDF teilen"), systemImage: "doc.richtext") }.managedShare()
                    } else {
                        Button { pdf = Self.pdf(ChatFormat.plain.render(shared)) } label: { Label(L("Make a PDF", "PDF erstellen"), systemImage: "doc") }.disabled(noShare)
                    }
                }
                Section {
                    Text(verbatim: shared).font(.footnote).textSelection(.enabled)
                } footer: {
                    Text(L("From the histories this device has read; providers keep only the latest deploys, so these are at least the numbers.",
                           "Aus den Verläufen, die dieses Gerät gelesen hat; die Anbieter behalten nur die letzten Deploys, die Zahlen gelten also mindestens."))
                }
            }
            .navigationTitle(L("Report", "Bericht"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .task { all = ReportData.all(store.projects, demo: store.demo) }
            // A PDF of other settings would be the wrong report.
            .onChange(of: shared) { pdf = nil }
        }
    }

    /// The person's mail app with subject and text filled in; nothing is sent by the app.
    private func mailDraft(_ body: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.queryItems = [URLQueryItem(name: "subject", value: L("Deploy report", "Deploy-Bericht")), URLQueryItem(name: "body", value: body)]
        return c.url
    }

    /// A4 pages in the temporary folder.
    static func pdf(_ text: String) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842), margin: CGFloat = 40, width = page.width - 2 * margin
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var y = margin
            for line in text.components(separatedBy: "\n") {
                let s = (line.isEmpty ? " " : line) as NSString
                let height = s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                            attributes: attributes, context: nil).height.rounded(.up)
                if y > margin && y + height > page.height - margin { context.beginPage(); y = margin }
                s.draw(in: CGRect(x: margin, y: y, width: width, height: height), withAttributes: attributes)
                y += height + 3
            }
        }
        var url = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-report.pdf")
        do { try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } catch { return nil }
        var v = URLResourceValues(); v.isExcludedFromBackup = true; try? url.setResourceValues(v)
        return url
    }
}
