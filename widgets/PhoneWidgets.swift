// Deploy Center — widgets for the iPhone only, from what the app puts into the snapshot out of the Mac's feed: freeze,
// today's deploys, Claude sessions, on call, the next certificate, the week, a big traffic light and
// the next promise. All only show.

#if os(iOS)
import SwiftUI
import WidgetKit

extension DeploySnapshot.ReadProblem {
    /// Why there is nothing to show, in one word for the small lock screen widgets.
    func word(_ w: Words) -> String {
        switch self {
        case .noContainer: return w("Setup", "Einrichten")
        case .missing: return w("Empty", "Leer")
        case .unreadable: return w("Damaged", "Defekt")
        case .appNewer: return w("Update", "Update")
        }
    }
}

/// A bundle of its own: the main one is full.
struct PhoneWidgets: WidgetBundle {
    var body: some Widget {
        FreezeWidget()
        OnCallWidget()
        CertificateWidget()
        PhoneTodayWidget()
        PhoneSessionsWidget()
        WeekWidget()
        LightWidget()
        PromiseWidget()
    }
}

/// The same frame for each: the content for a snapshot, else why there is none.
private struct Framed<Content: View>: View {
    let entry: Provider.Entry
    @ViewBuilder let content: (DeploySnapshot, Words) -> Content
    var body: some View {
        Group {
            if let s = entry.snap, s.connected != false { content(s.forWidgets(s.widgetPolicy), Words(s)) }
            else { NoSnapshotView(notConnected: entry.snap?.connected == false, problem: entry.problem) }
        }
        .environment(\.words, Words(entry.snap))
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

/// One line of the lock screen: a symbol, a title and the figure.
private struct Fact: View {
    let symbol: String, title: String, value: String
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if family == .accessoryInline {
            Label(title + ": " + value, systemImage: symbol)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: symbol).font(.caption2).widgetAccentable()
                Text(value).font(.headline).lineLimit(2).minimumScaleFactor(0.6).privacySensitive()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

struct FreezeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.freeze", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let time = { (d: Date) -> String in d.formatted(Date.FormatStyle(date: .omitted, time: .shortened).weekday(.abbreviated).locale(w.locale)) }
                let value: String = if let end = s.freezeUntil, end > entry.date { w("until \(time(end))", "bis \(time(end))") }
                    else if s.freezeUntil == nil && s.frozen == true { w("until further notice", "bis auf Weiteres") }
                    else if s.frozen == nil || WidgetRefresh.isOld(.feed, readAt: s.at, now: entry.date) { w("unknown", "unbekannt") }
                    else { w("open", "offen") }
                Fact(symbol: "snowflake", title: "Freeze", value: value)
            }
        }
        .configurationDisplayName(galleryWords("Freeze", "Freeze"))
        .description(galleryWords("Whether deploys are closed, and until when.", "Ob Deploys gesperrt sind, und bis wann."))
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct OnCallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.oncall", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let until = s.team?.onCallUntil.map { w(" until ", " bis ") + $0.formatted(Date.FormatStyle().day().month().locale(w.locale)) } ?? ""
                Fact(symbol: "person.fill", title: w("On call", "Bereitschaft"), value: s.team?.onCall.map { $0 + until } ?? w("unknown", "unbekannt"))
            }
        }
        .configurationDisplayName(galleryWords("On call", "Bereitschaft"))
        .description(galleryWords("Who is on call and until when.", "Wer Bereitschaft hat und bis wann."))
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct PromiseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.promise", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let value: String = s.promise.flatMap { p -> String? in
                    PromiseDue.words(p.due, now: entry.date, german: w.german).map { $0 + (p.project.map { " · " + $0 } ?? "") }
                } ?? w("none known", "keine bekannt")
                Fact(symbol: "flag", title: w("Promised", "Versprochen"), value: value)
            }
        }
        .configurationDisplayName(galleryWords("Next promise", "Nächstes Versprechen"))
        .description(galleryWords("What you promised next, and when it is due.", "Was du als Nächstes versprochen hast, und bis wann."))
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct CertificateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.tls", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let value: String = s.tls.map { (t: DeploySnapshot.TLSNote) -> String in
                    let left = t.left(at: entry.date)
                    return (left <= 0 ? w("run out", "abgelaufen") : w.n(left, ("day", "Tag"), ("days", "Tage"))) + (t.host.map { " · " + $0 } ?? "")
                } ?? w("unknown", "unbekannt")
                Fact(symbol: "lock.shield", title: "TLS", value: value)
            }
        }
        .configurationDisplayName(galleryWords("Next certificate", "Nächstes Zertifikat"))
        .description(galleryWords("Days until the next certificate runs out.", "Tage, bis das nächste Zertifikat abläuft."))
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

