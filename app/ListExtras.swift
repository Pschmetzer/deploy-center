// Deploy Center — Small parts of the main list: how long a repo's group has waited, the ticked projects behind
// "N ticked", named sets of ticks, and how long the queue still takes. Ticking never deploys.

import SwiftUI

enum GroupAge {
    /// " · oldest 12 days" for the oldest waiting project of a repo; empty under a day.
    static func text(_ items: [Item], now: Date = Date()) -> String {
        guard let since = items.filter(\.hasNewCommits).compactMap(\.oldestPendingAt).min() else { return "" }
        let days = Int(now.timeIntervalSince(since) / 86400)
        guard days >= 1, days < 100_000 else { return "" }
        return " · " + (days == 1 ? L("oldest 1 day", "älteste Änderung seit 1 Tag") : L("oldest \(days) days", "älteste Änderung seit \(days) Tagen"))
    }
}

/// The footer's "N ticked": a click names them, each with a way to untick.
struct TickedCount<Label: View>: View {
    let items: [Item]
    let onRemove: (Item) -> Void
    /// "Show them in the list" at the foot of the popover (ticks out of sight).
    var onShow: (() -> Void)? = nil
    @ViewBuilder let label: () -> Label
    @State private var open = false

    var body: some View {
        if items.isEmpty { label() } else {
            Button { open.toggle() } label: { label() }
                .buttonStyle(.plain)
                .accessibilityHint(L("Lists the ticked projects", "Listet die angehakten Projekte"))
                .popover(isPresented: $open) {
                    VStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(items, id: \.id) { i in
                                    HStack {
                                        Text(Demo.mask(i.name) + " (\(i.platform.rawValue))").lineLimit(1)
                                        Spacer()
                                        Button { onRemove(i) } label: { Image(systemName: "minus.circle") }
                                            .buttonStyle(.borderless).accessibilityLabel(L("Untick \(Demo.mask(i.name))", "\(Demo.mask(i.name)) abhaken"))
                                    }
                                }
                            }
                            .padding(12)
                        }
                        .frame(width: 280, height: min(CGFloat(items.count) * 24 + 24, 320))
                        if let onShow {
                            Divider()
                            Button(L("Show them in the list", "In der Liste zeigen")) { open = false; onShow() }
                                .buttonStyle(.link).padding(8)
                        }
                    }
                }
        }
    }
}

/// Named sets of ticked projects, kept on this Mac.
enum TickSets {
    static let key = "tickSets"
    static func all(_ d: UserDefaults = .standard) -> [String: [String]] { (d.dictionary(forKey: key) as? [String: [String]]) ?? [:] }
    static func save(_ name: String, keys: [String], defaults d: UserDefaults = .standard) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !keys.isEmpty else { return }
        var m = all(d); m[n] = keys.sorted(); d.set(m, forKey: key)
    }
    static func remove(_ name: String, defaults d: UserDefaults = .standard) {
        var m = all(d); m[name] = nil; d.set(m, forKey: key)
    }
    /// The rows of a set that can be ticked now and are not yet.
    static func toTick(_ keys: [String], in items: [Item]) -> [Item] {
        let want = Set(keys)
        return items.filter { want.contains("\($0.platform.cli)/\($0.id)") && !$0.selected && $0.deployable && !$0.state.isActive }
    }
}

struct TickSetsMenu: View {
    let selected: [Item]
    let all: [Item]
    let onTick: ([Item]) -> Void
    @State private var sets = TickSets.all()
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        if !selected.isEmpty || !sets.isEmpty {
            Menu {
                if !selected.isEmpty { Button(L("Save selection as …", "Auswahl speichern als …")) { name = ""; naming = true } }
                ForEach(sets.keys.sorted(), id: \.self) { n in
                    Button(L("Tick “\(n)”", "„\(n)“ anhaken")) { onTick(TickSets.toTick(sets[n] ?? [], in: all)) }
                }
                if !sets.isEmpty {
                    Menu(L("Delete", "Löschen")) {
                        ForEach(sets.keys.sorted(), id: \.self) { n in Button(n, role: .destructive) { TickSets.remove(n); sets = TickSets.all() } }
                    }
                }
            } label: { Image(systemName: "checklist") }
            .menuStyle(.borderlessButton).fixedSize()
            .help(L("Named selections: save the ticks and set them again with one click", "Benannte Auswahlen: Haken speichern und mit einem Klick wieder setzen"))
            .accessibilityLabel(L("Named selections", "Benannte Auswahlen"))
            .alert(L("Save selection", "Auswahl speichern"), isPresented: $naming) {
                TextField(L("Name", "Name"), text: $name)
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                Button(L("Save", "Speichern")) { TickSets.save(name, keys: selected.map { "\($0.platform.cli)/\($0.id)" }); sets = TickSets.all() }
            }
        }
    }
}

