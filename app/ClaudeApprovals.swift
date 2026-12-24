// Deploy Center — Settings → Claude → "What Claude may do without asking": the switches of Claude Code's own
// ~/.claude/settings.json that decide how often a session stops and waits for a click. Only the person changes them:
// every step that makes Claude ask less wants Touch ID or the Mac's password, whatever the owner check in Settings says,
// and there is no command, link or MCP tool for it, so a session cannot loosen its own rules here.

import SwiftUI

/// The three settings this page knows, read from and written into settings.json. Pure; every other key stays.
enum ClaudeApprovals {
    static let pluginID = "deploy-center@deploy-center"
    enum Problem: Error, Equatable { case unexpected(String), badRule }

    /// `permissions.defaultMode`, from asking most to asking least.
    static let modes = ["default", "acceptEdits", "auto", "bypassPermissions"]

    struct State: Equatable {
        var gate = true            // the plugin asks before a deploy (on unless switched off)
        var mode = "default"
        var allow: [String] = []
    }

    static func read(_ data: Data?) throws -> State {
        let root = try ClaudeConfig.parse(data)
        let perms = try object(root, "permissions")
        let options = try object(object(object(root, "pluginConfigs"), pluginID), "options")
        if let a = perms["allow"], !(a is [String]) { throw Problem.unexpected("permissions.allow") }
        return State(gate: options["deploy_gate"] as? Bool ?? true, mode: perms["defaultMode"] as? String ?? "default",
                     allow: perms["allow"] as? [String] ?? [])
    }

    static func settingGate(_ on: Bool, in data: Data?) throws -> Data {
        var root = try ClaudeConfig.parse(data)
        var configs = try object(root, "pluginConfigs"), plugin = try object(configs, pluginID), options = try object(plugin, "options")
        options["deploy_gate"] = on
        plugin["options"] = options; configs[pluginID] = plugin; root["pluginConfigs"] = configs
        return try ClaudeConfig.encode(root)
    }

    static func settingMode(_ mode: String, in data: Data?) throws -> Data {
        try changingPermissions(in: data) { $0["defaultMode"] = mode }
    }

    static func allowing(_ rule: String, in data: Data?) throws -> Data {
        guard valid(rule) else { throw Problem.badRule }
        let now = try read(data).allow
        return try changingPermissions(in: data) { $0["allow"] = now.contains(rule) ? now : now + [rule] }
    }

    static func removing(_ rule: String, in data: Data?) throws -> Data {
        let now = try read(data).allow
        return try changingPermissions(in: data) { $0["allow"] = now.filter { $0 != rule } }
    }

    /// `Tool`, `mcp__server__tool` or `Tool(pattern)`, on one line.
    static func valid(_ rule: String) -> Bool {
        rule.range(of: #"^[A-Za-z][A-Za-z0-9_*-]*(\([^\n\r]+\))?$"#, options: .regularExpression) != nil
    }

    /// Whether Claude asks less in `new` than in `old`. A mode this app does not know counts as asking most.
    static func looser(_ new: String, than old: String) -> Bool { (modes.firstIndex(of: new) ?? 0) > (modes.firstIndex(of: old) ?? 0) }

    static func title(_ mode: String) -> String {
        switch mode {
        case "default": return L("Ask (Manual)", "Nachfragen (Manuell)")
        case "acceptEdits": return L("Edit files without asking", "Dateien ohne Nachfrage ändern")
        case "auto": return L("Auto: Claude checks each step itself", "Auto: Claude prüft jeden Schritt selbst")
        case "bypassPermissions": return L("Everything, unchecked (bypass)", "Alles, ungeprüft (Bypass)")
        default: return mode
        }
    }

    private static func object(_ parent: [String: Any], _ key: String) throws -> [String: Any] {
        guard let v = parent[key] else { return [:] }
        guard let o = v as? [String: Any] else { throw Problem.unexpected(key) }
        return o
    }

    private static func changingPermissions(in data: Data?, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var root = try ClaudeConfig.parse(data), perms = try object(root, "permissions")
        change(&perms)
        root["permissions"] = perms
        return try ClaudeConfig.encode(root)
    }
}

struct ClaudeApprovalsSettings: View {
    @State private var state: ClaudeApprovals.State?
    @State private var newRule = ""
    @State private var askBypass = false
    @State private var busy = false
    @State private var changed = false
    @State private var error: String?

    private var path: String { ClaudeEnv.home + "/.claude/settings.json" }

