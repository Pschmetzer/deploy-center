// The summary above the list, and one row.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct Summary: View {
    @ObservedObject var store: PhoneStore
    /// The filter that is on: its number is marked.
    var active = ProjectList.Scope.all
    /// Projects hidden on this iPhone: not counted, so a number matches the list it filters (IDEEN-74 ui 187).
    var hidden: Set<String> = []
    /// The PR number's own filter (`is:pr`) is on (ui 170, 171).
    var prsActive = false
    /// A tap on the PR number shows the projects with waiting pull requests; a second tap shows all again.
    var onPRs: () -> Void = {}
    /// A tap on a number filters the list to it; a second tap shows all again.
    var onPick: (ProjectList.Scope) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let c = SummaryCounts(store.projects, hidden: hidden)
        Group {
            if let good = c.allGood {
                // Four zeros say nothing: one good line instead (ui 188).
                Label(good, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.successText)
            } else {
                numbers(c)
            }
        }
        .padding(.vertical, 4)
        // The block can be skipped as a whole with VoiceOver (ui 181).
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Summary", "Übersicht"))
        // A filter change is felt (ui 182).
        .sensoryFeedback(.selection, trigger: active) { _, _ in Haptics.on }
        .sensoryFeedback(.selection, trigger: prsActive) { _, _ in Haptics.on }
        .animation(reduceMotion ? nil : .default, value: c)
    }

    @ViewBuilder private func numbers(_ c: SummaryCounts) -> some View {
        let style = AdaptiveLayout.summary(AdaptiveLayout.TextScale(size))
        let inline = style == .column
        // Failed first: the eye lands on what is urgent (ui 179). Every colour is a checked one (ui 174–176).
        let failed = pick(.failed, Stat(value: c.failed, label: L("failed", "Fehler"), tint: Color.errorText, symbol: c.failed > 0 ? "xmark.octagon.fill" : nil,
                                        inline: inline, marked: active == .failed), said: SummaryWords.said(c.failed, .failed), marked: active == .failed, rows: shown(\.failed))
        let building = pick(.building, Stat(value: c.building, label: L("building", c.building == 1 ? "baut" : "bauen"), tint: Color.activeText, inline: inline,
                                            marked: active == .building), said: SummaryWords.said(c.building, .building), marked: active == .building, rows: shown(\.building))
        let projects = pick(.waiting, Stat(value: c.waiting, label: c.waiting == 1 ? L("project waiting", "Projekt wartet") : L("projects waiting", "Projekte warten"), tint: .primary,
                                           inline: inline, marked: active == .waiting), said: SummaryWords.said(c.waiting, .waiting), marked: active == .waiting,
                            rows: shown { $0.group == .waiting })
        let prs = prButton(c)
        switch style {
        case .column:
            // One column, number and word side by side: half the height at AX5 (ui 178).
            VStack(alignment: .leading, spacing: 10) { failed; building; projects; prs }
        case .grid:
            Grid(verticalSpacing: 12) { GridRow { failed; building }; GridRow { projects; prs } }
        case .row:
            // A narrow sidebar or Slide Over gets the grid instead of squeezed words (ui 189, 190).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    failed; Divider().frame(height: 28); building; Divider().frame(height: 28); projects; Divider().frame(height: 28); prs
                }
                Grid(verticalSpacing: 12) { GridRow { failed; building }; GridRow { projects; prs } }
            }
        }
    }

    /// Projects behind a number (not hidden), for "Share these projects" (ui 193).
    private func shown(_ match: (PhoneProject) -> Bool) -> [PhoneProject] {
        store.projects.filter { !hidden.contains($0.key) && match($0) }
    }

    private func prButton(_ c: SummaryCounts) -> some View {
        let words = c.prs == 1 ? L("PR waiting", "PR wartet") : L("PRs waiting", "PRs warten")
        return button(Stat(value: c.prs, label: words, tint: .primary, inline: AdaptiveLayout.summary(AdaptiveLayout.TextScale(size)) == .column, marked: prsActive),
                      said: SummaryWords.said(c.prs, .prs), marked: prsActive, empty: c.prs == 0, rows: shown { ($0.pendingPRs ?? 0) > 0 && $0.group == .waiting },
                      action: onPRs)
    }

    private func pick(_ scope: ProjectList.Scope, _ stat: Stat, said: String, marked: Bool, rows: [PhoneProject]) -> some View {
        button(stat, said: said, marked: marked, empty: stat.value == 0, rows: rows) { onPick(scope) }
    }

    private func button(_ stat: Stat, said: String, marked: Bool, empty: Bool, rows: [PhoneProject], action: @escaping () -> Void) -> some View {
        // Each number is a button of its own; VoiceOver reads it with its word.
        Button(action: action) {
            stat.padding(.vertical, 2)
                // At least 44 pt high, also at the smallest text size (ui 184).
                .frame(minHeight: 44)
                .background(marked ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
                // The marked number has an accent frame too: the grey alone is faint in dark mode (ui 183).
                .overlay { if marked { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A zero filters to an empty list: off, unless it is the filter in use (ui 173).
        .disabled(empty && !marked)
        .accessibilityLabel(said)
        .accessibilityAddTraits(marked ? .isSelected : [])
        .accessibilityHint(marked ? L("Removes the filter", "Hebt den Filter auf") : L("Shows only these projects", "Zeigt nur diese Projekte"))
        // A quick report of what is behind a number (ui 193).
        .contextMenu {
            if !rows.isEmpty {
                ShareLink(item: ListMarkdown.text(rows)) { Label(L("Share these projects", "Diese Projekte teilen"), systemImage: "square.and.arrow.up") }
            }
        }
    }
}

struct Stat: View {
    let value: Int, label: String, tint: Color
    /// Beside a failure count: not told by colour alone (ui 177).
    var symbol: String?
    /// Number and word in one line, left-aligned (the one-column layout at accessibility sizes, ui 178, 199).
    var inline = false
    /// The filter in use: the word in full contrast on the grey mark (ui 197).
    var marked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8)) : AnyLayout(VStackLayout(spacing: 2))
        layout {
            HStack(spacing: 3) {
                if let s = symbol { Image(systemName: s).font(.footnote.weight(.bold)).foregroundStyle(tint).accessibilityHidden(true) }
                Text(StatNumber.text(value)).font(.title2.weight(.bold).monospacedDigit())
                    // Zero is no news: grey (ui 173).
                    .foregroundStyle(value == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
                    // The number stops growing at AX3; the word below goes on (ui 201).
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    // A new number rolls in after a reload (ui 194).
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(value)))
            }
            Text(label).font(.caption2).foregroundStyle(marked ? .primary : .secondary).lineLimit(2)
                .multilineTextAlignment(inline ? .leading : .center)
                .minimumScaleFactor(0.85).allowsTightening(true)
        }
        .frame(maxWidth: .infinity, alignment: inline ? .leading : .center)
        // Reads as one element wherever it is used (ui 200).
        .accessibilityElement(children: .combine)
    }
}