enum QueueLeft {
    /// Minutes until everything queued and running is through, from the usual build times; nil while nothing waits
    /// in the queue or a time is unknown.
    static func minutes(queued: [Int?], running: [(usual: Int?, elapsed: Double)], parallel: Int) -> Int? {
        guard !queued.isEmpty, queued.allSatisfy({ $0 != nil }), running.allSatisfy({ $0.usual != nil }) else { return nil }
        let left = running.map { max(0, Double($0.usual!) - $0.elapsed / 60) }
        let total = Double(queued.compactMap { $0 }.reduce(0, +)) + left.reduce(0, +)
        return max(1, Int(max(total / Double(max(1, parallel)), left.max() ?? 0).rounded(.up)))
    }
}

struct QueueLeftNote: View {
    let items: [Item]
    let parallel: Int
    let usual: (Item) -> Int?

    var body: some View {
        if items.contains(where: { $0.state == .queued }) {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let running = items.filter { $0.state.isActive && $0.state != .queued }
                    .map { (usual: usual($0), elapsed: $0.startedAt.map { ctx.date.timeIntervalSince($0) } ?? 0) }
                if let m = QueueLeft.minutes(queued: items.filter { $0.state == .queued }.map(usual), running: running, parallel: parallel) {
                    let text = L("queue: about \(m) min left", "Warteschlange: noch etwa \(m) Min")
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(text)
                }
            }
        }
    }
}

/// Sentences of the main window that depend on what is there.
enum MainTexts {
    static var incomplete: String {
        L("Not everything is loaded – nothing waits in what is", "Stand unvollständig – im Geladenen wartet nichts")
    }

    /// The closed deploy window; the script may name no reason.
    static func windowClosed(_ reason: String) -> String {
        let r = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = r.isEmpty ? L("No deploys now.", "Gerade keine Deploys.") : L("No deploys now: \(r).", "Gerade keine Deploys: \(r).")
        return head + " " + L("The times are in \(SettingsTab.deploy.path) → Deploy window.", "Die Zeiten stehen unter \(SettingsTab.deploy.path) → Deploy-Fenster.")
    }

    /// Every missing tool that matters, curl first.
    static func missingTools(_ missing: [String]) -> String {
        var out: [String] = []
        if missing.contains("curl") {
            out.append(L("curl is missing on this Mac, so deploys cannot reach the platforms. Install it (Xcode Command Line Tools or Homebrew).",
                         "curl fehlt auf diesem Mac, darum erreicht deploys die Plattformen nicht. Installiere es (Xcode Command Line Tools oder Homebrew)."))
        }
        if missing.contains("perl") || out.isEmpty {
            out.append(L("perl is missing on this Mac, so Claude and autofix send nothing: secrets in logs cannot be masked.",
                         "perl fehlt auf diesem Mac, darum senden Claude und Autofix nichts: Geheimnisse in Logs lassen sich nicht maskieren."))
        }
        return out.joined(separator: "\n")
    }

    /// Above the question of a single deploy, when it repeats a commit or clears the build cache.
    static func confirmNote(sha: String?, clearCache: Bool) -> String {
        var out = ""
        if let sha { out += L("Commit \(sha.prefix(7)) goes live again.", "Commit \(sha.prefix(7)) geht erneut live.") + "\n\n" }
        if clearCache { out += L("The build cache is cleared first.", "Der Build-Cache wird vorher geleert.") + "\n\n" }
        return out
    }
}

/// Under an empty search result: matches that sit only on a platform whose tab is switched off.
struct OffTabHint: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text(L("\(count) \(count == 1 ? "project matches" : "projects match") on a platform that is switched off (\(SettingsTab.platforms.path))",
                   "\(count) \(count == 1 ? "Projekt passt" : "Projekte passen") bei einer abgeschalteten Plattform (\(SettingsTab.platforms.path))"))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
        }
    }
}
