// Deploy Center — Two questions before a deploy or a rollback: one for several critical projects at once,
// and the reason ("why") with a few ready-made answers.

import AppKit

enum CriticalRunCheck {
    /// Set by tests to answer the question without a dialog; nil in the app.
    @MainActor static var testAnswer: (([String]) -> Bool)?

    /// The number of projects, or "DEPLOY".
    nonisolated static func matches(_ typed: String, count: Int) -> Bool {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return t == "\(count)" || t.caseInsensitiveCompare("DEPLOY") == .orderedSame
    }

    /// One critical project: its name, as before. Several: one dialog with the list for the whole run.
    /// `names` are as shown (masked in the demo). False on Cancel.
    @MainActor static func confirm(_ names: [String]) -> Bool {
        if let answer = testAnswer { return answer(names) }   // tests only: a modal dialog would block them
        guard names.count > 1 else { return names.allSatisfy { NameCheck.confirm($0) } }
        let n = names.count
        let a = NSAlert()
        a.messageText = L("Put \(n) critical projects live?", "\(n) kritische Projekte live schalten?")
        let list = names.prefix(20).joined(separator: "\n")
            + (n > 20 ? "\n" + L("and \(n - 20) more", "und \(n - 20) weitere") : "")
        a.informativeText = list + "\n\n" + L("Type \(n) or DEPLOY to go on.", "Zum Fortfahren \(n) oder DEPLOY tippen.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.setAccessibilityLabel(L("Number of projects or DEPLOY", "Anzahl der Projekte oder DEPLOY"))
        a.accessoryView = field
        a.addButton(withTitle: Wording.goLive)
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.window.initialFirstResponder = field
        let gate = AlertGate(button: a.buttons.first) { matches(field.stringValue, count: n) }
        let token = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification, object: field, queue: .main) { _ in
            MainActor.assumeIsolated { gate.changed() }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn && matches(field.stringValue, count: n)
    }
}

/// "Why?" for a rollback and for a deploy inside a closed window: required, with ready-made answers; it goes into the journal.
enum ReasonPrompt {
    static var templates: [String] {
        [L("Hotfix", "Hotfix"), L("Customer is waiting", "Kunde wartet"), L("The live site is broken", "Die Live-Seite ist kaputt")]
    }

    /// The reason without spaces around it; nil while there is none.
    nonisolated static func cleaned(_ typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    @MainActor static func rollback(_ name: String) -> String? {
        ask(title: L("Why roll back \(name)?", "Warum \(name) zurückrollen?"),
            text: L("The reason goes into the journal.", "Der Grund kommt ins Journal."),
            button: L("Roll back", "Zurückrollen"))
    }

    @MainActor static func force(_ closedBecause: String) -> String? {
        ask(title: L("Deploy window closed", "Deploy-Fenster geschlossen"),
            text: (closedBecause.isEmpty ? "" : closedBecause + "\n\n")
                + L("To deploy anyway, give a reason. It goes into the journal.", "Um trotzdem zu deployen, einen Grund angeben. Er kommt ins Journal."),
            button: L("Deploy anyway", "Trotzdem deployen"))
    }

    /// Asks until there is a reason or the person cancels.
    @MainActor private static func ask(title: String, text: String, button: String) -> String? {
        var empty = false
        while true {
            let a = NSAlert()
            a.messageText = title
            a.informativeText = (empty ? L("A reason is needed. ", "Ein Grund ist nötig. ") : "") + text
            let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
            box.addItems(withObjectValues: templates)
            box.setAccessibilityLabel(L("Reason", "Grund"))
            a.accessoryView = box
            a.addButton(withTitle: button)
            a.addButton(withTitle: L("Cancel", "Abbrechen"))
            a.window.initialFirstResponder = box
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return nil }
            if let why = cleaned(box.stringValue) { return why }
            empty = true
        }
    }
}
