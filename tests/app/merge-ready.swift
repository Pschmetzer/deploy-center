// "ready to merge" on an open pull request (Model.swift).
import Foundation

func suite_merge_ready() {
    func ready(_ fields: String) -> Bool? {
        let json = #"{"number":1,"title":"t","updatedAt":"2026-12-01T10:00:00Z","url":"https://github.com/acme/shop/pull/1","# + fields + "}"
        return (try? JSONDecoder().decode(Details.OpenPR.self, from: Data(json.utf8)))?.mergeReady
    }
    expect("merge ready: green and approved", ready(#""draft":false,"ci":"passed","approved":true"#) == true, true)
    expect("merge ready: not a draft", ready(#""draft":true,"ci":"passed","approved":true"#) == false, true)
    expect("merge ready: not while checks run", ready(#""draft":false,"ci":"running","approved":true"#) == false, true)
    expect("merge ready: not without an approval", ready(#""draft":false,"ci":"passed""#) == false, true)
}
