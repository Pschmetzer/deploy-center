// Deploy Center — Settings > Deploy & guard > Deploy window: the times without deploys, edited here
// instead of by hand (DeployWindowConfig in DeployWindowConfig.swift reads and writes the file `deploys window` reads).

import SwiftUI

struct DeployWindowSettings: View {
    @AppStorage(WindowReminder.key) private var remind = false
    @AppStorage(RiskyTimes.key) private var risky = ""
    // Read from the file in onAppear below, not on every init of the view.
    @State private var config = DeployWindowConfig()
    @State private var saved = DeployWindowConfig()
    @State private var error: String?
    @State private var done = false
    /// window.json's "tz" (one for all times, as `deploys window` reads it); "" is this Mac's.
    @State private var zone = DeployWindowSettings.zone(in: nil)

    static func zone(in data: Data?) -> String {
        let root = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        return root?["tz"] as? String ?? ""
    }

    /// window.json with "tz" set, or removed when `tz` is empty; other keys stay. Nil for a file that is no
    /// JSON object and for a zone this Mac does not know.
    static func zoned(_ data: Data?, tz: String) -> Data? {
        if DeployWindowConfig.unreadable(data) || (!tz.isEmpty && TimeZone(identifier: tz) == nil) { return nil }
        var root = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? ["deny": [Any]()]
        if tz.isEmpty { root.removeValue(forKey: "tz") } else { root["tz"] = tz }
        guard var out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        out.append(0x0A)
        return out
    }

    private func setZone(_ new: String) async {
        let old = try? Data(contentsOf: DeployWindowConfig.url)
        if new == Self.zone(in: old) { zone = new; return }
        // Moving the zone can open a time that is closed now: like any loosening, the owner check.
        if !DeployWindowConfig.parse(old).deny.isEmpty,
           !(await OwnerCheck.confirm(L("change the time zone of the deploy window", "die Zeitzone des Deploy-Fensters ändern"))) { return }
        // Read again: the owner check took a while, and a freeze may have been added meanwhile.
        guard let data = Self.zoned(try? Data(contentsOf: DeployWindowConfig.url), tz: new) else {
            self.error = L("window.json is not valid JSON; nothing was changed. Fix it by hand first.",
                           "window.json ist kein gültiges JSON; es wurde nichts geändert. Erst von Hand korrigieren.")
            return
        }
        do { try PrivateFile.write(data, to: DeployWindowConfig.url); zone = new; self.error = nil }
        catch let failure { self.error = failure.localizedDescription }
    }

