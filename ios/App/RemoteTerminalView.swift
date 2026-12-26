// Deploy Center for iPhone — a plain terminal for the class shell of the remote channel (docs/REMOTE.md): one command, one answer,
// the history of the last commands. Face ID is asked for each command (RemoteOutbox.send); off on the Mac unless switched on there.
import SwiftUI

struct RemoteTerminalView: View {
    @ObservedObject private var box = RemoteOutbox.shared
    @AppStorage("remoteShellHistory") private var historyRaw = ""
    @State private var command = ""
    private var history: [String] { historyRaw.split(separator: "\n").map(String.init) }
    private var runs: [RemoteEntry] { box.log.entries.filter { $0.verb == "shell.run" } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if runs.isEmpty { Text(L("Commands run on your Mac as you, with a time limit of 60 seconds. This needs the free-commands switch on the Mac.",
                                             "Befehle laufen auf deinem Mac als du, mit 60 Sekunden Zeitlimit. Das braucht am Mac den Schalter für freie Befehle.")).font(.callout).foregroundStyle(.secondary) }
                    ForEach(runs.reversed()) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("$ " + e.title).font(.system(.footnote, design: .monospaced).bold())
                            Text(RemoteRow.label(e, silent: false)).font(.caption).foregroundStyle(e.stateName == "rejected" || e.stateName == "failed" ? .red : .secondary)
                            if let o = e.output, !o.isEmpty { Text(o).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            // Opens at the newest command and stays there as answers come.
            .defaultScrollAnchor(.bottom)
            if let p = box.problem { Text(p).font(.caption).foregroundStyle(Color.errorText).padding(.horizontal) }
            Divider()
            HStack {
                TextField("$", text: $command, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(1...4)
                Menu { ForEach(history, id: \.self) { h in Button(h) { command = h } } } label: { Image(systemName: "clock.arrow.circlepath") }.disabled(history.isEmpty)
                    .accessibilityLabel(L("Earlier commands", "Frühere Befehle"))
                Button { run() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }.disabled(!RemoteCommand.shapeOK("command", command))
                    .accessibilityLabel(L("Run on the Mac", "Auf dem Mac ausführen"))
            }.padding()
        }
        .navigationTitle(L("Terminal", "Terminal"))
        .toolbar { if !runs.isEmpty || !history.isEmpty { Button(L("Delete history", "Verlauf löschen"), role: .destructive) { box.clearLog() } } }
        .task { box.refresh(); box.watch() }
    }

    private func run() {
        let c = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RemoteCommand.shapeOK("command", c) else { return }
        // Kept and shown masked: a command can carry a password. One that cannot be masked is not kept.
        let kept = LogMask.mask(c.replacingOccurrences(of: "\n", with: " "))
        if let kept { historyRaw = ([kept] + history.filter { $0 != kept }).prefix(30).joined(separator: "\n") }
        command = ""
        Task {
            if await box.send("shell.run", ["command": c], title: String((kept ?? "…").prefix(120))) == nil { command = TypedText.restored(c, now: command) }
        }
    }
}
