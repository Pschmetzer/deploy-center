// Deploy Center — Touch ID (or the Mac's password) before the risky actions, opt-in in
// Settings → Deploy & guard: deploying several projects at once, a rollback by hand, and allowing
// auto-deploy. Automatic steps (the rollback after a failed check) never wait for it.

import Foundation
import LocalAuthentication
import AppKit

enum OwnerCheck {
    static let key = "ownerCheck"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
    /// On top of the switch: every live deploy asks, not only several at once or a critical project, so a slip of
    /// the hand (or whoever reaches the unlocked Mac) puts nothing live alone.
    static let everyLiveKey = "ownerCheckEveryLive"
    static var everyLive: Bool { on && UserDefaults.standard.bool(forKey: everyLiveKey) }
    /// Whether this Mac can ask at all (Touch ID or a password; any Mac with a login can).
    static var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    /// True when the switch is off, or the person confirmed. `reason` completes "Deploy Center wants to …".
    /// `always`: asks even when the switch is off (steps that let Claude ask less).
    @MainActor static func confirm(_ reason: String, always: Bool = false) async -> Bool {
        guard on || always else { return true }
        let ctx = LAContext()
        ctx.localizedCancelTitle = L("Cancel", "Abbrechen")
        // Fail closed: the person switched this on, so a check that cannot run does not wave the action through.
        var probe: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &probe) else {
            Log.write("owner check: cannot run (\(probe?.code ?? 0)), the action is not done")
            notify(L("The owner check could not run, so nothing was done. Set a login password for this Mac, or switch the check off in Settings.",
                     "Die Eigentümerprüfung konnte nicht laufen, darum wurde nichts getan. Lege ein Anmeldepasswort für diesen Mac fest oder schalte die Prüfung in den Einstellungen aus."))
            return false
        }
        do { return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
        catch {
            let code = (error as? LAError)?.code
            // Cancelling is an answer; a technical failure is said.
            if !silent(code) { notify(L("The owner check failed, so nothing was done: ", "Die Eigentümerprüfung ist fehlgeschlagen, darum wurde nichts getan: ") + error.localizedDescription) }
            return false
        }
    }

    /// The person said no (Cancel, or the system closed the prompt): no message.
    nonisolated static func silent(_ code: LAError.Code?) -> Bool {
        guard let code else { return false }
        return [.userCancel, .appCancel, .systemCancel].contains(code)
    }

    @MainActor private static func notify(_ text: String) {
        let a = NSAlert()
        a.messageText = L("Owner check", "Eigentümerprüfung"); a.informativeText = text
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// When several projects go live at once, or one marked critical, it asks; one other project alone only with `every`.
    nonisolated static func needed(projects: Int, critical: Bool = false, every: Bool = false) -> Bool {
        projects > 1 || critical || (every && projects > 0)
    }

    /// Before live deploys, however they were started: true when nothing needs asking, or the person confirmed.
    @MainActor static func confirmLive(_ count: Int, critical: Bool) async -> Bool {
        guard needed(projects: count, critical: critical, every: everyLive) else { return true }
        return await confirm(L("put \(plural(count, "project", "projects")) live", "\(plural(count, "Projekt", "Projekte")) live schalten"))
    }
}

/// Keeps an alert's first button off until its condition holds (a typed name, a ticked box).
@MainActor final class AlertGate: NSObject {
    private weak var button: NSButton?
    private let ok: () -> Bool
    init(button: NSButton?, ok: @escaping () -> Bool) {
        self.button = button; self.ok = ok
        super.init()
        button?.isEnabled = ok()
    }
    @objc func changed() { button?.isEnabled = ok() }
    /// Checks again on every keystroke in the field. The observer goes with the gate; keep the gate
    /// alive while the alert runs (`withExtendedLifetime`).
    func watch(_ field: NSTextField) {
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: NSControl.textDidChangeNotification, object: field)
    }
}

