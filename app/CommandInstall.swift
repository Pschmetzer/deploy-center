import SwiftUI

/// "Install the deploys command": a link in a folder of the PATH to the script inside the app. The cask has no `binary`
/// line, because the formula `deploys` links the same name. A `deploys` that is already there is never replaced.
enum CommandInstall {
    static let systemDirs = ["/opt/homebrew/bin", "/usr/local/bin"]
    static let pathLine = #"export PATH="$HOME/.local/bin:$PATH""#

    enum State: Equatable {
        /// A `deploys` that runs this app's script; `inPath` false: its folder is not searched by Terminal.
        case installed(String, inPath: Bool)
        /// Something else named `deploys` (the Homebrew formula, a checkout, a link whose target is gone).
        case taken(String)
        /// The app runs from a disk image or a translocated copy: the link would break.
        case temporary
        /// Nothing there; the link would be made at this path.
        case free(String, inPath: Bool)
    }

    /// `path`: the folders Terminal searches. The first of `systemDirs` in it that can be written to, else ~/.local/bin.
    static func state(script: String, path: [String], home: String, systemDirs: [String] = systemDirs) -> State {
        let fm = FileManager.default
        let local = home + "/.local/bin"
        var seen = Set<String>()
        for dir in (path + systemDirs + [local]) where !dir.isEmpty && seen.insert(dir).inserted {
            let file = dir + "/deploys"
            // attributesOfItem does not follow a link, so a dangling one counts as there.
            guard (try? fm.attributesOfItem(atPath: file)) != nil else { continue }
            let target = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
            guard target == URL(fileURLWithPath: script).resolvingSymlinksInPath().path else { return .taken(file) }
            return .installed(file, inPath: path.contains(dir))
        }
        if script.contains("/AppTranslocation/") || script.hasPrefix("/Volumes/") { return .temporary }
        let system = systemDirs.first { path.contains($0) && fm.isWritableFile(atPath: $0) }
        let dir = system ?? local
        return .free(dir + "/deploys", inPath: path.contains(dir))
    }

    /// Makes the link of a `.free` state. `createSymbolicLink` fails when anything is at `link`, so nothing is overwritten.
    static func link(_ link: String, to script: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (link as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: script)
    }

    /// The state on this Mac. Starts the login shell (a few seconds at most): not for the main thread.
    static func current(script: String) -> State {
        // Without an answer from the shell: what /etc/paths gives every Terminal.
        let path = Tool.loginShellPath().path ?? "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return state(script: script, path: path.split(separator: ":").map(String.init), home: NSHomeDirectory())
    }
}

struct CommandInstallRow: View {
    @State private var state: CommandInstall.State?
    @State private var failed = ""

    var body: some View {
        Group {
            Button(L("Install the deploys command", "Befehl deploys installieren")) { install() }
                .disabled(!canInstall || Demo.on)
            Text(note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if needsPathLine {
                CopyButton(title: L("Copy the PATH line", "PATH-Zeile kopieren")) { CommandInstall.pathLine }
            }
            if !failed.isEmpty { Text(failed).font(.caption).foregroundStyle(.red) }
        }
        .task { await refresh() }
    }

    private var canInstall: Bool { if case .free = state { return true }; return false }

    private var needsPathLine: Bool {
        if case .installed(_, inPath: false) = state { return true }
        return false
    }

    private var note: String {
        switch state {
        case nil: return L("Looking for the command…", "Suche den Befehl…")
        case .installed(let at, inPath: true):
            return L("Installed: \(at). Open a new Terminal window and type deploys.", "Installiert: \(at). Öffne ein neues Terminal-Fenster und tippe deploys.")
        case .installed(let at, inPath: false):
            return L("Installed: \(at). Terminal does not search this folder yet: add this line to ~/.zshrc, then open a new window: \(CommandInstall.pathLine)",
                     "Installiert: \(at). Terminal durchsucht diesen Ordner noch nicht: Trag diese Zeile in ~/.zshrc ein und öffne ein neues Fenster: \(CommandInstall.pathLine)")
        case .taken(let at):
            return L("There is already another deploys: \(at). It is not replaced. To use the app's one, remove it first (Homebrew: brew uninstall deploys).",
                     "Es gibt schon ein anderes deploys: \(at). Es wird nicht ersetzt. Für das der App entferne es zuerst (Homebrew: brew uninstall deploys).")
        case .temporary:
            return L("Move Deploy Center into the Applications folder and open it again, then install the command.",
                     "Verschiebe Deploy Center in den Programme-Ordner, öffne es neu und installiere dann den Befehl.")
        case .free(let at, _):
            return L("Creates the link \(at) to the script inside the app, for Terminal.", "Legt für das Terminal den Link \(at) auf das Skript in der App an.")
        }
    }

    private func refresh() async {
        let script = Tool.path
        state = await Task.detached { CommandInstall.current(script: script) }.value
    }

    private func install() {
        guard case .free(let at, let inPath) = state else { return }
        do {
            try CommandInstall.link(at, to: Tool.path)
            failed = ""
            state = .installed(at, inPath: inPath)
        } catch {
            failed = error.localizedDescription
            Task { await refresh() }
        }
    }
}
