// Round r9a: roadmap leftovers. All names are made up; nothing real is called.

import Foundation

@MainActor func suite_r9a() {
    r9aTimeChoices()
    r9aErrorHelp()
}

private func r9aErrorHelp() {
    func anchor(_ message: String) -> String { ErrorHelp.url(for: message, german: false)?.fragment ?? "" }
    expect("help: a missing module", anchor("Error: Cannot find module 'left-pad'"), "module-not-found")
    expect("help: a full disk", anchor("ENOSPC: no space left on device"), "enospc-no-space-left-on-device")
    expect("help: a refused login", anchor("-> HTTP 403 Forbidden"), "http-401--403")
    expect("help: the Render key keeps its own section", anchor("HTTP 401 (the Render key is wrong or expired)"),
           "---http-401-the-render-key-is-wrong-or-expired-deploys-render-set-key")
}

private func r9aTimeChoices() {
    expect("time choices: half hours of a day", TimeChoices.list(end: false, current: nil).count, 48)
    expect("time choices: an end may be 24:00", TimeChoices.list(end: true, current: nil).last ?? "", "24:00")
    expect("time choices: a time of the file stays", Array(TimeChoices.list(end: false, current: "00:15").prefix(3)), ["00:00", "00:15", "00:30"])
}
