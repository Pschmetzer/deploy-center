// Deploy Center — Site checks: fourteen reads of the production sites in one card of Settings → Platforms. "Check all"
// runs `deploys dns-check`, `seo-check`, `headers-check`, `redirect-check`, `mixed-content`, `cookie-check`,
// `cache-check`, `compress-check`, `meta-check`, `tls-check`, `notfound-check`, `security-txt`, `image-check`, `sitemap-check` and `access-check` side by side (each with --exit-zero, so a problem is an answer, not a failure) and lists what needs a look, by check and by project (SiteProjects.swift); `deploys site-check` is the same in the
// terminal. Nothing is changed.

import SwiftUI

/// What one check found: its title, its headline and the rows that need a look. Pure.
struct SiteCheckResult: Equatable, Identifiable {
    struct Row: Equatable, Hashable {
        let title: String; let detail: String; let warn: Bool
        /// "platform:name" where the title is a domain; empty: the title names the project itself.
        var project: String = ""
    }
    let id: String
    let title: String
    let summary: String
    let rows: [Row]
    let failed: Bool

    static func unread(_ title: String) -> Row { Row(title: title, detail: L("no usable answer, not checked", "keine brauchbare Antwort, nicht geprüft"), warn: true) }

    /// A page the check could not read never counts as in order: the headline says how many, each gets a warning row.
    /// `found`: the report has findings too, so its headline stays in front. Pure.
    func unchecked(_ pages: [Row], found: Bool) -> SiteCheckResult {
        if pages.isEmpty { return self }
        let note = pages.count == 1 ? L("1 page not checked.", "1 Seite nicht geprüft.") : L("\(pages.count) pages not checked.", "\(pages.count) Seiten nicht geprüft.")
        return SiteCheckResult(id: id, title: title, summary: found ? "\(summary) \(note)" : note, rows: rows + pages, failed: failed)
    }

    /// A check that gave no report says why, under the command to type.
    func because(_ why: String) -> SiteCheckResult {
        failed ? SiteCheckResult(id: id, title: title, summary: Tool.failure(summary, why), rows: rows, failed: true) : self
    }

