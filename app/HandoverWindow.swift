// Deploy Center — "Handover …" (command palette): the text of `deploys handover` in a window, to read and copy.
// Reads only.

import AppKit

@MainActor enum HandoverWindow {
    static func show(_ store: Store) async {
        let text: String
        do {
            let data = try await Tool.run(["handover"], timeout: 120)
            text = Demo.scrub(String(decoding: data, as: UTF8.self), items: store.allItems)
        } catch {
            store.show(Store.Toast(text: L("The handover could not be read: ", "Die Übergabe ließ sich nicht lesen: ") + error.localizedDescription, ok: false))
            return
        }
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
        if let view = scroll.documentView as? NSTextView {
            view.string = text
            view.isEditable = false
            view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        }
        let a = NSAlert()
        a.messageText = L("Handover", "Übergabe")
        a.accessoryView = scroll
        a.addButton(withTitle: L("Copy", "Kopieren"))
        a.addButton(withTitle: L("Close", "Schließen"))
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { Pasteboard.copy(text) }
    }
}
