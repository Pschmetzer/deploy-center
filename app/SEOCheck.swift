// Deploy Center — Search engines (`deploys seo-check`, lib/x-seo-check.sh): production sites hidden from search
// engines by accident (a noindex, or a robots.txt that disallows everything). In Settings → Platforms; "Check" runs it.

import SwiftUI

struct SEOCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let platform: String
        let name: String
        let url: String
        let hidden: [String]
        let notes: [String]
        let state: String
    }
    let sites: [Site]
    let hidden: Int

    /// What `deploys seo-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> SEOCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SEOCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zu prüfen.") }
        switch hidden {
        case 0: return L("Every production site can be indexed.", "Jede Produktionsseite kann indexiert werden.")
        case 1: return L("1 production site is hidden from search engines.", "1 Produktionsseite ist vor Suchmaschinen versteckt.")
        default: return L("\(hidden) production sites are hidden from search engines.", "\(hidden) Produktionsseiten sind vor Suchmaschinen versteckt.")
        }
    }

    /// Why a site is hidden, in the user's language. Pure.
    static func reason(_ s: Site) -> String {
        s.hidden.map { h -> String in
            switch h {
            case "noindex header": return L("noindex header", "noindex-Header")
            case "noindex meta tag": return L("noindex meta tag", "noindex-Meta-Tag")
            case "robots.txt disallows all": return L("robots.txt disallows all", "robots.txt sperrt alles")
            default: return h
            }
        }.joined(separator: ", ")
    }
}

struct SEOCheckCard: View {
    @State private var report: SEOCheckReport?
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        Section(L("Search engines", "Suchmaschinen")) {
            HStack {
                Text(report?.summary ?? L("Whether a production site is hidden from search engines by accident (noindex, or robots.txt).",
                                          "Ob eine Produktionsseite versehentlich vor Suchmaschinen versteckt ist (noindex oder robots.txt)."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if failed {
                Text(L("Could not check the sites. In the terminal: deploys seo-check", "Die Seiten ließen sich nicht prüfen. Im Terminal: deploys seo-check"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach((report?.sites ?? []).filter { $0.state == "hidden" }, id: \.url) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask("\(s.platform):\(s.name)")).font(.callout)
                    Text(SEOCheckReport.reason(s)).font(.caption).foregroundStyle(Color.warningText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        checking = true; failed = false
        let r = SEOCheckReport.parse(try? await Tool.run(["seo-check", "--json", "--exit-zero"], timeout: 180))
        report = r; failed = r == nil; checking = false
    }
}
