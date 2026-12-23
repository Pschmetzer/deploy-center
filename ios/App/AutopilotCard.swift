// Deploy Center for iPhone — The Mac's autopilot on the list: open pull requests, merged today, what went live
// today, speed mode, disk and the Claude limit. From the iPhone link (iCloud Keychain); shows only, starts nothing.
// The numbers, warnings and age levels are in AutopilotFacts and AutopilotAge (CardRules.swift, IDEEN-74 B 1010-1033).

import SwiftUI

struct AutopilotCard: View {
    @ObservedObject var store: PhoneStore
    /// A tap on "open PRs": the list filters to projects with pull requests waiting.
    var showPRs: () -> Void = {}
    /// A state older than this says nothing any more.
    static let staleAfter = AutopilotAge.staleAfter
    @AppStorage("autopilotCollapsed") private var collapsed = false
    @State private var details = false

    var body: some View {
        if !store.demo, !store.ignoreLink, let s = store.autopilot {
            // "5 minutes ago" and the age colour move on by themselves.
            TimelineView(.periodic(from: .now, by: 60)) { ctx in card(s, now: ctx.date) }
                .sheet(isPresented: $details) { AutopilotDetail(state: s, live: AutopilotFacts.liveToday(store.projects)) }
        }
    }

    @ViewBuilder private func card(_ s: PhoneLink.AutopilotState, now: Date) -> some View {
        let level = AutopilotAge.level(at: s.at, now: now)
        if level == .stale {
            // The link has gone quiet: say so instead of hiding the card without a word.
            Label(AutopilotAge.unseen(at: s.at, mac: s.mac, now: now), systemImage: "desktopcomputer")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            let a = s.autopilot
            let tiles = AutopilotFacts.tiles(a, live: AutopilotFacts.liveToday(store.projects, now: now), now: now)
            let warnings = AutopilotFacts.warnings(a)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    // Speed off is no fault: a grey bolt, not a crossed-out one.
                    Label { Text(L("Autopilot", "Autopilot")) } icon: {
                        Image(systemName: "bolt.fill").foregroundStyle(a.speedOn == true ? Color.accentColor : Color.secondary)
                    }
                    .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if collapsed, !warnings.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText)
                            .accessibilityLabel(plural(warnings.count, ("warning", "Warnung"), ("warnings", "Warnungen")))
                    }
                    Spacer()
                    Button { details = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel(L("Autopilot details", "Autopilot-Details"))
                    Button { withAnimation { collapsed.toggle() } } label: { Image(systemName: collapsed ? "chevron.down" : "chevron.up") }
                        .accessibilityLabel(collapsed ? L("Show the autopilot", "Autopilot aufklappen") : L("Hide the autopilot", "Autopilot einklappen"))
                }
                .buttonStyle(.borderless)
                // How busy the Mac is; a red one stays visible in the collapsed card.
                if let m = a.mac?.sent(s.at), !collapsed || m.levelNow(now) == "red" { macRow(m, now: now) }
                if !collapsed {
                    // Problems first.
                    ForEach(Array(warnings.enumerated()), id: \.offset) { _, w in
                        Label(AutopilotFacts.text(w, now: now), systemImage: AutopilotFacts.symbol(w)).font(.footnote)
                            .foregroundStyle(w.urgent ? Color.errorText : Color.warningText)
                    }
                    if !tiles.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 8) { ForEach(tiles, id: \.word) { tile($0) } }
                            VStack(alignment: .leading, spacing: 6) { ForEach(tiles, id: \.word) { tile($0) } }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AutopilotFacts.spoken(tiles))
                        .accessibilityAction(named: L("Show projects with pull requests", "Projekte mit Pull Requests zeigen")) { showPRs() }
                    }
                    if let on = a.speedOn {
                        Text(on ? L("Speed mode on", "Speed-Modus an") + ": " + AutopilotFacts.speedExplained : L("Speed mode off", "Speed-Modus aus"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(AutopilotAge.source(s.mac) + relative(s.at) + (level == .old ? L(" (old)", " (alt)") : ""))
                        .font(.footnote).foregroundStyle(level == .old ? Color.warningText : Color.secondary)
                }
            }
        }
    }

    /// "Mac is red, 4 checks waiting" with the level's shape; "Mac not heard from" once the state is old.
    private func macRow(_ m: DeploySnapshot.MacState, now: Date) -> some View {
        let level = m.levelNow(now)
        let tint: Color = level == "red" ? .red : level == "yellow" ? .yellow : level == "green" ? .green : .secondary
        return Label { Text(m.line(Words(german: appLanguage == "de"), now: now)) } icon: { Image(systemName: m.symbol(now)).foregroundStyle(tint).accessibilityHidden(true) }
            .font(.footnote.weight(level == "red" ? .semibold : .regular))
    }

    /// A number big, its word small; "open PRs" leads to the list's filter.
    @ViewBuilder private func tile(_ t: AutopilotFacts.Tile) -> some View {
        let face = VStack(alignment: .leading, spacing: 0) {
            Text("\(t.count)").font(.title3.weight(.semibold)).monospacedDigit()
            Text(t.word).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        if t.kind == .openPRs {
            Button(action: showPRs) { face }.buttonStyle(.borderless).foregroundStyle(.primary)
        } else {
            face
        }
    }
}

