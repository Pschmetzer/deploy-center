// Broken links (LinkCheck.swift, `deploys link-check`): reading the report, the toast, the Markdown.
import Foundation

func suite_link_check() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://shop.example.com","reached":true,"found":7,"checked":7,"broken":[{"url":"https://shop.example.com/gone","status":"404","from":"home page"}],"skipped":[]}],"broken":1}"#
    let r = LinkCheck.parse(Data(json.utf8))
    expect("link check: read", "\(r?.broken ?? 0) \(r?.sites.first?.checked ?? 0)", "1 7")
    expect("link check: a broken answer is nil", LinkCheck.parse(Data("[]".utf8)) == nil, true)
    expect("link check: the toast", LinkCheck.line(r), L("1 broken of 7 links – copied", "1 von 7 Links kaputt – kopiert"))
    expect("link check: a Markdown row", LinkCheck.markdown(r!).contains("| vercel:shop | https://shop.example.com/gone | 404 |"), true)
}