extension PhoneProject {
    /// The symbol says the same as the words: paused, never deployed and a canceled last build are not a green tick (IDEEN-74 ui 202–204).
    var icon: String {
        building ? "hammer.fill" : failed ? "xmark.octagon.fill" : changed ? "arrow.up.circle.fill"
            : neverDeployed ? "circle.dashed" : paused ? "pause.circle"
            : unknown ? "questionmark.circle" : foreignRepo || noGitSource ? "minus.circle" : canceled ? "checkmark.circle" : "checkmark.circle.fill"
    }
    /// Colours that keep 3:1 against the background as symbols (WCAG 1.4.11, ui 205).
    var tint: Color {
        building ? Color.activeText : failed ? Color.errorText : changed || neverDeployed ? .accentColor : paused ? .secondary
            : unknown ? Color.warningText : foreignRepo || noGitSource ? .secondary : Color.successText
    }
    var stateText: String {
        if building { return L("building", "baut") }
        if failed { return latestState.map(Self.stateWord) ?? L("failed", "fehlgeschlagen") }
        // Before `changed`: after a force push the compare fails and the count is unknown, not 0.
        if rewritten && changed { return L("history rewritten (force push) · count unknown", "Verlauf neu geschrieben (Force-Push) · Anzahl unbekannt") }
        if changed {
            let prs = (pendingPRs ?? 0) > 0 ? plural(pendingPRs!, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast) + " · " : ""
            guard let n = pendingCommits else { return prs + L("waiting · count unknown", "wartet · Anzahl unbekannt") }
            return prs + (n == 1 ? L("1 commit waiting", "1 Commit wartet") : L("\(n) commits waiting", "\(n) Commits warten"))
        }
        if neverDeployed { return L("never deployed", "noch nie deployt") }
        if paused { return L("paused", "pausiert") }
        if rewritten { return L("history rewritten (force push)", "Verlauf neu geschrieben (Force-Push)") }
        if let h = otherHost { return L("on \(h) · not checked here", "auf \(h) · hier nicht geprüft") }
        if unknown { return L("state unknown · pull to reload", "Stand unbekannt · zum Neuladen ziehen") }
        if noGitSource { return L("no Git source · can't deploy here", "keine Git-Quelle · hier nicht deploybar") }
        if canceled { return L("up to date · last build canceled", "aktuell · letzter Build abgebrochen") }
        return L("up to date", "aktuell")
    }