/// Every value the Mac sent, with its time: the card has room for the important ones only.
struct AutopilotDetail: View {
    let state: PhoneLink.AutopilotState
    let live: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let a = state.autopilot
        NavigationStack {
            List {
                Section {
                    row(L("Speed mode", "Speed-Modus"), a.speedOn.map { $0 ? L("on", "an") : L("off", "aus") })
                    row(L("Speed mode running", "Speed-Modus läuft"), a.speedActive.map { $0 ? L("yes", "ja") : L("no", "nein") })
                } footer: { Text(AutopilotFacts.speedExplained) }
                Section(L("Pull requests", "Pull Requests")) {
                    row(L("Open", "Offen"), a.openPRs.map(String.init))
                    row(L("With merge conflicts", "Mit Merge-Konflikten"), a.conflicts.map(String.init))
                    row(L("Merged today", "Heute gemergt"), a.mergedToday(at: Date()).map(String.init))
                    if let t = a.trend, let lo = t.min(), let hi = t.max() { row(L("Last 24 hours", "Letzte 24 Stunden"), "\(lo)–\(hi)") }
                }
                Section(L("Today", "Heute")) { row(L("Went live", "Live gegangen"), String(live)) }
                Section(L("Mac", "Mac")) {
                    row(L("Load", "Last"), a.mac?.sent(state.at).line(Words(german: appLanguage == "de"), now: Date()))
                    row(L("Free storage", "Freier Speicher"), a.diskFreeGB.map { "\($0) GB" })
                    row(L("Storage full in", "Speicher voll in"), a.diskFullInDays.map { plural($0, ("day", "Tag"), ("days", "Tagen")) })
                    row(L("Claude limit", "Claude-Limit"), a.claudeLimited.map { $0 ? L("reached", "erreicht") : L("not reached", "nicht erreicht") })
                    if a.claudeLimited == true, let r = a.claudeResetsAt { row(L("Resets", "Wieder frei"), StatusCardText.stamp(r, now: Date(), calendar: .current, locale: appLocale)) }
                    if let n = a.risks?.count, n > 0 { row(L("Risky projects", "Riskante Projekte"), String(n)) }
                }
                Section {
                    row(L("Sent", "Gesendet"), state.at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                    if let m = state.mac, !m.isEmpty { row(L("From", "Von"), m) }
                } footer: { Text(L("Shows only; nothing here starts a merge or a deploy.", "Nur Anzeige; hier startet nichts einen Merge oder Deploy.")) }
            }
            .navigationTitle(L("Autopilot", "Autopilot")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
        }
    }

    /// Unknown stays "–", never 0.
    private func row(_ label: String, _ value: String?) -> some View {
        LabeledContent(label, value: value ?? "–")
    }
}
