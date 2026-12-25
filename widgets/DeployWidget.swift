// Deploy Center — Widgets: what waits, what builds, what failed, and the saving.
// Reads the snapshot the app writes to the App Group container; never calls a network.
// The Mac app (build.sh --widgets) and the iOS app (Xcode) both build this file.

import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let snap: DeploySnapshot?
    /// Why there is no snapshot (no file yet, unreadable, written by a newer app).
    var problem: DeploySnapshot.ReadProblem? = nil
    /// A failed build is what the person most wants to see; a build that runs long or a project that waits
    /// over a day rises less (the snapshot decides, see relevanceScore).
    var relevance: TimelineEntryRelevance? {
        guard let s = snap, let score = s.relevanceScore(at: date) else { return nil }
        return TimelineEntryRelevance(score: score)
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        // The gallery shows made-up numbers until the app has written a snapshot.
        let r = DeploySnapshot.readOutcome()
        completion(Entry(date: Date(), snap: r.snapshot ?? (context.isPreview ? .sample : nil), problem: r.problem))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // The app asks for a reload after each change; this is only the fallback. A second entry once
        // the snapshot is three hours old, so "out of date" shows without the app (iOS only, see isStale).
        let r = DeploySnapshot.readOutcome(), snap = r.snapshot, now = Date()
        var entries = [Entry(date: now, snap: snap, problem: r.problem)]
        if let s = snap, let d = WidgetRefresh.staleEntryDate(snapshotAt: s.at, building: s.building, now: now) { entries.append(Entry(date: d, snap: s)) }
        if let s = snap {
            entries += WidgetRefresh.turningPoints(nextRun: s.nextScheduled?.at, validUntil: s.validUntil, now: now).map { Entry(date: $0, snap: s) }
            // The picture greys after half an hour, and a freeze ends by itself.
            let changes = [s.at.addingTimeInterval(WidgetRefresh.staleAfter(.list)), s.freezeUntil].compactMap { $0 }.filter { $0 > now }
            entries += changes.map { Entry(date: $0, snap: s) }
            entries.sort { $0.date < $1.date }
        }
        completion(Timeline(entries: entries, policy: .after(WidgetRefresh.nextReload(snapshotAt: snap?.at, building: snap?.building ?? 0, now: now))))
    }
}

struct DeployWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        Group {
            #if os(iOS)
            // Without a snapshot the empty view names why, also on the lock screen.
            if entry.snap != nil && [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family) {
                AccessoryView(snap: entry.snap, date: entry.date)
            } else { system }
            #else
            system
            #endif
        }
        // An expired or revoked key: the numbers are old, and why.
        .overlay(alignment: .topTrailing) {
            if entry.snap?.keyRefused == true {
                Image(systemName: "lock.trianglebadge.exclamationmark").font(.caption).foregroundStyle(.orange)
                    .accessibilityLabel(Words(entry.snap)("A key was refused", "Ein Schlüssel wurde abgelehnt"))
            }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "deploycenter://"))
    }

    @ViewBuilder private var system: some View {
        if let s = entry.snap, s.connected != false {
            switch family {
            case .systemSmall: SmallView(snap: s, date: entry.date)
            case .systemLarge: ListView(snap: s, date: entry.date, rows: 6)
            case .systemExtraLarge: ListView(snap: s, date: entry.date, rows: 10)
            default: ListView(snap: s, date: entry.date, rows: 3)
            }
        } else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
    }
}

struct DeployWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DeploySnapshot.widgetKind, provider: Provider()) { DeployWidgetView(entry: $0) }
            .configurationDisplayName("Deploy Center")
            .description(galleryWords("Waiting pull requests, builds, failures and the saving.",
                                      "Wartende Pull Requests, Builds, Fehler und die Ersparnis."))
            .supportedFamilies(Self.families)
    }
    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }
}

@main
struct DeployWidgets: WidgetBundle {
    var body: some Widget {
        DeployWidget()
        ProblemsWidget()
        OutagesWidget()
        #if os(macOS)
        NextDeployWidget()    // the Mac app writes the schedule; the iPhone has none to show
        TodayWidget()         // sessions, deploys, PRs and the load: only the Mac knows them
        ClaudeStateWidget()   // Claude accounts and sessions (ClaudeStateWidget.swift)
        CodexWidget()         // open Codex findings (CodexWidget.swift)
        MacLoadWidget()       // the load guard lives on the Mac (MacLoadWidget.swift)
        BacklogWidget()       // pull request backlog and speed mode (BacklogWidget.swift)
        if #available(macOS 26.0, *) { SpeedControl() }
        #endif
        #if os(iOS)
        DeployActivityWidget()
        WaitingControl()
        FailedControl()
        ProjectControl()
        RefreshControl()
        PrivateModeControl()
        SpeedStateControl()
        FilteredWidget()
        MacStateWidget()      // the paired Mac's load (MacStateWidget.swift)
        ApprovalsWidget()     // pull requests waiting for my review (ApprovalsWidget.swift)
        SavingsWidget()       // what was saved, also on the lock screen (SavingsWidget.swift)
        FreezeControl()       // MoreControls.swift
        PhoneWidgets().body   // from the Mac's feed (PhoneWidgets.swift)
        #endif
    }
}