    var body: some View {
        Section {
            Text(L("These switches are Claude Code's own settings on this Mac. Anything that makes Claude ask less wants Touch ID or your password.",
                   "Diese Schalter sind Claude Codes eigene Einstellungen auf diesem Mac. Alles, wodurch Claude weniger fragt, verlangt Touch ID oder dein Passwort."))
                .font(.caption).foregroundStyle(.secondary)
            if let state {
                gateRow(state)
                modeRow(state)
                rulesRows(state)
                Text(L("Screen control (computer use) is not covered: Claude approves an app only per session. You can switch computer use off in the Claude app's settings.",
                       "Die Bildschirmsteuerung (Computer Use) gehört nicht dazu: Claude gibt eine App immer nur für eine Session frei. In den Einstellungen der Claude-App kannst du sie ganz ausschalten."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if changed {
                Label(L("Saved. Quit Claude and open it again so that running sessions follow it.", "Gesichert. Beende Claude und öffne es neu, damit auch laufende Sessions sich danach richten."),
                      systemImage: "arrow.clockwise").font(.caption)
            }
            if let error { ErrorText(error) }
        } header: { Text(L("What Claude may do without asking", "Was Claude ohne Nachfrage darf")) }
        .disabled(busy)
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .alert(L("Let Claude do everything unchecked?", "Claude alles ungeprüft erlauben?"), isPresented: $askBypass) {
            Button(L("Allow", "Erlauben"), role: .destructive) { setMode("bypassPermissions") }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("New sessions then run commands, delete files and deploy without a question and without the check Auto does. Auto is the safer choice.",
                   "Neue Sitzungen führen dann Befehle aus, löschen Dateien und deployen ohne Nachfrage und ohne die Prüfung, die Auto macht. Auto ist die sicherere Wahl."))
        }
    }

    @ViewBuilder private func gateRow(_ s: ClaudeApprovals.State) -> some View {
        Toggle(isOn: Binding(get: { s.gate }, set: { on in
            change(loosens: !on, L("stop asking before Claude deploys", "Claude ohne Nachfrage deployen lassen")) { try ClaudeApprovals.settingGate(on, in: $0) }
        })) {
            Text(L("Deploy Center asks before Claude deploys", "Deploy Center fragt, bevor Claude deployt"))
            Text(L("Off: no window from Deploy Center any more, for real deploys either.", "Aus: kein Fenster von Deploy Center mehr, auch nicht vor echten Deploys."))
        }
    }

    @ViewBuilder private func modeRow(_ s: ClaudeApprovals.State) -> some View {
        Picker(selection: Binding(get: { s.mode }, set: { m in
            if m == "bypassPermissions" { askBypass = true } else { setMode(m) }
        })) {
            ForEach(ClaudeApprovals.modes + (ClaudeApprovals.modes.contains(s.mode) ? [] : [s.mode]), id: \.self) { Text(ClaudeApprovals.title($0)).tag($0) }
        } label: {
            Text(L("New sessions start with", "Neue Sitzungen starten mit"))
            Text(L("A mode you picked in the Claude app for a folder stays.", "Ein Modus, den du in der Claude-App für einen Ordner gewählt hast, bleibt."))
        }
    }

    @ViewBuilder private func rulesRows(_ s: ClaudeApprovals.State) -> some View {
        ForEach(s.allow, id: \.self) { rule in
            HStack {
                Text(rule).font(.caption.monospaced()).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button(L("Remove", "Entfernen")) { change(loosens: false, "") { try ClaudeApprovals.removing(rule, in: $0) } }
                    .accessibilityLabel(L("Remove \(rule)", "\(rule) entfernen"))
            }
        }
        HStack {
            TextField(L("Always allowed", "Immer erlaubt"), text: $newRule, prompt: Text(verbatim: "Bash(git status:*)"))
                .onSubmit { addRule() }
            Button(L("Add", "Hinzufügen")) { addRule() }.disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func addRule() {
        let rule = newRule.trimmingCharacters(in: .whitespaces)
        guard ClaudeApprovals.valid(rule) else { error = describe(ClaudeApprovals.Problem.badRule); return }
        change(loosens: true, L("always allow Claude: \(rule)", "Claude immer erlauben: \(rule)"), done: { newRule = "" }) {
            try ClaudeApprovals.allowing(rule, in: $0)
        }
    }

    private func setMode(_ mode: String) {
        guard let old = state?.mode, old != mode else { return }
        change(loosens: ClaudeApprovals.looser(mode, than: old),
               L("change what Claude may do: \(ClaudeApprovals.title(mode))", "ändern, was Claude darf: \(ClaudeApprovals.title(mode))")) {
            try ClaudeApprovals.settingMode(mode, in: $0)
        }
    }

    /// Reads the file after the check, so an edit made meanwhile is kept; the page then shows what the file says.
    private func change(loosens: Bool, _ reason: String, done: @escaping () -> Void = {}, _ edit: @escaping (Data?) throws -> Data) {
        guard !busy else { return }
        busy = true; error = nil
        Task { @MainActor in
            defer { busy = false }
            if loosens { guard await OwnerCheck.confirm(reason, always: true) else { return } }
            do {
                let old = try load()
                try ClaudeFiles.writeIfUnchanged(edit(old), to: path, from: old)
                changed = true
                done()
                reload()
            } catch { self.error = describe(error) }
        }
    }

    /// nil: there is no file yet. One that is there but cannot be read is an error, never "empty".
    private func load() throws -> Data? {
        let data = ClaudeFiles.read(path)
        if data == nil, FileManager.default.fileExists(atPath: path) { throw CocoaError(.fileReadNoPermission) }
        return data
    }

    private func reload() {
        do { state = try ClaudeApprovals.read(load()) }
        catch { state = nil; self.error = describe(error) }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case ClaudeApprovals.Problem.badRule:
            return L("Write a rule as Tool or Tool(pattern), for example Bash(git status:*).", "Schreibe eine Regel als Werkzeug oder Werkzeug(Muster), zum Beispiel Bash(git status:*).")
        case ClaudeApprovals.Problem.unexpected(let key):
            return L("\"\(key)\" in Claude's settings.json has an unexpected form. Nothing was changed.", "\"\(key)\" in Claudes settings.json hat eine unerwartete Form. Es wurde nichts geändert.")
        case is ClaudeConfig.Problem:
            return L("Claude's settings.json is not valid JSON. Nothing was changed.", "Claudes settings.json ist kein gültiges JSON. Es wurde nichts geändert.")
        default: return error.localizedDescription
        }
    }
}
