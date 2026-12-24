// App tests, round 3, setup and settings. Called from tests/app/main.swift. All names are made up.

import Foundation

@MainActor func suite_r3_setup() {
    func spin(until done: () -> Bool) {
        let end = Date().addingTimeInterval(3)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // "Let Claude deploy" off with nothing connected: an older error must not keep the switch on.
    let idle = ClaudeLink()
    idle.failed = true; idle.message = "old"
    var done = false
    Task { @MainActor in await idle.applyAllowDeploy(false); done = true }
    spin { done }
    expect("r3 allow: an old error does not count for this attempt", idle.failed, false)

    // Both connected, neither can be written (no node, no CLI): the first reason stays.
    let both = ClaudeLink()
    both.desktop = .connected; both.desktopAllows = true; both.code = .connected; both.codeAllows = true
    done = false
    Task { @MainActor in await both.applyAllowDeploy(false); done = true }
    spin { done }
    expect("r3 allow: still failed", both.failed, true)
    expect("r3 allow: the Desktop reason is not overwritten", both.message, both.missing)

    // A pasted token with a line break is the token saveToken sends.
    expect("r3 token: pasted with spaces", AutofixSettings.looksLikeToken(" sk-ant-made-up\n"), true)
    expect("r3 token: something else", AutofixSettings.looksLikeToken("made-up"), false)

    // General's switches are reset and travel with an export.
    for k in ["reminderWeekdays", "perfIndicator", "perfMenuNumber"] {
        expect("r3 reset has \(k)", SettingsTab.general.defaultsKeys.contains(k), true)
        expect("r3 export has \(k)", SettingsTransfer.keys.contains(k) && SettingsTransfer.defaults[k] is Bool, true)
    }
}
