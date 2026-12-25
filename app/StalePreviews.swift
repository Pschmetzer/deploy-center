// Deploy Center — Stale previews (`deploys stale-previews`, lib/x-stale-previews.sh): previews whose pull request is
// merged or closed, or that nobody touched for two weeks, in Settings → Platforms. A click on "Check" runs the read;
// nothing is deleted from here, each row opens the preview and names why it can go.

import SwiftUI
import AppKit

struct StalePreview: Decodable, Equatable {
    let project: String
    let platform: String
    let pr: String?
    let branch: String?
    let url: String?
    let why: String
    let days: Int?
}

enum StalePreviews {
    /// The list `deploys stale-previews --json` prints; empty for anything else. Pure.
    static func parse(_ data: Data?) -> [StalePreview]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([StalePreview].self, from: data)
    }

    /// The ones that can go, and the old ones whose pull request nobody could read (why "unknown"): those may be open. Pure.
    static func split(_ l: [StalePreview]) -> (gone: [StalePreview], unknown: [StalePreview]) {
        (l.filter { $0.why != "unknown" }, l.filter { $0.why == "unknown" })
    }

    /// Why a preview is listed, in words. Pure.
    static func reason(_ s: StalePreview) -> String {
        switch s.why {
        case "merged": return L("PR #\(s.pr ?? "?") is merged", "PR #\(s.pr ?? "?") ist gemergt")
        case "closed": return L("PR #\(s.pr ?? "?") is closed", "PR #\(s.pr ?? "?") ist geschlossen")
        case "unknown": return L("PR #\(s.pr ?? "?"): state unknown, it may still be open", "PR #\(s.pr ?? "?"): Zustand unbekannt, vielleicht noch offen")
        default:
            guard let d = s.days else { return L("untouched for a long time", "lange nicht angefasst") }
            return L("untouched for \(d) days", "seit \(d) Tagen nicht angefasst")
        }
    }

    /// The headline after a check. Pure.
    static func summary(_ n: Int) -> String {
        switch n {
        case 0: return L("No stale preview.", "Keine veraltete Vorschau.")
        case 1: return L("1 preview can go.", "1 Vorschau kann weg.")
        default: return L("\(n) previews can go.", "\(n) Vorschauen können weg.")
        }
    }
}

struct StalePreviewsCard: View {
    @State private var list: [StalePreview]?
    @State private var checking = false
    @State private var failed: String?

    var body: some View {
        Section(L("Previews to tidy up", "Vorschauen zum Aufräumen")) {
            HStack {
                Text(list.map { StalePreviews.summary(StalePreviews.split($0).gone.count) }
                     ?? L("Previews of merged or closed pull requests, and ones untouched for 14 days.",
                          "Vorschauen gemergter oder geschlossener Pull Requests und solche, die 14 Tage niemand angefasst hat."))
                    .font(.callout).foregroundStyle(list == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if let why = failed {
                CardFailure(text: L("Could not read the previews. In the terminal: deploys stale-previews", "Die Vorschauen ließen sich nicht lesen. Im Terminal: deploys stale-previews"), why: why) { await check() }
            }
            let parts = StalePreviews.split(list ?? [])
            rows(parts.gone)
            if !parts.gone.isEmpty {
                Text(L("Nothing is deleted from here: tidy them up in each host's dashboard.", "Hier wird nichts gelöscht: räume sie im Dashboard des jeweiligen Hosts auf."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !parts.unknown.isEmpty {
                Text(L("State unknown (\(parts.unknown.count)): the pull request could not be read. Check it before you delete.",
                       "Zustand unbekannt (\(parts.unknown.count)): Der Pull Request ließ sich nicht lesen. Prüfe ihn, bevor du löschst."))
                    .font(.callout)
                rows(parts.unknown)
            }
        }
    }

    private func rows(_ l: [StalePreview]) -> some View {
        ForEach(Array(l.enumerated()), id: \.offset) { _, s in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Demo.mask(s.project)) (\(s.platform))" + (s.branch.map { " · \(Demo.mask($0))" } ?? "")).font(.callout)
                    Text(StalePreviews.reason(s)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let u = s.url, let url = URL(string: u), !Demo.on {
                    Button(L("Open", "Öffnen")) { NSWorkspace.shared.open(url) }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func check() async {
        checking = true; failed = nil
        let a = await Tool.answer(["stale-previews", "--json"], timeout: 180)
        let parsed = StalePreviews.parse(a.data)
        list = parsed; failed = parsed == nil ? a.why : nil; checking = false
    }
}