    /// "2026-12-24", the day as the picker shows it.
    static func dateKey(_ date: Date, calendar: Calendar = Calendar.current) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = calendar.timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func dayName(_ d: String) -> String {
        let index = ["sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6]
        guard let i = index[d] else { return d }
        let f = DateFormatter(); f.locale = uiLocale
        return f.shortStandaloneWeekdaySymbols[i].trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    var body: some View {
        content.onAppear {
            // Changed by the CLI or by hand while Settings was closed: read again, unless edits wait to be saved.
            if config == saved { let fresh = DeployWindowConfig.load(); config = fresh; saved = fresh }
            zone = Self.zone(in: try? Data(contentsOf: DeployWindowConfig.url))
        }
        // Changed by the CLI or an editor while Settings stays open (the same rule: not while edits wait to be saved).
        .task {
            await FileStamp.watch(DeployWindowConfig.url) {
                if config == saved { let fresh = DeployWindowConfig.load(); config = fresh; saved = fresh }
                zone = Self.zone(in: try? Data(contentsOf: DeployWindowConfig.url))
            }
        }
    }
    @ViewBuilder private var content: some View {
        Section {
            if config.deny.isEmpty {
                Text(L("No times without deploys. Add one, e.g. Friday from 15:00.",
                       "Keine Zeiten ohne Deploys. Füge eine hinzu, z. B. Freitag ab 15:00."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach($config.deny) { $rule in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        ForEach(DeployWindowConfig.weekdays, id: \.self) { d in
                            let on = rule.days.contains(d)
                            Button(Self.dayName(d)) {
                                if on { rule.days.removeAll { $0 == d } }
                                else { rule.days = DeployWindowConfig.weekdays.filter { rule.days.contains($0) || $0 == d } }
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            .tint(on ? .accentColor : .secondary)
                            .accessibilityValue(on ? L("on", "an") : L("off", "aus"))
                        }
                        Spacer()
                        Button(role: .destructive) { config.deny.removeAll { $0.id == rule.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help(L("Remove this rule", "Diese Regel entfernen"))
                            .accessibilityLabel(L("Remove this rule", "Diese Regel entfernen"))
                    }
                    HStack {
                        TimeChoice(title: L("from", "ab"), end: false, time: $rule.from)
                        Text("–").accessibilityHidden(true)
                        TimeChoice(title: L("to", "bis"), end: true, time: $rule.to)
                        TextField(L("Reason", "Grund"), text: Binding(get: { rule.reason ?? "" }, set: { rule.reason = $0.isEmpty ? nil : $0 }),
                                  prompt: Text(L("e.g. weekend", "z. B. Wochenende")))
                    }
                    .labelsHidden()
                    RuleProjects(extra: $rule.extra)
                    RuleDates(dates: $rule.dates)
                    Text(Self.summary(rule)).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(L("Add a time", "Zeit hinzufügen")) { config.deny.append(.init(days: ["fri"], from: "15:00")) }
                Spacer()
                if done { Text(L("Saved", "Gespeichert")).font(.caption).foregroundStyle(.secondary) }
                Button(L("Revert", "Zurücksetzen")) { saved = DeployWindowConfig.load(); config = saved; error = nil }.disabled(config == saved)
                Button(L("Save", "Speichern")) {
                    Task {
                        // "9:00" and "09:00" are the same block, not a loosened one.
                        if DeployWindowConfig.loosens(from: saved.normalized, to: config.normalized),
                           !(await OwnerCheck.confirm(L("loosen the deploy window", "das Deploy-Fenster lockern"))) { return }
                        error = config.save(over: saved)
                        if error == nil { saved = config; done = true }
                    }
                }
                .disabled(config == saved || config.problem != nil)
            }
            if let p = config.problem ?? error { ErrorText(p) }
            TextField(L("Risky times (a hint, no stop): one per line, e.g. fri 15:00-24:00", "Heikle Zeiten (nur ein Hinweis, keine Sperre): eine je Zeile, z. B. fri 15:00-24:00"),
                      text: $risky, axis: .vertical).lineLimit(1...4)
            if let bad = RiskyTimes.problem(risky) {
                ErrorText(L("\"\(bad)\" is not a block like fri 15:00-24:00", "\"\(bad)\" ist kein Block wie fri 15:00-24:00"))
            }
            Picker(L("Time zone of these times", "Zeitzone dieser Zeiten"), selection: Binding(get: { zone }, set: { z in Task { await setZone(z) } })) {
                Text(L("This Mac's", "Die dieses Macs")).tag("")
                if !zone.isEmpty && !TimeZone.knownTimeZoneIdentifiers.contains(zone) { Text(zone).tag(zone) }
                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
            }
        } header: {
            Text(L("Deploy window", "Deploy-Fenster"))
        } footer: {
            Toggle(L("Remind me when the window opens and something waits", "Erinnern, wenn das Fenster aufgeht und etwas wartet"), isOn: $remind)
                .help(L("One notification; nothing is deployed.", "Eine Mitteilung; nichts wird deployt."))
            Text(L("At these times a production deploy needs a reason, in the app and on the command line (deploys window). Previews and rollbacks still go out.",
                   "Zu diesen Zeiten braucht ein Deploy auf Produktion einen Grund, in der App und auf der Kommandozeile (deploys window). Vorschauen und Rollbacks gehen weiter."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: config) { _, _ in done = false }
    }

    /// "shop, blog," → ["shop", "blog"]: the names in the "Only these projects" field.
    static func projectNames(_ typed: String) -> [String] {
        typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The field's new text when the rule's list no longer says what is typed (Revert, a change of the file), else nil:
    /// a comma or space that is still being typed stays.
    static func retypedProjects(_ typed: String, rule names: [String]) -> String? {
        projectNames(typed) == names ? nil : names.joined(separator: ", ")
    }

    /// "Fri, Sat 15:00–24:00" / "every day 22:00–06:00 (over midnight)", plus the fixed dates.
    static func summary(_ r: DeployWindowConfig.Rule) -> String {
        let days = r.days.isEmpty ? L("every day", "jeden Tag") : r.days.map(dayName).joined(separator: ", ")
        let from = DeployWindowConfig.padded(r.from ?? "00:00"), to = DeployWindowConfig.padded(r.to ?? "24:00")
        var s = days + " " + from + "–" + to
        if from > to { s += L(" (over midnight; the hours after it belong to the day it started)", " (über Mitternacht; die Stunden danach gehören zum Tag, an dem es beginnt)") }
        if !r.dates.isEmpty { s += " · " + r.dates.joined(separator: ", ") }
        return s
    }
}

/// The projects a rule holds for. The typed text is its own state: a field bound to the joined list would
/// swallow the comma before the second name. The rule follows each keystroke, so Save works while the field has focus.
private struct RuleProjects: View {
    @Binding var extra: [String: Any]
    @State private var typed = ""
    @FocusState private var focused: Bool

    private var names: [String] { (extra["projects"] as? [String]) ?? [] }

    var body: some View {
        TextField(L("Only these projects", "Nur diese Projekte"), text: $typed, prompt: Text(L("all projects", "alle Projekte")))
            .accessibilityLabel(L("Only these projects, separated by commas", "Nur diese Projekte, durch Komma getrennt"))
            .focused($focused)
            .onAppear { typed = names.joined(separator: ", ") }
            .onChange(of: typed) { _, text in
                let new = DeployWindowSettings.projectNames(text)
                if new == names { return }
                if new.isEmpty { extra.removeValue(forKey: "projects") } else { extra["projects"] = new }
            }
            .onChange(of: names) { _, list in
                if let text = DeployWindowSettings.retypedProjects(typed, rule: list) { typed = text }
            }
            // Leaving or confirming the field tidies what was typed.
            .onChange(of: focused) { _, on in if !on { typed = names.joined(separator: ", ") } }
            .onSubmit { typed = names.joined(separator: ", ") }
    }
}

/// The fixed dates of a rule (holidays): one button each to remove it, and a calendar to add one.
private struct RuleDates: View {
    @Binding var dates: [String]
    @State private var picked = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(dates, id: \.self) { d in
                HStack(spacing: 4) {
                    Text(d).font(.callout.monospacedDigit())
                    Button { dates.removeAll { $0 == d } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless).help(L("Remove this date", "Dieses Datum entfernen"))
                        .accessibilityLabel(L("Remove \(d)", "\(d) entfernen"))
                }
            }
            HStack {
                DatePicker(L("Date (holiday)", "Datum (Feiertag)"), selection: $picked, displayedComponents: .date).fixedSize()
                Button(L("Add date", "Datum hinzufügen")) {
                    let d = DeployWindowSettings.dateKey(picked)
                    if !dates.contains(d) { dates = (dates + [d]).sorted() }
                }
                .controlSize(.small)
            }
        }
    }
}
