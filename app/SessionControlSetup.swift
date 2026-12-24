// Deploy Center — how to switch session control on, where a session list stays empty (SessionControl, SessionsHub).

import SwiftUI

/// Three steps with the commands to copy, instead of one sentence that only names the option.
struct SessionControlSetup: View {
    /// Nil where the view around it reloads by itself.
    var reload: (@MainActor () async -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("1. Plugin not installed yet? Paste these two lines into Claude Code, one after the other:",
                   "1. Plugin noch nicht installiert? Diese zwei Zeilen nacheinander in Claude Code einfügen:"))
            HStack(alignment: .top) {
                Text(ClaudeConfig.pluginCommands.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
                Spacer()
                CopyButton(title: L("Copy commands", "Befehle kopieren")) { ClaudeConfig.pluginCommands.joined(separator: "\n") }
            }
            Text(L("2. In Claude Code: /plugin → Installed → deploy-center → Configure options → turn on “Session control from Deploy Center” (session_control).",
                   "2. In Claude Code: /plugin → Installed → deploy-center → Configure options → „Session control from Deploy Center“ (session_control) einschalten."))
            Text(reload == nil ? L("3. Restart the running sessions.", "3. Die laufenden Sitzungen neu starten.")
                               : L("3. Restart the running sessions, then press Reload.", "3. Die laufenden Sitzungen neu starten, dann „Neu laden“."))
            if let reload { Button(L("Reload", "Neu laden")) { Task { await reload() } } }
        }
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
