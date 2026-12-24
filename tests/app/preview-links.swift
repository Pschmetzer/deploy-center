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
    MainActor.assumeIsolated {
        expect("preview links: in the palette", PaletteCommands.all(Store()).map(\.id).contains("action.previewLinks"), true)
    }
}
