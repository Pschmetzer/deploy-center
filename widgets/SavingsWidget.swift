// Deploy Center — the saving on the lock screen and as a small widget: "≈ $41 saved since 1 Dec". Reads only the
// snapshot the app writes; the figure is the Mac's ledger, or its month's worth where there is no total yet.

#if os(iOS)
import SwiftUI
import WidgetKit

struct SavingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.savings", provider: Provider()) { SavingsWidgetView(entry: $0) }
            .configurationDisplayName(galleryWords("Saved", "Gespart"))
            .description(galleryWords("What builds that did not run have saved.", "Was nicht gelaufene Builds gespart haben."))
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct SavingsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Provider.Entry

    var body: some View {
        content.containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder private var content: some View {
        let w = Words(entry.snap)
        if let s = entry.snap?.saving, s.total != nil || s.month >= 1 {
            let sum = "≈ " + money(s.total ?? s.month, w)
            let since = s.total == nil ? w("a month", "im Monat") : sinceText(s.since, w)
            let all = sum + " " + w("saved", "gespart") + " " + since
            switch family {
            case .accessoryInline: Label(all, systemImage: "leaf")
            case .accessoryCircular:
                VStack { Image(systemName: "leaf").widgetAccentable(); Text(money(s.total ?? s.month, w)).font(.caption2).minimumScaleFactor(0.5) }
                    .accessibilityElement(children: .ignore).accessibilityLabel(all)
            default:
                VStack(alignment: .leading) {
                    Label(w("Saved", "Gespart"), systemImage: "leaf").font(.caption2).widgetAccentable()
                    Text(sum).font(.title2.bold()).minimumScaleFactor(0.6).privacySensitive()
                    Text(since).font(.caption2)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(all)
            }
        } else {
            Label(w("No saving yet", "Noch keine Ersparnis"), systemImage: "leaf").font(.caption2)
        }
    }

    private func sinceText(_ day: String?, _ w: Words) -> String {
        guard let day, let d = try? Date(String(day.prefix(10)), strategy: Date.ISO8601FormatStyle().year().month().day()) else { return w("in all", "insgesamt") }
        let shown = d.formatted(.dateTime.day().month().locale(w.locale))
        return w("since \(shown)", "seit \(shown)")
    }
}
#endif
