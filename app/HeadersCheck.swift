// Deploy Center — Security headers (`deploys headers-check`, lib/x-headers-check.sh): HSTS, CSP, nosniff, frame
// protection, Referrer- and Permissions-Policy of each production site, graded A to F. In Settings → Platforms.

import SwiftUI

struct HeadersCheckReport: Decodable, Equatable {
    struct Site: Decodable, Equatable {
        let platform: String
        let name: String
        let url: String
        let grade: String?
        let missing: [String]
        let state: String
    }
    let sites: [Site]
    let weak: Int

    /// What `deploys headers-check --json` prints; nil for anything else. Pure.
    static func parse(_ data: Data?) -> HeadersCheckReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(HeadersCheckReport.self, from: data)
    }

    /// The headline after a check. Pure.
    var summary: String {
        if sites.isEmpty { return L("No production address to check.", "Keine Produktionsadresse zu prüfen.") }
        let graded = sites.compactMap(\.grade)
        let a = graded.filter { $0 == "A" }.count
        if weak == 0 { return L("\(a) of \(graded.count) sites send all six security headers.", "\(a) von \(graded.count) Seiten senden alle sechs Sicherheits-Header.") }
        return L("\(weak) sites have neither HSTS nor frame protection.", "\(weak) Seiten haben weder HSTS noch Schutz vor Einbettung.")
    }

    /// The missing headers in plain words. Pure.
    static func missing(_ s: Site) -> String {
        s.missing.map { m -> String in
            switch m {
            case "hsts": return "HSTS"
            case "csp": return "CSP"
            case "nosniff": return "nosniff"
            case "frames": return L("frame protection", "Einbettungsschutz")
            case "referrer": return "Referrer-Policy"
            case "permissions": return "Permissions-Policy"
            default: return m
            }
        }.joined(separator: ", ")
    }
}

struct HeadersCheckCard: View {
    @State private var report: HeadersCheckReport?
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        Section(L("Security headers", "Sicherheits-Header")) {
            HStack {
                Text(report?.summary ?? L("HSTS, CSP, nosniff, frame protection and more on each production site, graded A to F.",
                                          "HSTS, CSP, nosniff, Einbettungsschutz und mehr auf jeder Produktionsseite, benotet von A bis F."))
                    .font(.callout).foregroundStyle(report == nil ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                Button(L("Check", "Prüfen")) { Task { await check() } }.disabled(checking)
            }
            if failed {
                Text(L("Could not check the sites. In the terminal: deploys headers-check", "Die Seiten ließen sich nicht prüfen. Im Terminal: deploys headers-check"))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            ForEach((report?.sites ?? []).filter { $0.grade != nil && $0.grade != "A" }, id: \.url) { s in
                HStack(alignment: .firstTextBaseline) {
                    Text(s.grade ?? "–").font(.callout.monospaced().bold())
                        .foregroundStyle(s.state == "weak" ? Color.warningText : Color.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask("\(s.platform):\(s.name)")).font(.callout)
                        Text(L("Missing: ", "Fehlt: ") + HeadersCheckReport.missing(s)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func check() async {
        checking = true; failed = false
        let r = HeadersCheckReport.parse(try? await Tool.run(["headers-check", "--json", "--exit-zero"], timeout: 180))
        report = r; failed = r == nil; checking = false
    }
}
