// Deploy Center — Wall display: every project as a large tile, for a screen on the wall. Look only: nothing starts,
// ticks or changes from here. Failed first, then building, then waiting, then live.

import SwiftUI

enum WallTile: Int, Comparable {
    case failed, running, waiting, unknown, live
    static func < (a: WallTile, b: WallTile) -> Bool { a.rawValue < b.rawValue }

    static func of(_ i: Item) -> WallTile {
        if i.state.isActive || i.building { return .running }
        if i.failed { return .failed }
        return i.hasNewCommits ? .waiting : i.headUnknown ? .unknown : .live
    }

    /// The tiles in the wall's order: by state, then name. Pure.
    static func sorted(_ items: [Item]) -> [Item] {
        items.sorted { (of($0), $0.name.lowercased()) < (of($1), $1.name.lowercased()) }
    }

    /// Said over the tiles when a list could not be read or is the last run's copy: a green tile may be old then. Pure.
    static func staleNote(_ platforms: [String]) -> String? {
        guard !platforms.isEmpty else { return nil }
        let names = platforms.joined(separator: ", ")
        return L("Not current: \(names) – the tiles show the last copy", "Nicht aktuell: \(names) – die Kacheln zeigen den letzten Stand")
    }

    /// Said over the tiles while updating is paused: nothing loads then, so every tile may be old. Pure.
    static func pauseNote(until: Date?) -> String? {
        guard let until else { return nil }
        let t = uiTimeOrDay(until)
        return L("Paused until \(t) – the tiles show the last copy", "Pausiert bis \(t) – die Kacheln zeigen den letzten Stand")
    }

    var word: String {
        switch self {
        case .failed: return L("Failed", "Fehlgeschlagen")
        case .running: return L("Building", "Baut")
        case .waiting: return L("Waiting", "Wartet")
        case .unknown: return L("Unknown", "Unbekannt")
        case .live: return L("Live", "Live")
        }
    }
    var symbol: String {
        switch self {
        case .failed: return "xmark.octagon.fill"
        case .running: return "arrow.triangle.2.circlepath"
        case .waiting: return "clock.fill"
        case .unknown: return "questionmark.circle.fill"
        case .live: return "checkmark.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .failed: return .red
        case .running: return .blue
        case .waiting: return .orange
        case .unknown: return .gray
        case .live: return .green
        }
    }
}

struct WallDisplayView: View {
    @ObservedObject var store: Store

    private var items: [Item] { WallTile.sorted(store.allItems.filter { !store.isHidden($0) }) }

    private var stale: String? {
        WallTile.staleNote(Platform.allCases.filter { store.lastLoadError[$0] != nil || store.fromCache.contains($0) }.map(\.rawValue))
    }

    /// Read so the wall redraws when the pause key changes ("1 h longer", resume); the minute tick below ends an expired pause.
    @AppStorage(RefreshPause.key) private var pausedUntil: Double = 0

    /// The newest successful load, so a wall without network still says how old it is.
    private var lastLoad: Date? { store.loadedAt.values.max() }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 24) {
                ForEach([WallTile.failed, .running, .waiting, .unknown, .live], id: \.self) { t in
                    Label("\(list.filter { WallTile.of($0) == t }.count) \(t.word)", systemImage: t.symbol)
                        .font(.title.weight(.semibold)).foregroundStyle(t.color)
                }
                Spacer()
                TimelineView(.everyMinute) { c in Text(c.date, style: .time).font(.title).monospacedDigit() }
                Button(L("Full screen", "Vollbild")) { NSApp.keyWindow?.toggleFullScreen(nil) }
            }
            TimelineView(.everyMinute) { _ in
                if pausedUntil >= 0, let note = WallTile.pauseNote(until: RefreshPause.until) {
                    Label(note, systemImage: "pause.circle.fill").font(.title3).foregroundStyle(Color.warningText)
                }
            }
            if let lastLoad {
                Text(L("As of: ", "Stand: ") + lastLoad.formatted(date: .omitted, time: .shortened)).font(.title3).foregroundStyle(.secondary)
            }
            if let stale {
                Label(stale, systemImage: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(Color.warningText)
            }
            if list.isEmpty {
                Text(L("No projects yet: the main window loads them.", "Noch keine Projekte: Das Hauptfenster lädt sie."))
                    .font(.title2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                        ForEach(list, id: \.wallKey) { i in tile(i) }
                    }
                }
            }
        }
        .padding(24)
        .frame(minWidth: 640, minHeight: 400)
    }

    private func tile(_ i: Item) -> some View {
        let t = WallTile.of(i)
        return HStack(spacing: 12) {
            Image(systemName: t.symbol).font(.largeTitle).foregroundStyle(t.color)
            VStack(alignment: .leading, spacing: 4) {
                Text(Demo.mask(i.name)).font(.title2.weight(.semibold)).lineLimit(1)
                Text("\(t.word) · \(i.platform.rawValue)").font(.headline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(t.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

extension Item {
    /// Unique across platforms (two hosts may use the same id).
    var wallKey: String { "\(platform.rawValue)/\(id)" }
}
