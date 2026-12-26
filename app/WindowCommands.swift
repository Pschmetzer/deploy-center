// Deploy Center — The main window's commands: the actions it offers the menus (⌘1, ⌘F …), the deploy
// confirmation text and the View menu entries. The window itself is in MainWindow.swift.

import SwiftUI
import AppKit

/// Commands of the main window, in the View menu: they show ⌘1, ⌘2 … and ⌘F where people look for them.
struct WindowActions {
    /// One per tab in the header, with its digit (see `ProviderTab.shortcuts`).
    struct TabCommand { let title: String; let digit: Int; let run: () -> Void }
    var tabs: [TabCommand]
    var search: () -> Void
    /// The Deploy menu: what otherwise hides under "More" in the footer. Nil = not possible now.
    var history: (() -> Void)? = nil
    var costs: (() -> Void)? = nil
    var messages: (() -> Void)? = nil
    /// Settings > Claude at the Codex bug scan (CodexScan.swift).
    var codex: (() -> Void)? = nil
    var selectChanged: (() -> Void)? = nil
    var clearSelection: (() -> Void)? = nil
    var reload: (() -> Void)? = nil
    var speak: (() -> Void)? = nil
    /// ⌘K: the command palette in this window.
    var palette: () -> Void = {}
    /// ⌘/: the list of keyboard shortcuts.
    var shortcuts: () -> Void = {}
}

/// What "Put this live now?" says, the same from the footer, a row and the palette.
enum DeployConfirm {
    /// The branch's newest commit, wherever the repo lives.
    static var newest: String { L("The newest commit of the branch goes live.", "Der neueste Stand des Branches geht live.") }

    /// Many projects, a red risk or the person's own marks (`Store.confirmMarks`): Return must not be the way to go
    /// live, Cancel is the default then.
    static func careful(_ items: [Item], marks: String) -> Bool {
        items.count > 3 || items.contains { $0.risk?.isRed == true } || !marks.isEmpty
    }

    /// Name, what waits, the platform when two can carry the same name, and a mark when it is risky.
    static func line(_ i: Item, platform: Bool) -> String {
        Demo.mask(i.name)
            + (platform ? " (\(i.platform.rawValue))" : "")
            + ((i.pendingCommits ?? 0) > 0 ? " – " + Row.waitingText(i) : "")
            + (i.hasNewCommits && i.risk?.isRed == true ? "  ⚠︎ " + L("risky", "riskant") : "")
    }

    /// At most 12 lines, so the dialog does not grow past the screen.
    static func message(_ items: [Item], platforms: Bool) -> String {
        items.prefix(12).map { line($0, platform: platforms) }.joined(separator: "\n")
            + (items.count > 12 ? "\n" + L("and \(items.count - 12) more", "und \(items.count - 12) weitere") : "")
            + "\n\n" + newest
    }

    /// The newest commit message of up to 5 projects with changes waiting, first line only, so the
    /// person sees what goes live. Not in demo mode: a message could carry a real name.
    static func headNote(_ items: [Item]) -> String {
        guard !Demo.on else { return "" }
        let lines: [String] = items.filter { $0.hasNewCommits }.compactMap { i in
            guard let m = i.headMsg?.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init), !m.isEmpty else { return nil }
            return "• " + i.name + ": " + (m.count > 80 ? String(m.prefix(79)) + "…" : m)
        }
        guard !lines.isEmpty else { return "" }
        let more = lines.count > 5 ? "\n" + L("and \(lines.count - 5) more", "und \(lines.count - 5) weitere") : ""
        return "\n\n" + L("Newest commit:", "Neuester Commit:") + "\n" + lines.prefix(5).joined(separator: "\n") + more
    }

    /// Why the risky ones are risky: the red reasons of up to 5 projects. Not in demo mode: a reason names files.
    static func riskNote(_ items: [Item]) -> String {
        guard !Demo.on else { return "" }
        let lines: [String] = items.compactMap { i in
            guard i.hasNewCommits, let r = i.risk, r.isRed else { return nil }
            return "⚠︎ " + i.name + ": " + r.reasons.filter { $0.level == "red" }.prefix(3).map { r.text($0) }.joined(separator: "; ")
        }
        guard !lines.isEmpty else { return "" }
        let more = lines.count > 5 ? "\n" + L("and \(lines.count - 5) more", "und \(lines.count - 5) weitere") : ""
        return "\n\n" + lines.prefix(5).joined(separator: "\n") + more
    }

    /// What a question in an alert says besides its list, as the sheet does: the red reasons, and that now is a time
    /// marked as risky (a hint, never a stop). `live` is what goes live: previews alone say neither.
    static func warnings(_ live: [Item], riskyTimes: String = UserDefaults.standard.string(forKey: RiskyTimes.key) ?? "",
                         at: Date = Date(), local: TimeZone = .current) -> String {
        guard !live.isEmpty else { return "" }
        return riskNote(live) + (RiskyTimes.hint(riskyTimes, at: at, local: local).map { "\n\n" + $0 } ?? "")
    }

    /// A Markdown list of what waits to go live, for a chat or a ticket: one line per project, names masked in demo mode.
    static func waitingList(_ items: [Item]) -> String {
        let rows = items.filter { $0.hasNewCommits }
        guard !rows.isEmpty else { return "" }
        return rows.map { "- " + Demo.mask($0.name) + ($0.pendingCommits ?? 0 > 0 ? " – " + Row.waitingText($0) : "") }.joined(separator: "\n")
    }

    /// Two small warnings: a project deployed less than 5 minutes ago, and a waiting project whose newest commit is over 30 days old.
    static func freshnessNote(_ items: [Item], now: Date = Date()) -> String {
        let recent = items.filter { ($0.lastAt.map { now.timeIntervalSince($0) } ?? .infinity) < 300 }.map { Demo.mask($0.name) }
        let old = items.filter { $0.hasNewCommits && ($0.headAt.map { now.timeIntervalSince($0) } ?? 0) > 30 * 86400 }.map { Demo.mask($0.name) }
        var out = ""
        if !recent.isEmpty { out += "\n\n" + L("Deployed less than 5 minutes ago: ", "Vor weniger als 5 Minuten deployt: ") + recent.joined(separator: ", ") }
        if !old.isEmpty { out += "\n\n" + L("Newest commit is over 30 days old: ", "Neuester Commit ist über 30 Tage alt: ") + old.joined(separator: ", ") }
        return out
    }

    /// The ticked ones already on their newest commit: building them costs and changes nothing.
    static func unchangedNote(_ items: [Item]) -> String {
        let same = items.filter { !$0.hasNewCommits && $0.headSha != nil }.map { Demo.mask($0.name) }
        guard !same.isEmpty else { return "" }
        return "\n\n" + L("Already up to date, builds anyway: ", "Schon aktuell, baut trotzdem: ") + same.joined(separator: ", ")
    }
}
struct WindowActionsKey: FocusedValueKey { typealias Value = WindowActions }
extension FocusedValues {
    var windowActions: WindowActions? {
        get { self[WindowActionsKey.self] }
        set { self[WindowActionsKey.self] = newValue }
    }
}

