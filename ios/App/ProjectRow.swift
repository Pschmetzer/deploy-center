// The summary above the list, and one row.

import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct Summary: View {
    @ObservedObject var store: PhoneStore
    /// The filter that is on: its number is marked.
    var active = ProjectList.Scope.all
    /// A tap on a number filters the list to it; a second tap shows all again.
    var onPick: (ProjectList.Scope) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let n = store.waitingPRs, w = store.waiting.count
        let prWords = n == 1 ? L("PR waiting", "PR wartet") : L("PRs waiting", "PRs warten")
        let prs = pick(.waiting, Stat(value: n, label: prWords, tint: .accentColor), said: "\(n) \(prWords)", marked: false)
        // "3 projects" alone does not say what they do: VoiceOver hears that they wait.
        let projects = pick(.waiting, Stat(value: w, label: w == 1 ? L("project waiting", "Projekt wartet") : L("projects waiting", "Projekte warten"), tint: .primary),
                            said: w == 1 ? L("1 project waiting", "1 Projekt wartet") : L("\(w) projects waiting", "\(w) Projekte warten"), marked: active == .waiting)
        let nb = store.projects.filter(\.building).count, nf = store.projects.filter(\.failed).count
        let buildWord = L("building", nb == 1 ? "baut" : "bauen")
        let building = pick(.building, Stat(value: nb, label: buildWord, tint: .blue), said: "\(nb) \(buildWord)", marked: active == .building)
        let failed = pick(.failed, Stat(value: nf, label: L("failed", "Fehler"), tint: .red), said: "\(nf) " + L("failed", "Fehler"), marked: active == .failed)
        Group {
            // The steps are AdaptiveLayout.summary's (checked in ios/Tests).
            switch AdaptiveLayout.summary(AdaptiveLayout.TextScale(size)) {
            case .column:
                // One column: at accessibility sizes even two stats side by side do not fit (IDEEN-12 C46).
                VStack(alignment: .leading, spacing: 10) { prs; projects; building; failed }
            case .grid:
                Grid(verticalSpacing: 12) { GridRow { prs; projects }; GridRow { building; failed } }
            case .row:
                HStack(spacing: 0) { prs; projects; building; failed }
            }
        }
        .padding(.vertical, 4)
    }

    private func pick(_ scope: ProjectList.Scope, _ stat: Stat, said: String, marked: Bool) -> some View {
        // Each number is a button of its own; VoiceOver reads it with its word.
        Button { onPick(scope) } label: {
            stat.padding(.vertical, 2)
                .background(marked ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(said)
        .accessibilityAddTraits(marked ? .isSelected : [])
        .accessibilityHint(marked ? L("Removes the filter", "Hebt den Filter auf") : L("Shows only these projects", "Zeigt nur diese Projekte"))
    }
}

struct Stat: View {
    let value: Int, label: String, tint: Color
    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.title2.weight(.bold).monospacedDigit()).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
    }
}

extension PhoneProject {
    /// A paused or never deployed project gets no green check: nothing of it is live (IDEEN-74 ui, bugs).
    var icon: String {
        building ? "hammer.fill" : failed ? "xmark.octagon.fill" : changed ? "arrow.up.circle.fill"
            : neverDeployed ? "circle.dashed" : paused ? "pause.circle"
            : unknown ? "questionmark.circle" : foreignRepo || noGitSource ? "minus.circle" : "checkmark.circle.fill"
    }
    var tint: Color {
        building ? .blue : failed ? .red : changed ? .accentColor : neverDeployed || paused ? .secondary
            : unknown ? .orange : foreignRepo || noGitSource ? .secondary : .green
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
