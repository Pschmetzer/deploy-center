// Accessibility (AccessCheck.swift, `deploys access-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_a11y_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://shop.example.com","reached":true,"scan":{"links":4},"problems":["1 link without text (e.g. /cart)","the viewport blocks zooming"],"notes":["2 <h1> headings"]},{"project":"vercel:docs","url":"https://docs.example.com","reached":true,"scan":null,"problems":[],"notes":[]}],"problems":2}"#
    let r = A11yCheckReport.parse(Data(json.utf8))
    expect("a11y: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.sites[0].notes.count ?? 0)", "2 2 1")
    expect("a11y: a broken answer is nil", A11yCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("a11y: the headline", r?.summary ?? "nil", L("2 accessibility problems.", "2 Barrierefreiheits-Probleme."))
    let fine = A11yCheckReport(sites: [r!.sites[1]], problems: 0)
    expect("a11y: in order", fine.summary, L("Links, buttons and form fields have names, and zooming works.", "Links, Buttons und Formularfelder haben Namen, und Zoomen geht."))
    let site = SiteCheckResult.a11y(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["vercel:shop"])
    expect("site checks: the problems joined", site.rows.first?.detail ?? "nil", "1 link without text (e.g. /cart); the viewport blocks zooming")
    expect("site checks: a failed a11y read names the command", SiteCheckResult.a11y(nil).summary.contains("deploys access-check"), true)
}
