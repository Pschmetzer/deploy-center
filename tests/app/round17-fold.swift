// App tests: round 17 (app), idea 7: the header's tools fold into "More". Called from tests/app/main.swift.

import AppKit

@MainActor func suite_round17_fold() {
    expect("header menu: nothing waits, no number", HeaderFold.windowsTitle(waiting: 0), L("Windows", "Fenster"))
    expect("header menu: what waits is counted", HeaderFold.windowsTitle(waiting: 3), L("Windows", "Fenster") + " (3)")
    expect("header menu: the list with its number", HeaderFold.listTitle(2), L("Your list: 2", "Deine Liste: 2"))
    expect("header menu: sign-ins missing", HeaderFold.loginsTitle(1), L("Logins: 1 missing", "Anmeldungen: 1 fehlen"))
    expect("17-7 changed only title", HeaderFold.changedOnlyTitle, L("Changed only", "Nur mit Änderungen"))
    expect("17-7 more help names an active filter", HeaderFold.moreHelp(onlyChanged: true).hasSuffix(L("\"Changed only\" is on.", "„Nur mit Änderungen“ ist an.")), true)
    expect("17-7 more help without a filter", HeaderFold.moreHelp(onlyChanged: false).contains("\n"), false)
}
