// Row hints: the Live text (RowHints.swift).
import Foundation

func suite_row_hints() {
    expect("row: live without time", RowHints.liveText(since: nil), "Live")
    expect("row: live with time", RowHints.liveText(since: Date()).hasPrefix(L("Live since ", "Live seit ")), true)
    // A build the database blocks: "Needs you" instead of "Fix with Claude" (NeedsYou, lib/x-error-kind.sh database-state).
    let p3009 = "Running prisma migrate deploy\nError: P3009\nmigrate found failed migrations in the target database"
    expect("needs you: P3009 line", NeedsYou.line(in: p3009), "Error: P3009")
    expect("needs you: unreachable database", NeedsYou.line(in: "Error: P1001: Can't reach database server at db.example.test:5432") != nil, true)
    expect("needs you: connection refused on 5432", NeedsYou.line(in: "connect ECONNREFUSED 127.0.0.1:5432") != nil, true)
    expect("needs you: a type error is for code", NeedsYou.line(in: "Type error: x is not assignable\nexited with code 1"), nil as String?)
    expect("needs you: Prisma generate is for code", NeedsYou.line(in: "@prisma/client did not initialize yet"), nil as String?)
    expect("needs you: from a failed row", NeedsYou.line(state: .failed(p3009), autofix: nil), "Error: P3009")
    expect("needs you: not for a live row", NeedsYou.line(state: .done(nil), autofix: nil), nil as String?)
    expect("needs you: from the script's refusal", NeedsYou.line(state: .idle, autofix: .unsupported(reason: "needs a person (database): Error: P3018")), "Error: P3018")
    expect("needs you: other refusals stay", NeedsYou.line(state: .idle, autofix: .unsupported(reason: "a GitLab repo")), nil as String?)
    expect("needs you: chip text", AgentChips.text(.unsupported(reason: "needs a person (database): P3009")), L("Needs you", "Braucht dich"))
    expect("needs you: GitLab chip text kept", AgentChips.text(.unsupported(reason: "a GitLab repo")), L("Autofix: GitHub repos only", "Autofix: nur GitHub-Repos"))
    expect("needs you: hint names the fix", NeedsYou.hint("Error: P3009").contains("prisma migrate resolve"), true)
}
