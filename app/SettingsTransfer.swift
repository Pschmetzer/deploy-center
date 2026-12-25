// Deploy Center — Settings > General: this Mac's settings as one file, without keys, to set up a second Mac
// or a new installation. The script writes its own files (`deploys settings export`); the app adds its options.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsTransfer {
    static let prefsKey = "appPreferences"
    /// The patterns the person saved on the error cards. A pattern can carry a command, so the preview says so.
    static let patternsKey = "customErrorPatterns"

    /// The options that travel: what the tabs can reset. Never the safety and privacy switches, never held notes.
    static var keys: [String] {
        let skip = Set(SettingsTab.protectedKeys + ["quietHeld"])
        return SettingsTab.allCases.flatMap(\.defaultsKeys).filter { !skip.contains($0) }
    }
    private static func plain(_ v: Any) -> Bool { v is NSNumber || v is String }

    static func preferences(_ d: UserDefaults = .standard) -> [String: Any] {
        var out: [String: Any] = [:]
        for k in keys { if let v = d.object(forKey: k), plain(v) { out[k] = v } }
        return out
    }
    /// The script's export with the app's options added; nil when it is not a settings document.
    static func merged(_ export: Data, preferences: [String: Any], patterns: [ErrorPatterns.Saved] = [], marks: CarriedMarks = .init(), presets: [TaskPreset] = []) -> Data? {
        guard var doc = document(export) else { return nil }
        doc[prefsKey] = preferences
        if !presets.isEmpty, let d = try? JSONEncoder().encode(presets), let list = try? JSONSerialization.jsonObject(with: d) { doc[presetsKey] = list }
        if !marks.isEmpty { doc[CarriedMarks.field] = marks.json }
        if !patterns.isEmpty { doc[patternsKey] = patterns.map { ["needle": $0.needle, "title": $0.title, "command": $0.command] } }
        return try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
    }
    static func document(_ data: Data) -> [String: Any]? {
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (doc["deployCenterSettings"] as? Int) == 1 else { return nil }
        return doc
    }
    /// Never taken from a file: the undo time, the watch after a deploy and the notifications protect the person.
    static let notImported: Set<String> = ["undoSeconds", "watchMinutes", "notifications"]

    /// Every option that travels with its default, which says what type a value from a file must have.
    static var defaults: [String: Any] {
        let off = ["hideDock", "paletteHotKey", "nextWaitingShortcut", "spotlightProjects", "compactRows", "colorBlind", "longToasts", "weeklySummary", "speakResults",
                   "remindFailures", "resultSounds", "reminderWeekdays", "perfMenuNumber"]
        let on = ["showMenuBar", "achievements", "notifications", "checkUpdates", "tipOfTheDay", "loadLogos", "sound.live", "sound.failed",
                  "sound.rollback", LocalSessionsMonitor.key, StatusAlerts.enabledKey, "perfIndicator"]
        var out: [String: Any] = ["refreshMinutes": 15, "reminderHour": 0, "quietFrom": 0, "quietTo": 0, "summaryHour": 0,
                                  "maxParallel": 3, "maxParallel.vercel": 0, "maxParallel.render": 0, "undoSeconds": 8, "remindFailuresMinutes": 30, "staleDays": 0, "watchMinutes": 0, "siteCheckMinutes": 0, "savingsDays": 30,
                                  "monthlyBudget": 0.0]
        for k in off { out[k] = false }
        for k in on { out[k] = true }
        return out
    }
    /// A switch takes only true or false, a number only a number (whole where the default is), a text only a text.
    static func fits(_ v: Any, like fallback: Any) -> Bool {
        if fallback is String { return v is String }
        guard let n = v as? NSNumber else { return false }
        let isSwitch = CFGetTypeID(n) == CFBooleanGetTypeID()
        if fallback is Bool { return isSwitch }
        if isSwitch { return false }
        return fallback is Double || n.doubleValue == n.doubleValue.rounded()
    }
    /// The options of a file that an import sets, and those it leaves alone for safety; both in `keys` order.
    static func options(_ data: Data) -> (set: [(key: String, value: Any)], kept: [(key: String, value: Any)]) {
        guard let prefs = document(data)?[prefsKey] as? [String: Any] else { return ([], []) }
        let known = defaults
        let fitting: [(key: String, value: Any)] = keys.compactMap { k in
            guard let v = prefs[k], let fallback = known[k], fits(v, like: fallback) else { return nil }
            return (k, v)
        }
        return (fitting.filter { !notImported.contains($0.key) }, fitting.filter { notImported.contains($0.key) })
    }
    /// The saved error patterns of a file, only those with the right shape (text needle of 4+ characters, a title, a text command).
    static func patterns(_ data: Data) -> [ErrorPatterns.Saved] {
        guard let list = document(data)?[patternsKey] as? [[String: Any]] else { return [] }
        return list.prefix(100).compactMap { o in
            guard let n = o["needle"] as? String, let t = o["title"] as? String, let c = o["command"] as? String else { return nil }
            let needle = n.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let title = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard needle.count >= 4, !title.isEmpty else { return nil }
            return ErrorPatterns.Saved(needle: needle, title: title, command: c.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    /// The presets of the Daily Tasks window (UserDefaults, JSON).
    static let presetsKey = "taskPresets"
    /// Presets imported on a Mac that never saved its own: kept apart, so the built-in ones stay (PresetRules.shown).
    static let importedPresetsKey = "taskPresetsImported"
    static func savedPresets(_ d: UserDefaults = .standard) -> [TaskPreset] {
        (d.data(forKey: presetsKey) ?? d.data(forKey: importedPresetsKey)).flatMap { try? JSONDecoder().decode([TaskPreset].self, from: $0) } ?? []
    }
    /// The presets of a file that have every field, an id, a name and a time of day; at most 100.
    static func presets(_ data: Data) -> [TaskPreset] {
        guard let list = document(data)?[presetsKey] as? [[String: Any]] else { return [] }
        return list.prefix(100).compactMap { o -> TaskPreset? in
            guard let d = try? JSONSerialization.data(withJSONObject: o), let p = try? JSONDecoder().decode(TaskPreset.self, from: d),
                  !p.id.isEmpty, !p.name.isEmpty, p.at.range(of: "^([01]?[0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil,
                  (p.step ?? 1) > 0, (p.days ?? []).allSatisfy({ (1...7).contains($0) }) else { return nil }
            return p
        }
    }
    /// Imported patterns first; a saved one with the same text is replaced; at most 100 stay.
    static func mergedPatterns(saved: [ErrorPatterns.Saved], imported: [ErrorPatterns.Saved]) -> [ErrorPatterns.Saved] {
        let needles = Set(imported.map(\.needle))
        return Array((imported + saved.filter { !needles.contains($0.needle) }).prefix(100))
    }
    /// The app's part of the question before an import: every option with its value.
    static func previewLines(_ data: Data) -> String {
        let (set, kept) = options(data)
        func line(_ o: (key: String, value: Any)) -> String {
            let isSwitch = defaults[o.key] is Bool
            let shown = isSwitch ? ((o.value as? Bool ?? false) ? L("on", "an") : L("off", "aus")) : "\(o.value)"
            return "\(o.key) = \(shown)"
        }
        var out: [String] = []
        if !set.isEmpty { out.append(L("App options that are set:", "App-Optionen, die gesetzt werden:")); out += set.map(line) }
        if !kept.isEmpty { out.append(L("Not imported (safety), set them by hand:", "Nicht importiert (Sicherheit), von Hand einstellen:")); out += kept.map(line) }
        let pats = patterns(data)
        if !pats.isEmpty {
            out.append(L("Saved error patterns (\(pats.count)); a pattern may carry a command you can run from an error card, check them:",
                         "Gemerkte Fehlermuster (\(pats.count)); ein Muster kann einen Befehl tragen, den du an einer Fehlerkarte starten kannst, prüfe sie:"))
            out += pats.map { $0.command.isEmpty ? "\($0.needle) → \($0.title)" : "\($0.needle) → \($0.title) [\($0.command)]" }
        }
        let tasks = presets(data)
        if !tasks.isEmpty {
            out.append(L("Daily task presets (\(tasks.count)): ", "Vorlagen der täglichen Aufgaben (\(tasks.count)): ") + tasks.map(\.name).joined(separator: ", "))
        }
        let m = CarriedMarks(json: document(data)?[CarriedMarks.field])
        if !m.isEmpty {
            out.append(L("Added to this Mac: \(m.notes.count) notes, \(m.pinned.count) pins, \(m.colors.count) colors of projects.",
                         "Kommt auf diesem Mac dazu: \(m.notes.count) Notizen, \(m.pinned.count) Anpinnungen, \(m.colors.count) Farben von Projekten."))
        }
        return out.joined(separator: "\n")
    }
    /// Takes over the known options of a file, only with a fitting type; the number of options set.
    @discardableResult static func apply(_ data: Data, to d: UserDefaults = .standard) -> Int {
        let set = options(data).set
        for o in set { d.set(o.value, forKey: o.key) }
        SettingsChoice.snapAll(d)
        let marks = CarriedMarks(json: document(data)?[CarriedMarks.field])
        if !marks.isEmpty { CarriedMarks.saved(d).adding(marks).save(d) }
        let pats = patterns(data)
        if !pats.isEmpty, let enc = try? JSONEncoder().encode(mergedPatterns(saved: ErrorPatterns.saved(d), imported: pats)) {
            d.set(enc, forKey: patternsKey)
        }
        let tasks = presets(data)
        if !tasks.isEmpty {
            let ids = Set(tasks.map(\.id))
            let key = d.data(forKey: presetsKey) == nil ? importedPresetsKey : presetsKey
            if let enc = try? JSONEncoder().encode(savedPresets(d).filter { !ids.contains($0.id) } + tasks) { d.set(enc, forKey: key) }
        }
        return set.count
    }
}

struct SettingsTransferSection: View {
    @ObservedObject var store: Store
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    @State private var pending: Pending?
    struct Pending { let url: URL; let data: Data; let preview: String }

    var body: some View {
        Section(L("Move to another Mac", "Auf einen anderen Mac umziehen")) {
            HStack {
                Button(L("Export settings …", "Einstellungen exportieren …")) { export() }.disabled(busy)
                if !store.observer {
                    Button(L("Import settings …", "Einstellungen importieren …")) { choose() }.disabled(busy)
                }
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            Text(L("One file with rules, deploy window, budget and the options of this window. No keys or tokens.",
                   "Eine Datei mit Regeln, Deploy-Fenster, Budget und den Optionen dieses Fensters. Keine Schlüssel oder Tokens."))
                .font(.caption).foregroundStyle(.secondary)
            if let m = message {
                if failed { ErrorText(m) } else { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog(L("Import these settings?", "Diese Einstellungen importieren?"),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { p in
            Button(L("Import", "Importieren")) { apply(p) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { p in
            Text(p.preview)
        }
    }

    private func fail(_ s: String) { message = LogTools.maskSecrets(s); failed = true }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "deploy-center-settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let out = try await Tool.run(["settings", "export"], timeout: 60)
                guard let data = SettingsTransfer.merged(out, preferences: SettingsTransfer.preferences(), patterns: ErrorPatterns.saved(), marks: CarriedMarks.saved(), presets: SettingsTransfer.savedPresets())else {
                    fail(L("The script's export could not be read.", "Der Export des Skripts ist nicht lesbar.")); return
                }
                try PrivateFile.write(data, to: url)
                message = L("Exported.", "Exportiert."); failed = false
            } catch { fail(error.localizedDescription) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), SettingsTransfer.document(data) != nil else {
            fail(L("This is not a Deploy Center settings file.", "Das ist keine Einstellungsdatei von Deploy Center.")); return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                // Without --yes the script only says what would change.
                let out = String(decoding: try await Tool.run(["settings", "import", url.path], timeout: 60), as: UTF8.self)
                let app = SettingsTransfer.previewLines(data)
                pending = Pending(url: url, data: data, preview: Demo.scrub(LogTools.maskSecrets(out), items: store.allItems) + (app.isEmpty ? "" : "\n\n" + app))
            } catch { fail(error.localizedDescription) }
        }
    }

    private func apply(_ p: Pending) {
        busy = true
        Task {
            defer { busy = false }
            // Rules and the deploy window may change: the same check as before other risky steps.
            guard await OwnerCheck.confirm(L("import settings", "Einstellungen importieren")) else { return }
            do {
                _ = try await Tool.run(["settings", "import", p.url.path, "--yes"], timeout: 60)
                let n = SettingsTransfer.apply(p.data)
                store.loadMarks()
                message = L("Imported (\(n) app options).", "Importiert (\(n) App-Optionen)."); failed = false
            } catch { fail(error.localizedDescription) }
        }
    }
}
