// Deploy Center — Preview links (`deploys preview-links`, lib/x-preview-links.sh): the newest ready preview address of
// every project in one Markdown list on the clipboard, from the command palette (⌘K, "Copy preview links"). Reads
// only; the app runs `deploys preview-links --json` and never starts a preview.

import AppKit

struct PreviewLink: Decodable, Equatable {
    let project: String
    let platform: String
    let pr: String?
    let branch: String?
    let url: String
    let phase: String?
    /// When the host made it (seconds since 1970); newer scripts only.
    var at: Double? = nil
}

enum PreviewLinks {
    /// The list `deploys preview-links --json` prints; empty for anything else. Pure.
    static func parse(_ data: Data?) -> [PreviewLink] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([PreviewLink].self, from: data)) ?? []
    }

    /// The Markdown list the CLI prints with --markdown, without its heading. Pure.
    static func markdown(_ links: [PreviewLink]) -> String {
        links.map { l in
            var s = "- **\(l.project)** (\(l.platform)): \(l.url)"
            if let pr = l.pr { s += " — PR #\(pr)" } else if let b = l.branch { s += " — `\(b)`" }
            if let p = l.phase, p != "ready" { s += " (\(p))" }
            return s
        }.joined(separator: "\n")
    }

    /// The toast after copying. Pure.
    static func toast(_ n: Int) -> String {
        switch n {
        case 0: return L("No ready preview to copy", "Keine fertige Vorschau zum Kopieren")
        case 1: return L("1 preview link copied", "1 Vorschau-Link kopiert")
        default: return L("\(n) preview links copied", "\(n) Vorschau-Links kopiert")
        }
    }

    /// The toast when the clipboard changed meanwhile: the list waits behind a button. Pure.
    static func changedToast(_ n: Int) -> String {
        L("\(n) preview links found – the clipboard changed meanwhile", "\(n) Vorschau-Links gefunden – die Zwischenablage hat sich inzwischen geändert")
    }

    /// The toast when the read failed: the reason, not "no preview". Pure.
    static func failureToast(_ reason: String) -> String {
        L("Could not read the previews: \(reason)", "Die Vorschauen ließen sich nicht lesen: \(reason)")
    }

    /// Asks every host, copies the list and says how many. Off the main thread while the hosts answer.
    /// Says at once that it is looking (the hosts can take up to two minutes) and names a failure or a timeout as one.
    @MainActor static func copy(_ store: Store) async {
        store.show(Store.Toast(text: L("Looking for previews …", "Suche Vorschauen …"), ok: true, urgent: true))
        let before = NSPasteboard.general.changeCount
        let data: Data
        do { data = try await Tool.run(["preview-links", "--json"], timeout: 120) } catch {
            let reason = (error as? ToolError)?.message ?? error.localizedDescription
            store.show(Store.Toast(text: failureToast(reason), ok: false))
            return
        }
        let links = parse(data)
        guard !links.isEmpty else { store.show(Store.Toast(text: toast(0), ok: false)); return }
        let text = markdown(links)
        if NSPasteboard.general.changeCount != before {
            // Something else was copied while the hosts answered: ask, never overwrite silently.
            store.show(Store.Toast(text: changedToast(links.count), ok: true, undoLabel: L("Copy", "Kopieren"), undo: { Pasteboard.copy(text) }))
            return
        }
        Pasteboard.copy(text)
        store.show(Store.Toast(text: toast(links.count), ok: true))
    }
}
