// Fixes from the list "Mac app A-L" (17.12.2026), batch 9: links in Claude's answers.
import Foundation

func suite_ideen_al9() {
    expect("al9: the domain stands behind a link", String(ClaudeAI.rendered("see [docs](https://example.com/x) now").characters), "see docs (example.com) now")
    expect("al9: no repeat when the text names it", String(ClaudeAI.rendered("[example.com/x](https://example.com/x)").characters), "example.com/x")
    let odd = ClaudeAI.rendered("[run](file:///etc/passwd)")
    expect("al9: a file link is text only", odd.runs.contains { $0.link != nil }, false)
    expect("al9: plain text is unchanged", String(ClaudeAI.rendered("a **bold** `x`").characters), "a bold x")
}
