// Deploy Center — Quick filter chips above the list (failed, waiting, running, platform) and the
// deploy-freeze note in the footer. The chips only write the search operators the list already
// understands (`is:failed`, `is:waiting`, `is:running`, `platform:x`), so a chip and typing agree.

import SwiftUI

/// What `deploys freeze --json` answers (lib/freeze.sh). An older script without `freeze` gives nothing.
struct FreezeReply: Decodable, Equatable {
    struct Rule: Decodable, Equatable {
        let n: Int?; let days: [String]?; let from: String?; let to: String?; let reason: String?
        var dates: [String]? = nil
    }
    let configured: Bool?
    let closedNow: Bool?
    let reason: String?
    let rules: [Rule]?
    /// The time zone of window.json; the rules are read in it, not in the Mac's.
    var tz: String? = nil

    var ruleCount: Int { rules?.count ?? 0 }

    /// "HH:MM" when the closed time that holds now ends, if the script names an end ("to"). Read as the
    /// script reads it: in `tz`, and a time past midnight belongs to the day it started on.
    func opensAt(now: Date = Date(), calendar: Calendar = .current) -> String? {
        var cal = calendar
        if let tz, let zone = TimeZone(identifier: tz) { cal.timeZone = zone }
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        func mins(_ t: String?) -> Int? {
            guard let p = t?.split(separator: ":"), p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
            return h * 60 + m
        }
        func on(_ r: Rule, _ day: Date) -> Bool {
            let wd = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"][cal.component(.weekday, from: day) - 1]
            if let d = r.days, !d.isEmpty, !d.contains(where: { $0.lowercased().hasPrefix(wd) }) { return false }
            guard let dates = r.dates else { return true }
            let c = cal.dateComponents([.year, .month, .day], from: day)
            return dates.contains(String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0))
        }
        let yesterday = cal.date(byAdding: .day, value: -1, to: now) ?? now
        for r in rules ?? [] {
            guard let to = r.to, let end = mins(to) else { continue }
            let start = mins(r.from) ?? 0
            let holds = start <= end ? on(r, now) && minutes >= start && minutes < end
                                     : (on(r, now) && minutes >= start) || (on(r, yesterday) && minutes < end)
            if holds { return to }
        }
        return nil
    }
    /// Only when closed times are set; with none there is nothing to say.
    var visible: Bool { ruleCount > 0 }
    var closed: Bool { closedNow == true }

    /// "Deploys closed: release week" or "2 closed times, open now". Demo mode leaves the reason out.
    func footerText(demo: Bool = false) -> String {
        if closed {
            let why = demo ? "" : (reason ?? "").trimmingCharacters(in: .whitespaces)
            return why.isEmpty ? L("Deploys closed", "Deploys gesperrt") : L("Deploys closed: \(why)", "Deploys gesperrt: \(why)")
        }
        return L("\(ruleCount) closed \(ruleCount == 1 ? "time" : "times"), open now",
                 "\(ruleCount) \(ruleCount == 1 ? "Sperrzeit" : "Sperrzeiten"), jetzt offen")
    }

    /// One rule as text: "fri,sat 15:00-24:00" (every day when no days are named).
    static func ruleText(_ r: Rule) -> String {
        let dates = r.dates ?? []
        let days = !dates.isEmpty ? (dates.count > 3 ? "\(dates[0]) … \(dates[dates.count - 1])" : dates.joined(separator: ","))
            : (r.days?.isEmpty ?? true) ? L("every day", "täglich") : (r.days ?? []).map { DeployWindowSettings.dayName($0.lowercased()) }.joined(separator: ",")
        return "\(days) \(r.from ?? "00:00")-\(r.to ?? "24:00")"
    }

    var help: String {
        let list = (rules ?? []).map { Self.ruleText($0) }.joined(separator: "; ")
        return L("Deploy window: \(list). Change it in Settings → Deploy → Deploy window, or with `deploys freeze`.",
                 "Deploy-Fenster: \(list). Ändern unter Einstellungen → Deploy → Deploy-Fenster oder mit `deploys freeze`.")
    }
}

/// The footer's freeze note: asks the script now and then (a menu-bar app runs for weeks).
struct FreezeNote: View {
    /// Shared with the store, so the rows can say "deploys are closed" too.
    @Binding var reply: FreezeReply?

