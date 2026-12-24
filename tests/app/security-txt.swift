// security.txt (SecurityTxt.swift, `deploys security-txt`) and its row in the Site checks card (SiteChecks.swift).
import Foundation

func suite_security_txt() {
    let json = #"{"sites":[{"project":"vercel:old","url":"https://old.example.com","status":200,"found":true,"contacts":["mailto:sec@example.com"],"expires":"2026-01-31T23:00:00Z","policy":null,"daysLeft":-316,"problems":["expired 316 days ago"],"notes":[]},{"project":"vercel:spa","url":"https://spa.example.com","status":200,"found":false,"contacts":[],"expires":null,"policy":null,"daysLeft":null,"problems":[],"notes":["no security.txt"]}],"problems":1,"missing":1}"#
    let r = SecurityTxtReport.parse(Data(json.utf8))
    expect("security.txt: read", "\(r?.sites.count ?? 0) \(r?.problems ?? 0) \(r?.missing ?? 0)", "2 1 1")
    expect("security.txt: no expiry reads as nil", r?.sites[1].daysLeft == nil, true)
    expect("security.txt: a broken answer is nil", SecurityTxtReport.parse(Data("[]".utf8)) == nil, true)
    expect("security.txt: the headline", r!.summary, L("1 thing to fix in a security.txt.", "1 Sache in einer security.txt zu beheben."))
    let none = SecurityTxtReport(sites: [r!.sites[1]], problems: 0, missing: 1)
    expect("security.txt: missing only", none.summary, L("Valid where there is one; 1 site has none.", "Gültig, wo es eine gibt; 1 Seite hat keine."))
    let silent = SecurityTxtReport.parse(Data(#"{"sites":[{"project":"vercel:gone","url":"https://gone.example.com","status":0,"found":false,"contacts":[],"expires":null,"policy":null,"daysLeft":null,"problems":[],"notes":[]}],"problems":0,"missing":0}"#.utf8))!
    expect("security.txt: nothing answered, no all-clear", silent.summary, L("1 site not checked (no answer).", "1 Seite nicht geprüft (keine Antwort)."))
    expect("security.txt: and it is a row", SiteCheckResult.securityTxt(silent).rows.map(\.title), ["vercel:gone"])
    let part = SecurityTxtReport(sites: [r!.sites[1], silent.sites[0]], problems: 0, missing: 1)
    expect("security.txt: one not reached is named", part.summary.hasSuffix(L("1 site not checked (no answer).", "1 Seite nicht geprüft (keine Antwort).")), true)
    let site = SiteCheckResult.securityTxt(r)
    expect("site checks: only sites with problems are rows", site.rows.map(\.title), ["vercel:old"])
    expect("site checks: a failed security.txt read names the command", SiteCheckResult.securityTxt(nil).summary.contains("deploys security-txt"), true)
}
