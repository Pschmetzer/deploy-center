// App tests: round 17 (app), idea 7: the header's tools fold into "More". Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_fold() {
    expect("17-7 changed only title", HeaderFold.changedOnlyTitle(3), L("Changed only (3)", "Nur mit Änderungen (3)"))
    expect("17-7 more help names an active filter", HeaderFold.moreHelp(onlyChanged: true).hasSuffix(L("\"Changed only\" is on.", "„Nur mit Änderungen“ ist an.")), true)
    expect("17-7 more help without a filter", HeaderFold.moreHelp(onlyChanged: false).contains("\n"), false)
}