    var body: some View {
        Group {
            if let r = reply, r.visible {
                Label(r.footerText(demo: Demo.on), systemImage: r.closed ? "lock.fill" : "lock.open")
                    .font(.caption.weight(r.closed ? .semibold : .regular))
                    .foregroundStyle(r.closed ? Color.warningText : Color.secondary)
                    .lineLimit(1)
                    .help(r.footerText(demo: Demo.on) + (Demo.on ? "" : "\n" + r.help))
                    .accessibilityElement(children: .combine)
            }
        }
        .task {
            while !Task.isCancelled {
                // A failed ask keeps the last answer: the lock does not vanish because of a hiccup.
                if let r = try? await Tool.json(["freeze", "--json"], as: FreezeReply.self, timeout: 30) { reply = r }
                let f = await MainActor.run { PollPace.now }
                try? await Task.sleep(nanoseconds: 60_000_000_000 * UInt64(f))
            }
        }
    }
}

enum QuickFilter: CaseIterable {
    case failed, waiting, running, migrations

    var token: String {
        switch self { case .failed: return "is:failed"; case .waiting: return "is:waiting"; case .running: return "is:running"; case .migrations: return "is:migration" }
    }
    var title: String {
        switch self {
        case .failed: return L("Failed", "Fehler")
        case .waiting: return L("Waiting", "Wartend")
        case .running: return L("Running", "Läuft")
        case .migrations: return L("Migrations", "Migrationen")
        }
    }
    var symbol: String {
        switch self { case .failed: return "xmark.octagon"; case .waiting: return "arrow.up.circle"; case .running: return "arrow.triangle.2.circlepath"; case .migrations: return "cylinder.split.1x2" }
    }
    /// ⌥⌘1, ⌥⌘2, ⌥⌘3, ⌥⌘5 (⌥⌘4 cycles the platform).
    var key: Character {
        switch self { case .failed: return "1"; case .waiting: return "2"; case .running: return "3"; case .migrations: return "5" }
    }

    func active(in search: String) -> Bool { SearchQuery.has(search, token) }
    @MainActor func count(in items: [Item]) -> Int {
        switch self {
        case .failed: return items.filter(\.failed).count
        // The rule of `is:waiting` (SearchFilter), so the chip counts what a click on it shows.
        case .waiting: return items.filter(\.hasNewCommits).count
        case .running: return items.filter { $0.state.isActive }.count
        case .migrations: return items.filter { $0.hasNewCommits && SearchFilter.hasMigration($0) }.count
        }
    }
}

extension ContentView {
    /// Where that trigger is switched off: the one place to look, in a few words.
    static func triggerFix(_ k: String) -> String {
        switch k {
        case "workflow": return L("Where to switch off: the workflow file in .github/workflows (remove the push trigger).", "Wo abschalten: die Workflow-Datei in .github/workflows (den Push-Auslöser entfernen).")
        case "vercel-build": return L("Where to switch off: “Turn off auto-deploy …” in the auto-deploy notice.", "Wo abschalten: „Auto-Deploy ausschalten …“ im Auto-Deploy-Hinweis.")
        case "render-build": return L("Where to switch off: “Turn off auto-deploy …” in the auto-deploy notice.", "Wo abschalten: „Auto-Deploy ausschalten …“ im Auto-Deploy-Hinweis.")
        case "render-blueprint": return L("Where to switch off: Render dashboard → Blueprint → Auto-sync off.", "Wo abschalten: Render-Dashboard → Blueprint → Auto-Sync aus.")
        default: return L("Where to switch off: see the details of this trigger.", "Wo abschalten: siehe die Details dieses Auslösers.")
        }
    }

    static func triggerName(_ k: String) -> String {
        switch k {
        case "workflow": return L("GitHub workflow deploys", "GitHub-Workflow deployt")
        case "vercel-build": return L("Vercel build from Git", "Vercel-Build von Git")
        case "render-build": return L("Render build from push", "Render-Build durch Push")
        case "render-blueprint": return L("Render Blueprint auto-sync", "Render-Blueprint Auto-Sync")
        default: return unknownCode(k, L("build trigger", "Build-Auslöser"))
        }
    }

    /// The rows the search chooses from. Not only idle ones under "Changed only": a row must not
    /// vanish from the list while it deploys.
    static func listed(_ items: [Item], onlyChanged: Bool, hidden: (Item) -> Bool) -> [Item] {
        items.filter { !hidden($0) && (!onlyChanged || ($0.hasNewCommits && $0.deployable)) }
    }

