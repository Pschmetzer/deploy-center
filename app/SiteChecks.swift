// Deploy Center — Site checks: fourteen reads of the production sites in one card of Settings → Platforms. "Check all"
// runs `deploys dns-check`, `seo-check`, `headers-check`, `redirect-check`, `mixed-content`, `cookie-check`,
// `cache-check`, `compress-check`, `meta-check`, `tls-check`, `notfound-check`, `security-txt`, `image-check`, `sitemap-check` and `access-check` side by side (each with --exit-zero, so a problem is an answer, not a failure) and lists what needs a look; `deploys site-check` is the same in the
// terminal. Nothing is changed.

import SwiftUI

/// What one check found: its title, its headline and the rows that need a look. Pure.
struct SiteCheckResult: Equatable, Identifiable {
    struct Row: Equatable, Hashable { let title: String; let detail: String; let warn: Bool }
    let id: String
    let title: String
    let summary: String
    let rows: [Row]
    let failed: Bool

    static func dns(_ r: DNSCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "dns", title: L("DNS records", "DNS-Einträge"), summary: r?.summary ?? failedText("dns-check"),
                        rows: (r?.shown ?? []).map { Row(title: $0.host, detail: DNSCheckReport.line($0), warn: $0.state != "unknown") }, failed: r == nil)
    }

    static func seo(_ r: SEOCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "seo", title: L("Search engines", "Suchmaschinen"), summary: r?.summary ?? failedText("seo-check"),
                        rows: (r?.sites ?? []).filter { $0.state == "hidden" || $0.state == "down" }
                            .map { Row(title: "\($0.platform):\($0.name)", detail: $0.state == "down" ? SEOCheckReport.unchecked($0) : SEOCheckReport.reason($0), warn: true) },
                        failed: r == nil)
    }

    static func headers(_ r: HeadersCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "headers", title: L("Security headers", "Sicherheits-Header"), summary: r?.summary ?? failedText("headers-check"),
                        rows: (r?.sites ?? []).filter { $0.grade != nil && $0.grade != "A" }
                            .map { Row(title: "\($0.grade ?? "–")  \($0.platform):\($0.name)", detail: L("Missing: ", "Fehlt: ") + HeadersCheckReport.missing($0), warn: $0.state == "weak") },
                        failed: r == nil)
    }

    static func redirects(_ r: RedirectCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "redirects", title: L("Redirects", "Weiterleitungen"), summary: r?.summary ?? failedText("redirect-check"),
                        rows: (r?.domains ?? []).filter { $0.state == "problem" }
                            .map { Row(title: $0.host, detail: $0.problems.map(RedirectCheckReport.problem).joined(separator: "; "), warn: true) },
                        failed: r == nil)
    }

    static func mixed(_ r: MixedContentReport?) -> SiteCheckResult {
        SiteCheckResult(id: "mixed", title: L("Mixed content", "Gemischte Inhalte"), summary: r?.summary ?? failedText("mixed-content"),
                        rows: (r?.sites ?? []).filter { !$0.blocked.isEmpty || !$0.warned.isEmpty }
                            .map { Row(title: $0.project, detail: MixedContentReport.line($0), warn: !$0.blocked.isEmpty) },
                        failed: r == nil)
    }

    static func cookies(_ r: CookieCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "cookies", title: L("Cookies", "Cookies"), summary: r?.summary ?? failedText("cookie-check"),
                        rows: (r?.sites ?? []).filter { $0.weak > 0 }.map { Row(title: $0.project, detail: CookieCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func cache(_ r: CacheCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "cache", title: L("Caching", "Caching"), summary: r?.summary ?? failedText("cache-check"),
                        rows: (r?.sites ?? []).filter { $0.problems > 0 }.map { Row(title: $0.project, detail: CacheCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func compression(_ r: CompressCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "compression", title: L("Compression", "Komprimierung"), summary: r?.summary ?? failedText("compress-check"),
                        rows: (r?.sites ?? []).filter { $0.problems > 0 }.map { Row(title: $0.project, detail: CompressCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func meta(_ r: MetaCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "meta", title: L("Head tags", "Head-Tags"), summary: r?.summary ?? failedText("meta-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }
                            .map { Row(title: $0.project, detail: $0.problems.map(MetaCheckReport.problem).joined(separator: "; "), warn: true) },
                        failed: r == nil)
    }

    static func tls(_ r: TLSCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "tls", title: "TLS", summary: r?.summary ?? failedText("tls-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: TLSCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func notFound(_ r: NotFoundCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "notfound", title: L("Missing pages", "Fehlende Seiten"), summary: r?.summary ?? failedText("notfound-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: NotFoundCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func securityTxt(_ r: SecurityTxtReport?) -> SiteCheckResult {
        SiteCheckResult(id: "securitytxt", title: "security.txt", summary: r?.summary ?? failedText("security-txt"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty || $0.status == 0 }
                            .map { Row(title: $0.project, detail: $0.status == 0 ? L("not checked: no answer", "nicht geprüft: keine Antwort") : $0.problems.joined(separator: "; "), warn: true) },
                        failed: r == nil)
    }

    static func images(_ r: ImageCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "images", title: L("Images", "Bilder"), summary: r?.summary ?? failedText("image-check"),
                        rows: (r?.sites ?? []).filter { $0.problems > 0 }.map { Row(title: $0.project, detail: ImageCheckReport.line($0), warn: true) },
                        failed: r == nil)
    }

    static func sitemap(_ r: SitemapCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "sitemap", title: "Sitemap", summary: r?.summary ?? failedText("sitemap-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: $0.problems.joined(separator: "; "), warn: true) },
                        failed: r == nil)
    }

    static func a11y(_ r: A11yCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "a11y", title: L("Accessibility", "Barrierefreiheit"), summary: r?.summary ?? failedText("access-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: $0.problems.joined(separator: "; "), warn: true) },
                        failed: r == nil)
    }

    static func failedText(_ cmd: String) -> String {
        L("Could not check. In the terminal: deploys \(cmd)", "Ließ sich nicht prüfen. Im Terminal: deploys \(cmd)")
    }
}

struct SiteChecksCard: View {
    @State private var results: [SiteCheckResult] = []
    @State private var checking = false

    var body: some View {
        Section(L("Site checks", "Seiten-Checks")) {
            HStack {
                Text(results.isEmpty
                     ? L("DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS, missing pages, security.txt, images, sitemaps and accessibility of the production sites, in one go.",
                         "DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Caching, Komprimierung, Head-Tags, TLS, fehlende Seiten, security.txt, Bilder, Sitemaps und Barrierefreiheit der Produktionsseiten, in einem Rutsch.")
                     : L("\(results.reduce(0) { $0 + $1.rows.count }) things to look at.", "\(results.reduce(0) { $0 + $1.rows.count }) Dinge zum Ansehen."))
                    .font(.callout).foregroundStyle(results.isEmpty ? .secondary : .primary)
                Spacer()
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Check all", "Alle prüfen")) { Task { await checkAll() } }.disabled(checking)
            }
            ForEach(results) { r in
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.title).font(.caption).foregroundStyle(.secondary)
                    Text(r.summary).font(.callout).foregroundStyle(r.failed ? Color.warningText : Color.primary)
                    ForEach(r.rows, id: \.self) { row in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Demo.mask(row.title)).font(.caption)
                            Text(row.detail).font(.caption2).foregroundStyle(row.warn ? Color.warningText : Color.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func checkAll() async {
        checking = true
        async let dns = Tool.run(["dns-check", "--json", "--exit-zero"], timeout: 120)
        async let seo = Tool.run(["seo-check", "--json", "--exit-zero"], timeout: 180)
        async let headers = Tool.run(["headers-check", "--json", "--exit-zero"], timeout: 180)
        async let redirects = Tool.run(["redirect-check", "--json", "--exit-zero"], timeout: 240)
        async let mixed = Tool.run(["mixed-content", "--json", "--exit-zero"], timeout: 180)
        async let cookies = Tool.run(["cookie-check", "--json", "--exit-zero"], timeout: 180)
        async let cache = Tool.run(["cache-check", "--json", "--exit-zero"], timeout: 240)
        async let compression = Tool.run(["compress-check", "--json", "--exit-zero"], timeout: 240)
        async let meta = Tool.run(["meta-check", "--json", "--exit-zero"], timeout: 180)
        async let tls = Tool.run(["tls-check", "--json", "--exit-zero"], timeout: 180)
        async let notFound = Tool.run(["notfound-check", "--json", "--exit-zero"], timeout: 120)
        async let securityTxt = Tool.run(["security-txt", "--json", "--exit-zero"], timeout: 120)
        async let images = Tool.run(["image-check", "--json", "--exit-zero"], timeout: 240)
        async let sitemap = Tool.run(["sitemap-check", "--json", "--exit-zero"], timeout: 240)
        async let a11y = Tool.run(["access-check", "--json", "--exit-zero"], timeout: 180)
        results = [
            .dns(DNSCheckReport.parse(try? await dns)),
            .seo(SEOCheckReport.parse(try? await seo)),
            .headers(HeadersCheckReport.parse(try? await headers)),
            .redirects(RedirectCheckReport.parse(try? await redirects)),
            .mixed(MixedContentReport.parse(try? await mixed)),
            .cookies(CookieCheckReport.parse(try? await cookies)),
            .cache(CacheCheckReport.parse(try? await cache)),
            .compression(CompressCheckReport.parse(try? await compression)),
            .meta(MetaCheckReport.parse(try? await meta)),
            .tls(TLSCheckReport.parse(try? await tls)),
            .notFound(NotFoundCheckReport.parse(try? await notFound)),
            .securityTxt(SecurityTxtReport.parse(try? await securityTxt)),
            .images(ImageCheckReport.parse(try? await images)),
            .sitemap(SitemapCheckReport.parse(try? await sitemap)),
            .a11y(A11yCheckReport.parse(try? await a11y)),
        ]
        checking = false
    }
}
