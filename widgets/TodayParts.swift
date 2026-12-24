// Deploy Center — Widgets: the line and the tile of the "Today" widget (Mac only).

import SwiftUI
import WidgetKit

#if os(macOS)
/// Small: an icon, the number, its word, and one more piece (orange or red when it needs a look).
struct TodayLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let tint: Color
    let value: String
    let label: String
    let extra: String?
    var warn = false
    var bad = false
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(tint).font(.caption2).frame(width: 13).widgetAccentable().accessibilityHidden(true)
            Text(value).font(.callout.weight(.bold).monospacedDigit()).contentTransition(reduceMotion ? .identity : .numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if let extra {
                // Small orange text uses the darker orange in light mode (warnText), for contrast.
                if bad { Text(extra).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.red) }
                else { Text(extra).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).warnText(warn) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Medium and large: a title, the main number, and the breakdown under it.
struct TodayTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let unit: String
    let parts: [(String, Color?)]
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(title, systemImage: icon).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                .labelStyle(TintedIcon(tint: tint)).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.title2.weight(.bold).monospacedDigit()).contentTransition(reduceMotion ? .identity : .numericText()).lineLimit(1)
                Text(unit).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            ForEach(parts.indices, id: \.self) { i in
                let c = parts[i].1
                // Orange and yellow text: the darker orange in light mode (warnText), for contrast.
                if c == .orange || c == .yellow { Text(parts[i].0).font(.caption2).lineLimit(1).minimumScaleFactor(0.7).warnText() }
                else { Text(parts[i].0).font(.caption2).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(c ?? Color.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct TintedIcon: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.foregroundStyle(tint).widgetAccentable(); configuration.title }
    }
}
#endif

/// How long `deploys freeze` still closes production deploys; the time counts down by itself (SystemViews.swift).
struct FreezeLine: View {
    let end: Date
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "snowflake").accessibilityHidden(true)
            Text(verbatim: "Freeze")
            Text(end, style: .relative)
        }
        .font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}