    /// "More", and how many failures are unread, in words.
    static func moreTitle(unread: Int) -> String {
        let more = L("More", "Mehr")
        guard unread > 0 else { return more }
        return more + " · " + (unread == 1 ? L("1 error", "1 Fehler") : L("\(unread) errors", "\(unread) Fehler"))
    }

    /// The preview entry says why it is off.
    static func previewTitle(count: Int, canPreview: Bool) -> String {
        let base = L("Preview deploy of the selection (not live)", "Vorschau-Deploy der Auswahl (nicht live)")
        if count == 0 { return base + L(" – nothing ticked", " – nichts angehakt") }
        return canPreview ? base : base + L(" – the platform has no preview", " – die Plattform hat keine Vorschau")
    }

    /// One entry per failed row; `ListKeys.errorText` names the project and masks secrets and demo names.
    static func errorList(_ items: [Item]) -> String {
        items.compactMap { i in ListKeys.errorText(i).map { "- \(i.platform.rawValue) · " + $0 } }.joined(separator: "\n")
    }
}

extension SearchQuery {
    static func has(_ raw: String, _ token: String) -> Bool {
        raw.split(whereSeparator: { $0.isWhitespace }).contains { $0.lowercased() == token }
    }
    /// The search text with `token` added, or removed when it is there.
    static func toggled(_ raw: String, _ token: String) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.contains(where: { $0.lowercased() == token }) { return words.filter { $0.lowercased() != token }.joined(separator: " ") }
        return (words + [token]).joined(separator: " ")
    }
    /// The platform operator moved on: none, then each of `ids` in turn, then none again.
    static func cycledPlatform(_ raw: String, ids: [String]) -> String {
        let words = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let isOp: (String) -> Bool = { $0.lowercased().hasPrefix("platform:") || $0.lowercased().hasPrefix("host:") }
        let current = words.first(where: isOp).map { String($0.lowercased().drop(while: { $0 != ":" }).dropFirst()) }
        let rest = words.filter { !isOp($0) }
        guard !ids.isEmpty else { return rest.joined(separator: " ") }
        let next: String?
        if let current, let i = ids.firstIndex(of: current) { next = i + 1 < ids.count ? ids[i + 1] : nil }
        else { next = ids[0] }
        return (rest + (next.map { ["platform:\($0)"] } ?? [])).joined(separator: " ")
    }
}

/// One filter that is on, as a chip with "×" under the quick filters (IDEEN-17 6). `id` is what
/// `ActiveFilters.removing` takes: a token (`is:failed`), `platform`, `repo`, `text` or `changed`.
struct ActiveFilter: Equatable {
    let id: String
    let title: String
}

enum ActiveFilters {
    /// The filters the search text and "Changed only" switch on, in the order the chips show them.
    static func list(_ raw: String, onlyChanged: Bool) -> [ActiveFilter] {
        let q = SearchQuery(raw)
        var out: [ActiveFilter] = []
        for f in QuickFilter.allCases where f.active(in: raw) { out.append(ActiveFilter(id: f.token, title: f.title)) }
        if let p = q.platform {
            let name = Platform.allCases.first(where: { $0.cli == p })?.rawValue ?? p
            out.append(ActiveFilter(id: "platform", title: L("Platform: \(name)", "Plattform: \(name)")))
        }
        if let r = q.repo { out.append(ActiveFilter(id: "repo", title: "Repo: " + (Demo.on ? Demo.mask(r) : r))) }
        if !q.text.isEmpty { out.append(ActiveFilter(id: "text", title: "\u{201C}" + q.text + "\u{201D}")) }
        if onlyChanged { out.append(ActiveFilter(id: "changed", title: L("Changed only", "Nur mit Änderungen"))) }
        return out
    }

    /// The search text without one filter. `changed` is no part of it and leaves it as it is.
    static func removing(_ id: String, from raw: String) -> String {
        guard id != "changed" else { return raw }
        // The search's own tokens, so a quoted phrase stays whole and is never read as an operator.
        let tokens = SearchQuery.tokens(String(raw.map { $0.isWhitespace ? " " : $0 }))
        let kept: [String] = tokens.compactMap { t in
            if t.quoted { return id == "text" ? nil : "\"" + t.text + "\"" }
            let one = SearchQuery(t.text)
            let stays: Bool
            switch id {
            case "platform": stays = one.platform == nil
            case "repo": stays = one.repo == nil
            case "text": stays = one.text.isEmpty   // operators stay, words go
            default: stays = t.text.lowercased() != id
            }
            return stays ? t.text : nil
        }
        return kept.joined(separator: " ")
    }
}

