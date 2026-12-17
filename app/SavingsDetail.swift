// Deploy Center — What the figures of the savings banner stand for, for their popovers.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SavingsDetail {
    /// One line per project, the biggest saving first. Cells quoted, a leading = + - @ defused for spreadsheets;
    /// an unknown amount stays empty, not 0.
    static func csv(_ l: LedgerReport, mask: (String) -> String = { $0 }) -> String {
        func cell(_ s: String) -> String {
            let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s
            return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func num(_ v: Double?, _ digits: Int) -> String {
            v.map { String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
        }
        let rows = l.projects.sorted { ($0.savedUsd ?? 0, $0.savedMinutes ?? 0) > ($1.savedUsd ?? 0, $1.savedMinutes ?? 0) }.map { r in
            [cell(mask(r.name)), cell(r.platform), num(r.pushes, 0), num(r.builds, 0), num(r.skipped, 0), num(r.savedMinutes, 1), num(r.savedUsd, 2)]
                .joined(separator: ",")
        }
        return (["project,platform,pushes,builds,skipped,saved_minutes,saved_usd"] + rows).joined(separator: "\n") + "\n"
    }

    /// Where the saved amount comes from: minutes per platform, the price, and that it is an estimate.
    static func amountLines(_ l: LedgerReport) -> [String] {
        var out: [String] = []
        if l.vercelMinutes >= 1 { out.append("Vercel: " + SavingsFormat.minutes(l.vercelMinutes) + " " + L("build minutes", "Build-Minuten")) }
        if l.renderMinutes >= 1 { out.append("Render: " + SavingsFormat.minutes(l.renderMinutes) + " " + L("pipeline minutes", "Pipeline-Minuten")) }
        if let usd = l.usd, usd > 0 {
            out.append(L("Priced at ", "Bepreist mit ") + SavingsFormat.usd(usd) + (l.usdComplete ? "" : L(" (some projects have no price yet)", " (für manche Projekte fehlt noch ein Preis)")))
        }
        out.append(L("An estimate from the builds skipped since auto-deploy was turned off.", "Eine Schätzung aus den Builds, die seit dem Abschalten von Auto-Deploy übersprungen wurden."))
        return out
    }

    /// The projects with the most skipped builds, at most five, then how many more there are.
    static func skippedLines(_ l: LedgerReport, mask: (String) -> String = { $0 }) -> [String] {
        let rows = l.projects.filter { $0.skipped > 0 }.sorted { $0.skipped > $1.skipped }
        var out = rows.prefix(5).map { mask($0.name) + ": " + SavingsFormat.count($0.skipped) }
        if rows.count > 5 { out.append(L("and \(rows.count - 5) more projects", "und \(rows.count - 5) weitere Projekte")) }
        if out.isEmpty { out.append(L("No build was skipped yet.", "Noch kein Build übersprungen.")) }
        return out
    }
}

/// A figure in the banner that opens a small popover with its lines.
extension SavingsDetail {
    /// The figure and its lines as plain text, for the books.
    static func calculation(_ title: String, _ lines: [String]) -> String { ([title] + lines).joined(separator: "\n") }
}

/// Saves the ledger's projects as a CSV file.
struct LedgerExportButton: View {
    let ledger: LedgerReport
    @State private var error: String?

    var body: some View {
        Button(L("Export per project (CSV) …", "Je Projekt exportieren (CSV) …")) { save() }.buttonStyle(.link)
            .disabled(ledger.projects.isEmpty)
        if let error { Text(error).font(.caption).foregroundStyle(Color.dangerText) }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "savings-by-project.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(SavingsDetail.csv(ledger, mask: { Demo.mask($0) }).utf8).write(to: url, options: .atomic); error = nil }
        catch let failure { error = L("Could not save: \(failure.localizedDescription)", "Konnte nicht speichern: \(failure.localizedDescription)") }
    }
}

struct FigureButton: View {
    let title: String
    let lines: [String]
    @State private var open = false

    var body: some View {
        Button(title) { open.toggle() }
            .buttonStyle(.link).font(.callout.weight(.semibold))
            .accessibilityHint(L("Shows where this number comes from", "Zeigt, woher diese Zahl kommt"))
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines, id: \.self) { Text($0).font(.callout) }
                    Button(L("Copy calculation", "Rechnung kopieren")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SavingsDetail.calculation(title, lines), forType: .string)
                    }.controlSize(.small)
                }
                    .padding(10).frame(maxWidth: 320, alignment: .leading)
            }
    }
}
