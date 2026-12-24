// Preview links (PreviewLinks.swift, `deploys preview-links`): reading the list, the Markdown, the toast.
import Foundation

func suite_preview_links() {
    let json = #"[{"project":"shop","platform":"vercel","pr":"42","branch":"feat-cart","url":"https://shop-feat-cart.example.dev","phase":"ready","at":5},{"project":"docs","platform":"cloudflare","pr":null,"branch":"next","url":"https://next.docs.example.dev","phase":"building","at":4}]"#
    let l = PreviewLinks.parse(Data(json.utf8))
    expect("preview links: two read", l.map(\.project), ["shop", "docs"])
    expect("preview links: anything else is none", PreviewLinks.parse(Data("{}".utf8)).isEmpty, true)
    expect("preview links: no answer is none", PreviewLinks.parse(nil).isEmpty, true)
    expect("preview links: the Markdown", PreviewLinks.markdown(l),
           "- **shop** (vercel): https://shop-feat-cart.example.dev — PR #42\n- **docs** (cloudflare): https://next.docs.example.dev — `next` (building)")
    expect("preview links: toast for none", PreviewLinks.toast(0), L("No ready preview to copy", "Keine fertige Vorschau zum Kopieren"))
    expect("preview links: toast for two", PreviewLinks.toast(2), L("2 preview links copied", "2 Vorschau-Links kopiert"))
    expect("preview links: a failure names its reason", PreviewLinks.failureToast("No answer after 120 seconds"),
           L("Could not read the previews: No answer after 120 seconds", "Die Vorschauen ließen sich nicht lesen: No answer after 120 seconds"))
    expect("preview links: a changed clipboard is said", PreviewLinks.changedToast(2).contains("2"), true)
    expect("previews list: a search needs every word", PreviewsList.filter(l, query: "shop cart").map(\.project), ["shop"])
    expect("previews list: a pull request number is found", PreviewsList.filter(l, query: "#42").map(\.project), ["shop"])
    expect("previews list: no search keeps all", PreviewsList.filter(l, query: " ").count, 2)
    expect("previews list: newest first", PreviewsList.sorted(l).map(\.project), ["shop", "docs"])
    expect("previews list: empty for none", PreviewsList.emptyText(total: 0, query: ""), L("No previews found.", "Keine Vorschauen gefunden."))
    expect("previews list: empty for a search", PreviewsList.emptyText(total: 2, query: "zz").contains("zz"), true)
    MainActor.assumeIsolated {
        expect("preview links: in the palette", PaletteCommands.all(Store()).map(\.id).contains("action.previewLinks"), true)
    }
}
