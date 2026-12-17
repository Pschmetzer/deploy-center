// Images (ImageCheck.swift, `deploys image-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_image_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"images":[{"src":"/big.png","url":"https://example.com/big.png","alt":"missing","sized":false,"status":200,"bytes":900000,"type":"image/png","problems":["no alt attribute","878 KB"],"notes":["no width and height"]},{"src":"/gone.png","url":"https://example.com/gone.png","alt":"text","sized":true,"status":404,"bytes":0,"type":"text/html","problems":["does not load (404)"],"notes":[]}],"problems":3,"notes":1},{"project":"netlify:docs","url":"https://docs.example.com","reached":true,"images":[],"problems":0,"notes":0}],"problems":3,"images":2}"#
    let r = ImageCheckReport.parse(Data(json.utf8))
    expect("images: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.images ?? 0)", "2 3 2")
    expect("images: a broken answer is nil", ImageCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("images: the headline", r!.summary, L("3 image problems.", "3 Bild-Probleme."))
    expect("images: the line", ImageCheckReport.line(r!.sites[0]), L("1 without alt text, 1 broken, 1 over 500 KB", "1 ohne Alt-Text, 1 kaputt, 1 über 500 KB"))
    let site = SiteCheckResult.images(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["vercel:shop"])
    expect("site checks: a failed image read names the command", SiteCheckResult.images(nil).summary.contains("deploys image-check"), true)
}