struct WindowCommands: Commands {
    @FocusedValue(\.windowActions) private var actions
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            // Built from the enabled providers; with only one there is no tab and no command.
            ForEach(actions?.tabs ?? [], id: \.digit) { t in
                Button(t.title, action: t.run).keyboardShortcut(KeyEquivalent(Character(String(t.digit))))
            }
            Button(L("Search", "Suchen")) { actions?.search() }.keyboardShortcut("f").disabled(actions == nil)
            Button(L("Command Palette …", "Befehlspalette …")) { actions?.palette() }.keyboardShortcut("k").disabled(actions == nil)
            Button(L("Keyboard Shortcuts …", "Tastenkürzel …")) { actions?.shortcuts() }.keyboardShortcut("/").disabled(actions == nil)
            Divider()
        }
        CommandMenu(L("Deploy", "Deploy")) {
            Button(L("Deploy history …", "Deploy-Verlauf …")) { actions?.history?() }
                .keyboardShortcut("y").disabled(actions?.history == nil)
            Button(L("Costs …", "Kosten …")) { actions?.costs?() }.disabled(actions?.costs == nil)
            Button(L("Latest messages …", "Letzte Meldungen …")) { actions?.messages?() }.disabled(actions?.messages == nil)
            Button(L("Check with Codex …", "Mit Codex prüfen …")) { actions?.codex?() }.disabled(actions?.codex == nil)
            Button(L("Your list …", "Deine Liste …")) { openWindow(id: "todo") }
            Button(L("Info Center …", "Info-Center …")) { openWindow(id: "info") }
            Divider()
            // ⌘A and ⌘R stay with the window (⌘A selects text in the search field); here without a key.
            Button(L("Tick all changed", "Alle mit Änderungen anhaken")) { actions?.selectChanged?() }.disabled(actions?.selectChanged == nil)
            // ⇧⌘A: every tick off (IDEEN-21 10); only unticks, nothing starts.
            Button(L("Clear the selection", "Auswahl leeren")) { actions?.clearSelection?() }
                .keyboardShortcut("a", modifiers: [.command, .shift]).disabled(actions?.clearSelection == nil)
            Divider()
            Button(L("Reload", "Neu laden")) { actions?.reload?() }.disabled(actions?.reload == nil)
            Button(L("Read the summary aloud", "Zusammenfassung vorlesen")) { actions?.speak?() }
                .keyboardShortcut("u", modifiers: [.command, .shift]).disabled(actions?.speak == nil)
            // Commands are not redrawn when a run ends or a pause starts, so these stay enabled and say why.
            Group {
                Divider()
                Button(L("Repeat the last deploy run …", "Letzten Deploy-Lauf wiederholen …")) {
                    Task { @MainActor in if let s = RunMemory.store { s.repeatLastRun() } else { NSSound.beep() } }
                }
                Button(L("Pause updating for an hour", "Aktualisierung eine Stunde pausieren")) {
                    Task { @MainActor in if let s = RunMemory.store { s.pauseUpdating(untilTomorrow: false) } else { NSSound.beep() } }
                }
                Button(L("Pause updating until tomorrow", "Aktualisierung bis morgen pausieren")) {
                    Task { @MainActor in if let s = RunMemory.store { s.pauseUpdating(untilTomorrow: true) } else { NSSound.beep() } }
                }
                Button(L("Resume updating", "Aktualisierung fortsetzen")) {
                    Task { @MainActor in if let s = RunMemory.store { s.resumeUpdating() } else { NSSound.beep() } }
                }
            }
        }
    }
}
