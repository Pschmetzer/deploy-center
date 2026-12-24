// Compression (CompressCheck.swift, `deploys compress-check`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_compress_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://example.com","reached":true,"files":[{"url":"https://example.com/","encoding":"br","bytes":5000,"problems":[],"notes":[]},{"url":"https://example.com/app.js","encoding":"","bytes":48000,"problems":["48000 bytes sent uncompressed"],"notes":[]}],"problems":1},{"project":"render:api","url":"https://api.example.net","reached":false,"files":[],"problems":0}],"problems":1}"#
    let r = CompressCheckReport.parse(Data(json.utf8))
    expect("compression: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0)", "2 1")
    expect("compression: a broken answer is nil", CompressCheckReport.parse(Data("[]".utf8)) == nil, true)
    expect("compression: the headline", r!.summary, L("1 file is sent uncompressed.", "1 Datei wird unkomprimiert gesendet."))
    expect("compression: the line", CompressCheckReport.line(r!.sites[0]), "/app.js (46 KB)")
    let site = SiteCheckResult.compression(r)
    expect("site checks: a site with a problem and one not read are rows", site.rows.map(\.title), ["vercel:shop", "render:api"])
    expect("site checks: a failed compression read names the command", SiteCheckResult.compression(nil).summary.contains("deploys compress-check"), true)
}
