// Page weight (PageWeight.swift, `deploys page-weight`): reading the report, sizes, the toast.
import Foundation

func suite_page_weight() {
    let json = #"{"sites":[{"project":"vercel:shop","url":"https://shop.example.com","html":323,"js":211024,"css":2048,"total":213395,"files":{"js":4,"css":1},"commit":null,"previous":{"total":153395,"at":1,"commit":null},"first":{"total":153395,"at":1},"sincePrevious":60000,"sinceFirst":60000},{"project":"netlify:docs","url":"https://docs.example.com","html":17,"js":0,"css":0,"total":17,"files":{"js":0,"css":0},"commit":null,"previous":null,"first":null,"sincePrevious":null,"sinceFirst":null}]}"#
    let r = PageWeight.parse(Data(json.utf8))
    expect("page weight: read", "\(r?.sites.count ?? 0) \(r?.sites.first?.sincePrevious ?? 0)", "2 60000")
    expect("page weight: a broken answer is nil", PageWeight.parse(Data("[]".utf8)) == nil, true)
    expect("page weight: KB", PageWeight.size(213395), "208 KB")
    expect("page weight: MB", PageWeight.size(1_572_864), "1.5 MB")
    expect("page weight: the toast names the growth", PageWeight.line(r).contains("59 KB"), true)
    expect("page weight: no report", PageWeight.line(nil).contains("deploys page-weight"), true)
}
