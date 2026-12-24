// Deploy Center — Widgets: the configurable widget (iPhone and iPad).

#if os(iOS)
import SwiftUI
import WidgetKit
import AppIntents

/// Which platform the configurable widget shows.
enum WidgetPlatform: String, AppEnum {
    case all, vercel, render
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Platform"
    static let caseDisplayRepresentations: [WidgetPlatform: DisplayRepresentation] = [.all: "All", .vercel: "Vercel", .render: "Render"]
    var name: String? { self == .vercel ? "Vercel" : self == .render ? "Render" : nil }
}

struct FilterIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "What to show"
    static let description = IntentDescription("One platform, or only failed deploys.")
    @Parameter(title: "Platform", default: .all) var platform: WidgetPlatform
    @Parameter(title: "Only failed deploys", default: false) var onlyFailed: Bool
    @Parameter(title: "Only waiting projects", default: false) var onlyWaiting: Bool
    @Parameter(title: "Only projects with a domain", default: false) var onlyWithDomain: Bool
    @Parameter(title: "Name contains") var nameContains: String?
}

struct FilteredProvider: AppIntentTimelineProvider {
    private func entry(_ c: FilterIntent, preview: Bool) -> Entry {
        let r = DeploySnapshot.readOutcome()
        let base: DeploySnapshot? = r.snapshot ?? (preview ? DeploySnapshot.sample : nil)
        let named = base?.filtered(platform: c.platform.name, onlyFailed: c.onlyFailed).matching(c.nameContains)
        let snap = c.onlyWithDomain ? named?.onlyWithDomain() : named
        let shown = c.onlyWaiting && !c.onlyFailed ? snap?.onlyWaiting() : snap
        return Entry(date: Date(), snap: shown, problem: r.problem)
    }
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snap: .sample) }
    func snapshot(for configuration: FilterIntent, in context: Context) async -> Entry { entry(configuration, preview: context.isPreview) }
    func timeline(for configuration: FilterIntent, in context: Context) async -> Timeline<Entry> {
        let e = entry(configuration, preview: false)
        var entries = [e]
        // A second entry once the snapshot is three hours old, so "out of date" shows without the app (as in Provider).
        if let s = e.snap, let d = WidgetRefresh.staleEntryDate(snapshotAt: s.at, building: s.building, now: e.date) { entries.append(Entry(date: d, snap: s)) }
        return Timeline(entries: entries, policy: .after(WidgetRefresh.nextReload(snapshotAt: e.snap?.at, building: e.snap?.building ?? 0, now: e.date)))
    }
}

/// The same picture as the first widget, for one platform or only failures. Configured by long press → Edit Widget.
struct FilteredWidget: Widget {
    static let kind = "DeployCenterFiltered"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: FilterIntent.self, provider: FilteredProvider()) { DeployWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Deploy Center, filtered", "Deploy Center, gefiltert"))
            .description(galleryWords("One platform, or only failed deploys.", "Eine Plattform oder nur fehlgeschlagene Deploys."))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#endif