/// A question with the safe answer as the default (Return): the action is the second button.
@MainActor enum SafeAlert {
    /// True when the person picked the action.
    static func confirm(_ title: String, _ text: String, action: String, cancel: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: cancel)
        a.addButton(withTitle: action)
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn
    }
    static func confirm(_ title: String, _ text: String, action: String) -> Bool {
        confirm(title, text, action: action, cancel: L("Cancel", "Abbrechen"))
    }
}

/// Projects marked critical (row menu) go live only after their name is typed (FEA-030).
/// An NSAlert of its own, so every way to a live deploy (row, palette, details, Dock, footer)
/// passes the same check without a view to present it.
/// The reason for a deploy inside a closed deploy window, where no window of the app can ask.
enum ForceReason {
    @MainActor static func confirm(_ closedBecause: String) -> String? {
        let a = NSAlert()
        a.messageText = L("Deploy window closed", "Deploy-Fenster geschlossen")
        a.informativeText = (closedBecause.isEmpty ? "" : closedBecause + "\n\n")
            + L("To deploy anyway, give a reason. It goes into the journal.", "Um trotzdem zu deployen, einen Grund angeben. Er kommt ins Journal.")
        // A combo box: the last reasons are one pick away, and a new one can still be typed.
        let field = NSComboBox(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.addItems(withObjectValues: recent)
        field.completes = true
        field.setAccessibilityLabel(L("Reason", "Grund"))
        a.accessoryView = field
        a.addButton(withTitle: L("Deploy anyway", "Trotzdem deployen"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        a.window.initialFirstResponder = field
        let text = { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
        let gate = AlertGate(button: a.buttons.first) { !text().isEmpty }
        gate.watch(field)
        NSApp.activate(ignoringOtherApps: true)
        let answer = a.runModal()
        withExtendedLifetime(gate) {}
        guard answer == .alertFirstButtonReturn, !text().isEmpty else { return nil }
        remember(text())
        return text()
    }

    private static let recentKey = "forceReasonsRecent"
    /// The last five reasons, newest first.
    static var recent: [String] { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
    static func remember(_ reason: String, in d: UserDefaults = .standard) {
        let list = [reason] + (d.stringArray(forKey: recentKey) ?? []).filter { $0 != reason }
        d.set(Array(list.prefix(5)), forKey: recentKey)
    }
}

/// The target of a link button in an alert.
@MainActor private final class LinkTarget: NSObject {
    let url: URL
    init(_ url: URL) { self.url = url }
    @objc func open() { SafeLink.open(url) }
}

enum NameCheck {
    /// Whether what was typed is the name as shown (masked in the demo), case and spaces aside.
    nonisolated static func matches(_ typed: String, _ name: String) -> Bool {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    /// True once the name was typed; false on Cancel. Asks again with a hint on a wrong name.
    @MainActor static func confirm(_ name: String) -> Bool {
        var wrong = false
        while true {
            let a = NSAlert()
            a.messageText = L("Type the name to go live", "Zum Live-Schalten den Namen tippen")
            a.informativeText = (wrong ? L("That was not the name. ", "Das war nicht der Name. ") : "")
                + L("\(name) is marked critical. Type its name to put it live.",
                    "\(name) ist als kritisch markiert. Zum Live-Schalten den Namen tippen.")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.placeholderString = name
            field.setAccessibilityLabel(L("Project name", "Projektname"))
            a.accessoryView = field
            a.addButton(withTitle: Wording.goLive)
            a.addButton(withTitle: L("Cancel", "Abbrechen"))
            a.window.initialFirstResponder = field
            // "Deploy" stays grey until the typed text is the name: no round trip through "That was not the name".
            let gate = AlertGate(button: a.buttons.first) { matches(field.stringValue, name) }
            gate.watch(field)
            NSApp.activate(ignoringOtherApps: true)
            let answer = a.runModal()
            withExtendedLifetime(gate) {}
            guard answer == .alertFirstButtonReturn else { return false }
            if matches(field.stringValue, name) { return true }
            wrong = true
        }
    }
}

/// Which of several ticked projects go first (IDEEN-NACHTRAG 18): the ones that bring migrations, so the backend with
/// the new tables is live before the web that needs them. Stable: the rest keeps its order. It only orders the queue;
/// every question and every click stays as it was.
enum MigrationOrder {
    nonisolated static func first(_ items: [Item]) -> [Item] {
        let m = items.filter { MigrationCheck.needed($0, sha: nil) }
        return m + items.filter { !MigrationCheck.needed($0, sha: nil) }
    }
}

/// What waits brings database migrations (`deploys risk`): going live asks for a tick that they
/// were looked at (FEA-036). On by default; Settings → Deploy turns it off.
enum MigrationCheck {
    static let key = "migrationCheck"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Whether this live deploy brings migrations: only new commits do; a redeploy of a given
    /// commit (a rollback, say) brings nothing new.
    nonisolated static func needed(_ i: Item, sha: String?) -> Bool {
        sha == nil && i.hasNewCommits && (i.risk?.reasons.contains { $0.kind == "migrations" } ?? false)
    }

    /// True once the box was ticked; false on Cancel. Asks again with a hint when Deploy is
    /// clicked without the tick.
    @MainActor static func confirm(_ items: [Item]) -> Bool {
        let names = items.map { Demo.mask($0.name) }.joined(separator: ", ")
        let all = items.compactMap { i -> String? in
            guard let r = i.risk, let m = r.reasons.first(where: { $0.kind == "migrations" }) else { return nil }
            return r.text(m)
        }
        let files = all.prefix(3).joined(separator: "\n")
            + (all.count > 3 ? "\n" + L("… and \(all.count - 3) more", "… und \(all.count - 3) weitere") : "")
        let compares = items.compactMap { i in i.compareURL.map { (name: Demo.mask(i.name), url: $0) } }
        // One project: a button of the alert. Several: a link for each, under the box.
        let compare = compares.count == 1 ? compares.first?.url : nil
        var unticked = false
        while true {
            let a = NSAlert()
            a.messageText = L("Database migrations are about to go live", "Datenbank-Migrationen gehen gleich live")
            a.informativeText = (unticked ? L("Tick the box first. ", "Erst das Häkchen setzen. ") : "")
                + L("\(names) brings migrations. Make sure they are safe for the data that is live now.",
                    "\(names) bringt Migrationen mit. Prüfe, ob sie für die Daten sicher sind, die jetzt live sind.")
                + (files.isEmpty ? "" : "\n\n" + Demo.scrub(files, items: items))
            let box = NSButton(checkboxWithTitle: L("I checked the migrations", "Ich habe die Migrationen geprüft"), target: nil, action: nil)
            box.setAccessibilityLabel(L("I checked the migrations", "Ich habe die Migrationen geprüft"))
            let links: [(button: NSButton, target: LinkTarget)] = (compares.count > 1 ? compares : []).map { c in
                let open = LinkTarget(c.url)
                let b = NSButton(title: L("View changes: \(c.name)", "Änderungen ansehen: \(c.name)"), target: open, action: #selector(LinkTarget.open))
                b.bezelStyle = .inline
                return (button: b, target: open)
            }
            if links.isEmpty { a.accessoryView = box } else {
                let stack = NSStackView(views: [box] + links.map(\.button))
                stack.orientation = .vertical; stack.alignment = .leading
                stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
                a.accessoryView = stack
            }
            a.addButton(withTitle: Wording.goLive)
            a.addButton(withTitle: L("Cancel", "Abbrechen"))
            if compare != nil { a.addButton(withTitle: L("View changes", "Änderungen ansehen")) }
            // "Deploy" stays grey until the box is ticked.
            let gate = AlertGate(button: a.buttons.first) { box.state == .on }
            box.target = gate; box.action = #selector(AlertGate.changed)
            NSApp.activate(ignoringOtherApps: true)
            let answer = a.runModal()
            withExtendedLifetime((gate, links)) {}
            if answer == .alertThirdButtonReturn, let u = compare { SafeLink.open(u); continue }
            guard answer == .alertFirstButtonReturn else { return false }
            if box.state == .on { return true }
            unticked = true
        }
    }
}