/// The chips of the filters that are on, each with "×", and "Clear all filters". Scrolls sideways in a
/// narrow window instead of cutting chips off.
struct ActiveFilterChips: View {
    @Binding var search: String
    @Binding var onlyChanged: Bool

    var body: some View {
        let list = ActiveFilters.list(search, onlyChanged: onlyChanged)
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text(L("Filters:", "Filter:")).font(.caption).foregroundStyle(.secondary)
                    // First, so it is where the eye starts and never scrolled out of a narrow window.
                    Button(L("Clear all filters", "Alle Filter löschen")) { search = ""; onlyChanged = false }
                        .buttonStyle(.link).font(.caption)
                    ForEach(list, id: \.id) { f in
                        Button {
                            if f.id == "changed" { onlyChanged = false } else { search = ActiveFilters.removing(f.id, from: search) }
                        } label: {
                            HStack(spacing: 3) {
                                Text(f.title).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                            }
                            .font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        }
                        .buttonStyle(.plain)
                        .help(L("Remove this filter", "Diesen Filter entfernen"))
                        .accessibilityLabel(L("Remove filter \(f.title)", "Filter \(f.title) entfernen"))
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 4)
        }
    }
}

/// The chip row. `platforms` are the provider ids of the tabs ("vercel", "render"); one chip shows the
/// one in the search, and ⌥⌘4 or a click moves on.
struct QuickFilterBar: View {
    @Binding var search: String
    let items: [Item]
    let platforms: [String]

    var body: some View {
        let platform = SearchQuery(search).platform
        HStack(spacing: 6) {
            // "Migrations" only when there is one: it is the chip that asks for handwork.
            ForEach(QuickFilter.allCases.filter { $0 != .migrations || $0.count(in: items) > 0 || $0.active(in: search) }, id: \.token) { f in
                chip(title: f.title, symbol: f.symbol, count: f.count(in: items), on: f.active(in: search),
                     help: L("Shows only these projects (⌥⌘\(String(f.key)))", "Zeigt nur diese Projekte (⌥⌘\(String(f.key)))")) {
                    search = SearchQuery.toggled(search, f.token)
                }
                .keyboardShortcut(KeyEquivalent(f.key), modifiers: [.command, .option])
            }
            if platforms.count > 1 {
                chip(title: platform.map { id in Platform.allCases.first(where: { $0.cli == id })?.rawValue ?? id } ?? L("Platform", "Plattform"),
                     symbol: "server.rack", count: nil, on: platform != nil,
                     help: L("Cycles through the platforms (⌥⌘4)", "Wechselt durch die Plattformen (⌥⌘4)")) {
                    search = SearchQuery.cycledPlatform(search, ids: platforms)
                }
                .keyboardShortcut("4", modifiers: [.command, .option])
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, shown ? 5 : 0)
        // With nothing to filter the line goes away; the chips stay (flat), so their shortcuts still work.
        .frame(height: shown ? nil : 0).clipped().opacity(shown ? 1 : 0).accessibilityHidden(!shown)
    }

    private var shown: Bool {
        SearchQuery(search).platform != nil || QuickFilter.allCases.contains { $0.count(in: items) > 0 || $0.active(in: search) }
    }

    private func chip(title: String, symbol: String, count: Int?, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(title)
                if let count, count > 0 { Text("\(count)").monospacedDigit().foregroundStyle(.secondary) }
            }
            .font(.caption.weight(on ? .semibold : .regular))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(on ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.1)))
            .overlay(Capsule().strokeBorder(on ? Color.accentColor : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        // Nothing behind it: dimmed, but still a button, so a filter that is on can go off.
        .opacity(count == 0 && !on ? 0.5 : 1)
        .help(help)
        .accessibilityLabel(title + (count.map { $0 > 0 ? ", \($0)" : "" } ?? ""))
        // One of the two, not both: "selected" and "on" said the same thing twice.
        .accessibilityValue(on ? L("on", "an") : L("off", "aus"))
    }
}