    /// What goes live, for the confirmation: the newest commit, how much waits, and what it costs.
    var deploySummary: String {
        let sha = headSha.map { " (\($0.prefix(7)))" } ?? ""
        var s = headMsg.map { L("\"\($0)\"\(sha) ", "„\($0)“\(sha) ") } ?? ""
        if let n = pendingCommits, n > 0 {
            s += L("and \(plural(n, ("commit", "Commit"), ("commits", "Commits"))) in all", "und insgesamt \(plural(n, ("commit", "Commit"), ("commits", "Commits")))")
            if let k = pendingPRs, k > 0 { s += L(" from \(plural(k, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast))", " aus \(plural(k, ("PR", "PR"), ("PRs", "PRs"), atLeast: prsAtLeast))") }
            s += " "
        }
        let branch = branch ?? L("the connected branch", "dem verbundenen Branch")
        let what = s.isEmpty ? L("The newest commit of \(branch) ", "Der neueste Commit von \(branch) ") : s
        var out = what + L("goes live on \(provider.rawValue). This can cost build minutes.", "geht auf \(provider.rawValue) live. Das kann Build-Minuten kosten.")
        if let t = latestAt { out += L(" Last deploy \(relative(t)).", " Letzter Deploy \(relative(t)).") }
        if let u = DeployPlan.usualTime(HistoryCache.load(key)) { out += " " + u }
        return ([out] + RiskHint.hints(titles: pendingTitles ?? [], pending: pendingCommits, info: pendingInfo).map(\.text) + [HistoryInsight.timeHint()].compactMap { $0 } + DeployWarnings.lines(self)).joined(separator: "\n")
    }
}

