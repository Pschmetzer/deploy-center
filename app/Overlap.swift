// Deploy Center — Double work (`deploys overlap`, lib/x-overlap.sh): open pull requests, session branches and Claude
// Code sessions on this Mac that change the same files or have a similar title, in Settings → Claude. A click on
// "Check" runs the read. Only a display: nothing is held back, closed, merged or stopped from here.

import SwiftUI
import AppKit

struct OverlapSide: Decodable, Equatable {
    let kind: String
    let label: String
    let title: String?
    let url: String?
}
struct OverlapPair: Decodable, Equatable, Identifiable {
    let repo: String
    let key: String
    let a: OverlapSide
    let b: OverlapSide
    let files: Int
    let sharedFiles: [String]
    let similarity: Double
    let why: [String]
    var id: String { key }
}
struct OverlapReport: Decodable, Equatable {
    let items: Int
    let pairs: [OverlapPair]
}

enum Overlap {
    /// The report `deploys overlap --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> OverlapReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(OverlapReport.self, from: data)
    }

    /// "#10", "claude/tax" or "session 501" in the language of the app. Pure.
    static func label(_ s: OverlapSide) -> String {
        guard s.kind == "local", s.label.hasPrefix("session ") else { return Demo.mask(s.label) }
        return L("session ", "Sitzung ") + String(s.label.dropFirst("session ".count))
    }

    /// Why two pieces of work look alike, in words. Pure.
    static func reason(_ p: OverlapPair) -> String {
        var parts: [String] = []
        if p.files > 0 {
            let shown = p.sharedFiles.prefix(2).joined(separator: ", ")
            parts.append(p.files == 1 ? L("1 shared file (\(shown))", "1 gemeinsame Datei (\(shown))")
                                      : L("\(p.files) shared files (\(shown))", "\(p.files) gemeinsame Dateien (\(shown))"))
        }
        if p.why.contains("title") {
            let pct = Int((p.similarity * 100).rounded())
            parts.append(L("similar title (\(pct) %)", "ähnlicher Titel (\(pct) %)"))
        }
        return parts.joined(separator: ", ")
    }

    /// The headline after a check. Pure.
    static func summary(_ r: OverlapReport) -> String {
        switch r.pairs.count {
        case 0: return L("No double work among \(r.items) open pieces of work.", "Keine Doppelarbeit unter \(r.items) offenen Arbeiten.")
        case 1: return L("1 pair may be the same work.", "1 Paar könnte dieselbe Arbeit sein.")
        default: return L("\(r.pairs.count) pairs may be the same work.", "\(r.pairs.count) Paare könnten dieselbe Arbeit sein.")
        }
    }
}

struct OverlapCard: View {
    @State private var report: OverlapReport?
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        Section(L("Double work", "Doppelarbeit")) {
            HStack {
                Text(report.map { Overlap.summary($0) }
                     ?? L("Open pull requests, session branches and sessions on this Mac that change the same files or have a similar title.",
                          "Offene Pull Requests, Sitzungs-Branches und Sitzungen auf diesem Mac, die dieselben Dateien ändern oder einen ähnlichen Titel haben."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if failed {
                Text(L("Could not compare the work. In the terminal: deploys overlap", "Die Arbeiten ließen sich nicht vergleichen. Im Terminal: deploys overlap"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach(report?.pairs ?? []) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Demo.mask(p.repo)): \(Overlap.label(p.a)) · \(Overlap.label(p.b))").font(.callout.weight(.semibold))
                    Text(Overlap.reason(p)).font(.caption)
                    ForEach([p.a, p.b], id: \.label) { s in
                        HStack {
                            Text("\(Overlap.label(s)) \(Demo.mask(s.title ?? ""))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if let u = s.url, !u.isEmpty, let url = URL(string: u), !Demo.on {
                                Button(L("Open", "Öffnen")) { NSWorkspace.shared.open(url) }.controlSize(.small)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if let r = report, !r.pairs.isEmpty {
                Text(L("Only a display: nothing is held back, closed or stopped. New pairs as a notice: deploys overlap --notify",
                       "Nur eine Anzeige: nichts wird zurückgehalten, geschlossen oder gestoppt. Neue Paare als Mitteilung: deploys overlap --notify"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func check() async {
        checking = true; failed = false
        let data = try? await Tool.run(["overlap", "--json"], timeout: 240)
        let parsed = Overlap.parse(data)
        report = parsed; failed = parsed == nil; checking = false
    }
}