    static func dns(_ r: DNSCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "dns", title: L("DNS records", "DNS-Einträge"), summary: r?.summary ?? failedText("dns-check"),
                        rows: (r?.shown ?? []).map { Row(title: $0.host, detail: DNSCheckReport.line($0), warn: $0.state != "unknown", project: $0.projects.first ?? "") }, failed: r == nil)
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
            .unchecked((r?.sites ?? []).filter { $0.state == "down" }.map { unread("\($0.platform):\($0.name)") }, found: (r?.sites ?? []).contains { $0.grade != nil })
    }

    static func redirects(_ r: RedirectCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "redirects", title: L("Redirects", "Weiterleitungen"), summary: r?.summary ?? failedText("redirect-check"),
                        rows: (r?.domains ?? []).filter { $0.state == "problem" }
                            .map { Row(title: $0.host, detail: $0.problems.map(RedirectCheckReport.problem).joined(separator: "; "), warn: true, project: "\($0.platform):\($0.name)") },
                        failed: r == nil)
            .unchecked((r?.domains ?? []).filter { $0.state == "down" }.map {
                var row = unread($0.host); row.project = "\($0.platform):\($0.name)"; return row
            }, found: (r?.problems ?? 0) > 0)
    }

    static func mixed(_ r: MixedContentReport?) -> SiteCheckResult {
        SiteCheckResult(id: "mixed", title: L("Mixed content", "Gemischte Inhalte"), summary: r?.summary ?? failedText("mixed-content"),
                        rows: (r?.sites ?? []).filter { !$0.blocked.isEmpty || !$0.warned.isEmpty }
                            .map { Row(title: $0.project, detail: MixedContentReport.line($0), warn: !$0.blocked.isEmpty) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.blocked ?? 0) + (r?.warned ?? 0) > 0)
    }

    static func cookies(_ r: CookieCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "cookies", title: L("Cookies", "Cookies"), summary: r?.summary ?? failedText("cookie-check"),
                        rows: (r?.sites ?? []).filter { $0.weak > 0 }.map { Row(title: $0.project, detail: CookieCheckReport.line($0), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.weak ?? 0) > 0)
    }

    static func cache(_ r: CacheCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "cache", title: L("Caching", "Caching"), summary: r?.summary ?? failedText("cache-check"),
                        rows: (r?.sites ?? []).filter { $0.problems > 0 }.map { Row(title: $0.project, detail: CacheCheckReport.line($0), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    static func compression(_ r: CompressCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "compression", title: L("Compression", "Komprimierung"), summary: r?.summary ?? failedText("compress-check"),
                        rows: (r?.sites ?? []).filter { $0.problems > 0 }.map { Row(title: $0.project, detail: CompressCheckReport.line($0), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    static func meta(_ r: MetaCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "meta", title: L("Head tags", "Head-Tags"), summary: r?.summary ?? failedText("meta-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }
                            .map { Row(title: $0.project, detail: $0.problems.map(MetaCheckReport.problem).joined(separator: "; "), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    static func tls(_ r: TLSCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "tls", title: "TLS", summary: r?.summary ?? failedText("tls-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: TLSCheckReport.line($0), warn: true) },
                        failed: r == nil)
            // A site that answers only over TLS 1.0 is a finding, not an unread one.
            .unchecked((r?.sites ?? []).filter { !$0.reached && $0.problems.isEmpty }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    static func notFound(_ r: NotFoundCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "notfound", title: L("Missing pages", "Fehlende Seiten"), summary: r?.summary ?? failedText("notfound-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: NotFoundCheckReport.line($0), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { $0.state == "unreached" }.map { unread($0.project) }
                + (r?.sites ?? []).filter { $0.state == "other" }.map {
                    Row(title: $0.project, detail: L("answers \($0.status), not a 404", "antwortet \($0.status), kein 404"), warn: true)
                }, found: (r?.problems ?? 0) > 0)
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
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    static func sitemap(_ r: SitemapCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "sitemap", title: "Sitemap", summary: r?.summary ?? failedText("sitemap-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: $0.problems.joined(separator: "; "), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { $0.state == "unreached" }.map { unread($0.project) }, found: (r?.problems ?? 0) + (r?.without ?? 0) > 0)
    }

    static func a11y(_ r: A11yCheckReport?) -> SiteCheckResult {
        SiteCheckResult(id: "a11y", title: L("Accessibility", "Barrierefreiheit"), summary: r?.summary ?? failedText("access-check"),
                        rows: (r?.sites ?? []).filter { !$0.problems.isEmpty }.map { Row(title: $0.project, detail: $0.problems.joined(separator: "; "), warn: true) },
                        failed: r == nil)
            .unchecked((r?.sites ?? []).filter { !$0.reached }.map { unread($0.project) }, found: (r?.problems ?? 0) > 0)
    }

    /// The line over the results: a check that did not run is not "nothing to look at".
    static func headline(_ results: [SiteCheckResult]) -> String {
        let n = results.reduce(0) { $0 + $1.rows.count }, f = results.filter(\.failed).count
        let things = L("\(n) things to look at", "\(n) Dinge zum Ansehen")
        return f == 0 ? things + "." : things + L(", \(plural(f, "check", "checks")) did not run.", ", \(plural(f, "Check", "Checks")) nicht gelaufen.")
    }

    static func failedText(_ cmd: String) -> String {
        L("Could not check. In the terminal: deploys \(cmd)", "Ließ sich nicht prüfen. Im Terminal: deploys \(cmd)")
    }
}

/// One round of all site checks; lives outside the card, so it survives a change of tab.
@MainActor final class SiteChecksRun: ObservableObject {
    static let shared = SiteChecksRun()
    /// The finished checks, in the order of `jobs`.
    @Published private(set) var results: [SiteCheckResult] = []
    @Published private(set) var checking = false

    static let jobs: [(args: String, timeout: Double, make: (Data?) -> SiteCheckResult)] = [
        ("dns-check", 120, { .dns(DNSCheckReport.parse($0)) }),
        ("seo-check", 180, { .seo(SEOCheckReport.parse($0)) }),
        ("headers-check", 180, { .headers(HeadersCheckReport.parse($0)) }),
        ("redirect-check", 240, { .redirects(RedirectCheckReport.parse($0)) }),
        ("mixed-content", 180, { .mixed(MixedContentReport.parse($0)) }),
        ("cookie-check", 180, { .cookies(CookieCheckReport.parse($0)) }),
        ("cache-check", 240, { .cache(CacheCheckReport.parse($0)) }),
        ("compress-check", 240, { .compression(CompressCheckReport.parse($0)) }),
        ("meta-check", 180, { .meta(MetaCheckReport.parse($0)) }),
        ("tls-check", 180, { .tls(TLSCheckReport.parse($0)) }),
        ("notfound-check", 120, { .notFound(NotFoundCheckReport.parse($0)) }),
        ("security-txt", 120, { .securityTxt(SecurityTxtReport.parse($0)) }),
        ("image-check", 240, { .images(ImageCheckReport.parse($0)) }),
        ("sitemap-check", 240, { .sitemap(SitemapCheckReport.parse($0)) }),
        ("access-check", 180, { .a11y(A11yCheckReport.parse($0)) }),
    ]

    func checkAll() async {
        guard !checking else { return }
        checking = true; results = []
        var done: [Int: SiteCheckResult] = [:]
        await withTaskGroup(of: (Int, Data?, String).self) { group in
            for (i, job) in Self.jobs.enumerated() {
                let args = [job.args, "--json", "--exit-zero"], timeout = job.timeout
                group.addTask { let a = await Tool.answer(args, timeout: timeout); return (i, a.data, a.why) }
            }
            for await (i, data, why) in group {
                done[i] = Self.jobs[i].make(data).because(why)
                results = done.keys.sorted().compactMap { done[$0] }
            }
        }
        checking = false
    }
}

struct SiteChecksCard: View {
    @ObservedObject private var run = SiteChecksRun.shared
    private var results: [SiteCheckResult] { run.results }
    private var checking: Bool { run.checking }

    var body: some View {
        Section(L("Site checks", "Seiten-Checks")) {
            HStack {
                Text(results.isEmpty
                     ? L("DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS, missing pages, security.txt, images, sitemaps and accessibility of the production sites, in one go.",
                         "DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Caching, Komprimierung, Head-Tags, TLS, fehlende Seiten, security.txt, Bilder, Sitemaps und Barrierefreiheit der Produktionsseiten, in einem Rutsch.")
                     : SiteCheckResult.headline(results))
                    .font(.callout).foregroundStyle(results.isEmpty ? .secondary : .primary)
                Spacer()
                if checking {
                    Text(L("\(results.count) of \(SiteChecksRun.jobs.count)", "\(results.count) von \(SiteChecksRun.jobs.count)")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                }
                Button(L("Check all", "Alle prüfen")) { Task { await run.checkAll() } }.disabled(checking)
            }
            if !results.isEmpty, !checking { SiteProjectsView(projects: SiteProject.group(results)) }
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
}