struct Row: View {
    let p: PhoneProject
    let running: String?
    /// Waits for the same commits as this project, shown above it (same repository): its name (IDEEN-74 ui 227).
    var sameAs: String?
    /// Its host could not be read just now: the row shows the last state (ui 34).
    var stale = false
    /// Hidden on this iPhone until then, shown because a search found it (ui 36).
    var hiddenUntil: Date?
    /// Handed in by the list (one setting read there, not one per row); the selection sheet is always compact.
    var density = RowDensity.comfortable
    /// Some projects are on another host: the compact row names the host with a letter.
    var showHost = false
    /// The row opens the project (not so in the selection sheet).
    var opens = true
    @ScaledMetric(relativeTo: .title3) private var iconWidth = 24.0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.textScale) private var scale
    /// Dark enough for white letters (4.5:1).
    private static let palette: [Color] = [
        Color(red: 0.25, green: 0.28, blue: 0.62), Color(red: 0.0, green: 0.42, blue: 0.45), Color(red: 0.45, green: 0.30, blue: 0.18),
        Color(red: 0.45, green: 0.25, blue: 0.60), Color(red: 0.70, green: 0.15, blue: 0.40), Color(red: 0.0, green: 0.38, blue: 0.60),
        Color(red: 0.12, green: 0.45, blue: 0.25), Color(red: 0.62, green: 0.30, blue: 0.0)]
    /// iPad, room enough: the age stands right as its own column instead of in the line.
    private var ageColumn: Bool { sizeClass == .regular && AdaptiveLayout.timeBesideName(scale) }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let r = running {
                // No time here: the last deploy's time is from before this run started.
                ProgressView().frame(width: iconWidth).accessibilityLabel(PhoneProject.stateWord(r))
            } else {
                Image(systemName: p.icon).foregroundStyle(p.tint).font(.title3).frame(width: iconWidth).accessibilityHidden(true)
            }
            if density == .comfortable {
                Text(Avatar.letter(p.shownName)).font(.caption.weight(.bold)).foregroundStyle(.white)
                    .frame(width: iconWidth, height: iconWidth)
                    .background(Self.palette[Avatar.colorIndex(p.key)], in: Circle()).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(p.shownName).font(.body.weight(.semibold))
                    if stale {
                        Image(systemName: "clock.badge.exclamationmark").font(.caption).foregroundStyle(Color.warningText)
                            .accessibilityLabel(L("last known state", "letzter bekannter Stand"))
                    }
                    if let h = hiddenUntil {
                        Image(systemName: "moon.zzz").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(L("hidden until \(Self.until(h))", "ausgeblendet bis \(Self.until(h))"))
                    }
                }
                if density == .comfortable {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                } else if p.building || p.failed {
                    // Compact stays compact: the longer line of a failed or building row in two lines at most.
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(line)
                } else {
                    Text(p.stateText).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(p.stateText)
                }
                if density == .comfortable, let d = DomainChip.text(p.shownDomain) {
                    Label(d, systemImage: "link").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
                if let other = sameAs {
                    Label(L("Same changes as \(other)", "Gleiche Änderungen wie \(other)"), systemImage: "equal.circle").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if ageColumn, let t = ageDate {
                Spacer(minLength: 8)
                Text(relative(t)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if density == .compact && showHost {
                if !ageColumn { Spacer(minLength: 8) }
                Text(String(p.provider.rawValue.prefix(1))).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityLabel(p.provider.rawValue)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(hiddenUntil.map { (t: Date) -> String in
            let time = t.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
            return L("hidden until \(time)", "ausgeblendet bis \(time)")
        } ?? "")
        .accessibilityHint(opens ? L("Opens the project", "Öffnet das Projekt") : "")
    }
    /// When the state began: the failed or running build, or the oldest waiting commit.
    private var ageDate: Date? {
        guard running == nil else { return nil }
        if p.building || p.failed { return p.latestAt }
        return p.changed ? p.oldestPendingAt : nil
    }
    /// "18:00" today, "Mon 07:00" on another day.
    static func until(_ d: Date) -> String {
        let style = Calendar.current.isDateInToday(d) ? Date.FormatStyle(date: .omitted, time: .shortened)
                                                       : Date.FormatStyle(date: .omitted, time: .shortened).weekday(.abbreviated)
        return d.formatted(style.locale(appLocale))
    }
    /// How long it has been so: since the failed or running build started, or how old the oldest waiting commit is.
    private var age: String {
        guard running == nil, !ageColumn else { return "" }
        if p.building || p.failed { return p.latestAt.map { " · " + relative($0) } ?? "" }
        return p.changed ? p.oldestPendingAt.map { " · " + L("oldest change ", "älteste Änderung ") + relative($0) } ?? "" : ""
    }
    private var line: String {
        let state = running.map(PhoneProject.runningText) ?? p.stateText
        // Auto-deploy on means every push builds: the cost this app is about.
        return state + age + " · " + p.provider.rawValue + (p.autoDeploy ? " · " + (p.provider == .vercel ? L("builds on push", "baut bei Push") : L("builds on push", "baut bei Push")) : "")
    }
}