struct PhoneTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.today", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let today = s.today?.current(at: entry.date)
                VStack(alignment: .leading, spacing: 4) {
                    Header(snap: s, date: entry.date, compact: true)
                    Text(w("Today", "Heute")).font(.headline).widgetAccentable()
                    if let d = today?.deploys {
                        Text(w("\(d.live) live", "\(d.live) live"))
                        Text(w("\(d.failed) failed", "\(d.failed) fehlgeschlagen")).foregroundStyle(d.failed > 0 ? Color.red : Color.secondary)
                    } else {
                        Text(w("Deploys unknown", "Deploys unbekannt")).foregroundStyle(.secondary)
                    }
                    Text(w("\(s.building) building", "\(s.building) bauen")).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .configurationDisplayName(galleryWords("Today", "Heute"))
        .description(galleryWords("Today's deploys from your Mac.", "Die Deploys von heute, vom Mac."))
        .supportedFamilies([.systemSmall])
    }
}

struct PhoneSessionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.sessions", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let c = s.today?.current(at: entry.date)?.sessions
                let value: String = if let c, let waiting = c.waiting, let running = c.running {
                    w("\(waiting) waiting · \(running) running", "\(waiting) warten · \(running) laufen")
                } else { w("unknown", "unbekannt") }
                Fact(symbol: "bubble.left", title: w("Claude sessions", "Claude-Sitzungen"), value: value)
            }
        }
        .configurationDisplayName(galleryWords("Claude sessions", "Claude-Sitzungen"))
        .description(galleryWords("Sessions on your Mac that wait or run.", "Sitzungen auf dem Mac, die warten oder laufen."))
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.week", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                if let days = s.week, let top = days.max(), top > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w("\(days.reduce(0, +)) deploys in 7 days", "\(days.reduce(0, +)) Deploys in 7 Tagen")).font(.caption2)
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(Array(days.enumerated()), id: \.offset) { _, n in
                                RoundedRectangle(cornerRadius: 1).frame(height: max(2, 30 * CGFloat(n) / CGFloat(top)))
                            }
                        }
                        .widgetAccentable().accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Fact(symbol: "chart.bar", title: w("Week", "Woche"), value: w("no deploys known", "keine Deploys bekannt"))
                }
            }
        }
        .configurationDisplayName(galleryWords("Week", "Woche"))
        .description(galleryWords("Deploys a day over the last week.", "Deploys pro Tag der letzten Woche."))
        .supportedFamilies([.accessoryRectangular])
    }
}

/// The most urgent state first; unknown is never green.
private struct LightSign {
    let symbol: String, color: Color, word: String

    init(_ s: DeploySnapshot, at date: Date, _ w: Words) {
        if s.failed > 0 {
            (symbol, color, word) = ("xmark.octagon.fill", .red, w.n(s.failed, ("failed", "Fehler"), ("failed", "Fehler")))
        } else if s.isStale(at: date) || !s.allRead {
            (symbol, color, word) = ("questionmark.circle.fill", .gray, w("Unknown", "Unbekannt"))
        } else if s.building > 0 {
            (symbol, color, word) = ("hammer.fill", .orange, w("Building", "Baut"))
        } else if s.waitingProjects > 0 {
            (symbol, color, word) = ("arrow.up.circle.fill", .yellow, w.n(s.waitingProjects, ("waits", "wartet"), ("wait", "warten")))
        } else {
            (symbol, color, word) = ("checkmark.circle.fill", .green, w("All live", "Alles live"))
        }
    }
}

/// Big enough for StandBy across the room; shape and word differ, not only the colour (night mode tints it red).
struct LightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.deploycenter.ios.light", provider: Provider()) { entry in
            Framed(entry: entry) { s, w in
                let light = LightSign(s, at: entry.date, w)
                VStack(spacing: 6) {
                    Image(systemName: light.symbol).resizable().scaledToFit().foregroundStyle(light.color).widgetAccentable()
                    Text(light.word).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .configurationDisplayName(galleryWords("Traffic light", "Ampel"))
        .description(galleryWords("One big sign for all projects.", "Ein großes Zeichen für alle Projekte."))
        .supportedFamilies([.systemSmall])
    }
}
#endif
