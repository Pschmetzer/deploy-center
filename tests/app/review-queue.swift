// Review queue (ReviewQueue.swift, `deploys review-queue`): reading the list, the Markdown, the toast.
import Foundation

func suite_review_queue() {
    let json = #"[{"repo":"acme/shop","number":"42","title":"New cart","author":"ana","draft":false,"updatedAt":"2026-12-10T10:00:00Z","url":"https://github.com/acme/shop/pull/42","previews":[{"project":"shop","platform":"vercel","url":"https://shop-feat-cart.example.dev"}]},{"repo":"me/blog","number":"7","title":"A draft post","author":null,"draft":true,"updatedAt":null,"url":null,"previews":[]}]"#
    let q = ReviewQueue.parse(Data(json.utf8))
    expect("review queue: two read", q.map(\.number), ["42", "7"])
    expect("review queue: anything else is none", ReviewQueue.parse(Data("[{}]".utf8)).isEmpty, true)
    expect("review queue: the Markdown", ReviewQueue.markdown(q),
           "- [acme/shop#42](https://github.com/acme/shop/pull/42) New cart — @ana\n  - shop: https://shop-feat-cart.example.dev\n- [me/blog#7]() A draft post (draft)\n  - no preview yet")
    expect("review queue: toast", ReviewQueue.toast(2), L("2 pull requests with their previews copied", "2 Pull Requests mit Vorschauen kopiert"))
    expect("review queue: an error is not an empty queue", ReviewQueue.toast(0, unread: "gh did not answer"),
           L("Review queue not read: gh did not answer", "Review-Liste nicht gelesen: gh did not answer"))
    expect("review queue: what was read is copied, the rest named", ReviewQueue.toast(1, unread: "acme/web"),
           L("1 pull request with its previews copied, but not everything was read: acme/web", "1 Pull Request mit Vorschauen kopiert, aber nicht alles gelesen: acme/web"))
    MainActor.assumeIsolated {
        expect("review queue: in the palette", PaletteCommands.all(Store()).map(\.id).contains("action.reviewQueue"), true)
    }
}
