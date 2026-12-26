// Deploy Center — One project row of the main window, its chips, and the allowance banner.

import SwiftUI
import AppKit

struct Row: View {
    let item: Item
    /// Under "All": a small platform name after the key figure.
    var showPlatform = false
    /// An earlier row of the repo header shows the same commits and PRs: say so, do not repeat the numbers.
    var sharedChanges = false
    var deployedBy: String? = nil   // only where more than one person deploys: `teamDeployer`
    var cost: Double? = nil
    var perBuild: Double? = nil
    var pinned = false
    var note: String? = nil
    var showDetails: (() -> Void)? = nil
    var showLog: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    var onRetry: (() -> Void)? = nil
    /// Observer mode: nothing is ticked, there is no deploy to tick for.
    var readOnly = false
    var usualMinutes: Int? = nil
    var queueText: String? = nil
    /// "Why is this waiting?" (WaitReason), only for a row that waits.
    var waitWhy: String? = nil
    /// The button that lifts that reason (`Store.waitFix`).
    var waitFix: (title: String, run: () -> Void)? = nil
    /// A queued frontend that waits for its backend: "Show <backend> first" jumps to that row.
    var blocker: Item? = nil
    var onShowBlocker: (() -> Void)? = nil
    /// The error of a failed deploy from an earlier run (the journal), when the row shows a failure
    /// but this run has no message of its own (`Row.earlierError`).
    var earlierError: String? = nil
    /// Hover on a waiting row: who pushed, when, how many files (loaded when asked).
    var loadHover: (() async -> [String])? = nil
    /// "Link repo …" on a project the platform has no Git source for.
    var onLinkRepo: (() -> Void)? = nil
    @State private var hoverLines: [String] = []
    @State private var showHover = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var overPopover = false
    /// After the popover was closed, no row opens one again until this time: a tall popover
    /// leaves the pointer over another row, which would open the next one at once.
    @MainActor static var hoverQuietUntil = Date.distantPast
    var search = ""
    var autofix: RowAutofix? = nil
    var autofixFire: AutofixReport.Fire? = nil
    var allowedUntil: Date? = nil
    var autofixBusy = false
    var onAutofix: (() -> Void)? = nil
    var onDeployMerged: (() -> Void)? = nil
    var onPromote: (() -> Void)? = nil
    @State private var confirmingPromote = false
    var onUnpause: (() -> Void)? = nil
    /// Variables changed since the live deploy (EnvChanged): "Redeploy …" opens the deploy question.
    var onRedeploy: (() -> Void)? = nil
    @State private var confirmingUnpause = false
    var onDismissAutofix: (() -> Void)? = nil
    /// The first commit at which main stopped building (preview builds after merges).
    var mainRedSince: String? = nil
    var colorTag: String? = nil
    /// Commits came in since the app was last left (`SeenHeads`).
    var unread = false
    /// The person's own symbol instead of the site's logo.
    var symbol: String? = nil
    /// The last build took this many percent longer than usual.
    var slower: Int? = nil
    var slowerTimes: (last: Int, usual: Int)? = nil
    let toggle: () -> Void
    /// Settings → General: one line per project (FEA-130).
    @AppStorage("compactRows") private var compact = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var noColour

    static func progress(seconds: Int, usualMinutes: Int) -> Double {
        min(max(Double(seconds) / Double(max(1, usualMinutes) * 60), 0), 0.95)
    }

    /// The colours of the row menu's "Colour" (ProjectColor).
    static func tagColor(_ name: String) -> Color { ProjectColor(name: name).color }
    static func tagName(_ name: String) -> String { ProjectColor(name: name).label }

    /// How the search finds a text and how the row marks it: one rule for both, so a row the list
    /// keeps always shows why (any case, and "uber" finds "Über").
    static let matchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    /// "5:03", from an hour on "2:05:03".
    static func clock(_ secs: Int) -> String {
        secs < 3600 ? String(format: "%d:%02d", secs / 60, secs % 60) : String(format: "%d:%02d:%02d", secs / 3600, secs / 60 % 60, secs % 60)
    }
    static func matches(_ text: String, _ search: String) -> Bool {
        !search.isEmpty && text.range(of: search, options: matchOptions) != nil
    }

    /// The part of a text that matches the search, marked.
    private func highlighted(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        // The whole text first; with several words, the first one found here.
        guard !search.isEmpty, let r = a.range(of: search, options: Self.matchOptions)
            ?? search.split(separator: " ").lazy.compactMap({ a.range(of: $0, options: Self.matchOptions) }).first else { return a }
        a[r].backgroundColor = .yellow.opacity(0.35)
        return a
    }

    var body: some View { forVoiceOver(layout) }

    /// The row's texts: under each other, or in the compact view side by side, one line per project.
    private var lines: AnyLayout {
        compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
    }

    private var layout: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                Image(systemName: item.selected ? "checkmark.square.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.selected ? Color.good : .secondary)   // a green square: the blue selection of the row does not hide it
                    .opacity(item.releasable ? 1 : 0.3)
            }
            .buttonStyle(.plain)
            .disabled(!item.releasable || item.state.isActive || readOnly)
            .opacity(readOnly ? 0 : 1)
            .accessibilityHidden(readOnly)
            .help(item.kind == "cron_job" ? L("Render has no deploy for cron jobs.", "Render hat für Cron-Jobs keinen Deploy.")
                  : !item.deployable ? L("Deploy Center cannot deploy this project (no Git source it can build from)",
                                       "Deploy Center kann dieses Projekt nicht deployen (keine Git-Quelle, aus der es bauen kann)")
                  : item.nothingNewer ? L("Nothing newer to put live. After a rollback, the newer version can be released again.",
                                          "Nichts Neueres zum Live-Stellen. Nach einem Zurückrollen lässt sich die neuere Version wieder veröffentlichen.")
                  : item.state.isActive ? L("A deploy is running", "Ein Deploy läuft gerade") : "")
            .accessibilityLabel(Demo.mask(item.name))
            .accessibilityValue(item.selected ? L("selected", "ausgewählt") : L("not selected", "nicht ausgewählt"))

            if let symbol {
                Text(symbol).font(.system(size: 24)).frame(width: 34, height: 34).accessibilityHidden(true)
            } else {
                Logo(domain: Demo.on ? nil : item.domain, name: Demo.mask(item.name), repo: Demo.on ? nil : item.repo)
            }

            // "3 minutes ago" is kept fresh by one timer around the whole list, not one per row.
            lines {
                HStack(spacing: 6) {
                    if pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true) }  // "pinned" is in `spoken`
                    // The ring keeps yellow visible on white; the tooltip names the colour.
                    if let c = colorTag { Circle().fill(Self.tagColor(c)).overlay(Circle().strokeBorder(Color.primary.opacity(0.4), lineWidth: 0.5)).frame(width: 8, height: 8).help(Self.tagName(c)).accessibilityHidden(true) }
                    Text(Demo.on ? AttributedString(Demo.mask(item.name)) : highlighted(item.name)).font(.body.weight(.medium))
                        .lineLimit(1).truncationMode(.middle).help(Demo.mask(item.name))
                    if unread {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                            .help(L("New commits since you last looked", "Neue Commits seit dem letzten Hinsehen"))
                            .accessibilityLabel(L("new commits", "neue Commits"))
                    }
                    if let slower {
                        Text(L("build \(slower) % longer", "Build \(slower) % länger")).font(.caption2).foregroundStyle(Color.warningText)
                            .help((slowerTimes.map { L("Last build \($0.last) min, usually \($0.usual) min (median of the builds before it)", "Letzter Build \($0.last) min, sonst \($0.usual) min (Median der Builds davor)") }
                                  ?? L("The last build took longer than the builds before it usually did", "Der letzte Build dauerte länger als die Builds davor üblicherweise"))
                                  + (Demo.on ? "" : (Journal.recordsNow()["\(item.platform.rawValue)/\(item.name)"]?.slowHint.map { "\n" + $0 } ?? "")))
                    }
                    // Only red is shown in the row; yellow and the reasons are in the details.
                    if item.hasNewCommits, let r = item.risk, r.isRed {
                        // A shape and a word: a bare red dot looks like a colour tag and explains nothing.
                        Label(Self.riskWord(r), systemImage: Self.riskSymbol(r))
                            .font(.caption2).foregroundStyle(Color.dangerText)
                            .help(L("Risky to ship: ", "Riskant zum Ausliefern: ") + r.reasons.filter { $0.level == "red" }.map(r.text).joined(separator: "; "))
                            .accessibilityHidden(true)   // said in `spoken`
                    }
                    if item.selected, item.tickedByFix, !readOnly { FixTickChip(untick: toggle) }
                    if item.hasNewCommits, item.risk?.docsOnly == true {
                        Label(L("docs only", "nur Doku"), systemImage: "doc.text")
                            .font(.caption2).foregroundStyle(.secondary)
                            .help(L("Only docs files are waiting (.md, .rst, .adoc or a docs/ folder). Unless your site shows them, this deploy can wait for the next code change.",
                                    "Es warten nur Doku-Dateien (.md, .rst, .adoc oder ein docs/-Ordner). Zeigt deine Seite sie nicht an, kann dieser Deploy bis zur nächsten Code-Änderung warten."))
                    }
                    if let repo = item.repo { CodexRowBadge(repo: repo) }
                    if let d = item.domain, let u = item.link.flatMap(URL.init(string:)) {
                        Button { SafeLink.open(u) } label: { Text(Demo.on ? AttributedString(Demo.mask(d)) : highlighted(d)).font(.caption).lineLimit(1).truncationMode(.middle) }
                            .buttonStyle(.link).help(L("Open site", "Seite öffnen") + " – " + Demo.mask(d) + L(" (right-click copies it)", " (Rechtsklick kopiert)"))
                            .contextMenu { Button(L("Copy the domain", "Domain kopieren")) { Pasteboard.copy(d) } }
                    }
                }
                // Found by its source only (repo, service type): show that line, so the hit has a reason.
                if !Demo.on, !search.isEmpty, !Self.matches(item.name, search), !Self.matches(item.domain ?? "", search),
                   Self.matches(item.detail, search) {
                    Text(highlighted(item.detail)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if let note { Label(note, systemImage: "note.text").font(.caption.italic()).foregroundStyle(.secondary).lineLimit(compact ? 1 : 2).help(note) }
                // One figure per row; the rest is in the tooltip and for VoiceOver.
                HStack(spacing: 6) {
                    keyFigure
                    if !Demo.on, let rec = Journal.recordsNow()["\(item.platform.rawValue)/\(item.name)"] {
                        if rec.showsBar { FailBar(record: rec) }
                        if let sha = rec.redSha, rec.redSince != nil, Self.keyFigure(item) == .failed {
                            Text(L("red since \(String(sha.prefix(7)))", "rot seit \(String(sha.prefix(7)))")).font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.warningText).lineLimit(1)
                                .help(L("The first failed build of the current streak (\(rec.redCount) in a row) was commit \(String(sha.prefix(7))).",
                                        "Der erste fehlgeschlagene Build der aktuellen Serie (\(rec.redCount) in Folge) war Commit \(String(sha.prefix(7)))."))
                        }
                    }
                    AgentChips(autofix: autofix, allowedUntil: allowedUntil, fire: autofixFire, busy: autofixBusy,
                               needsYou: needsYou, onFix: needsYou == nil ? onAutofix : nil, onDeployMerged: onDeployMerged,
                               onDismiss: onDismissAutofix)
                    if let mainRedSince {
                        Label(L("main is red since \(String(mainRedSince.prefix(7)))", "main ist rot seit \(String(mainRedSince.prefix(7)))"), systemImage: "xmark.octagon")
                            .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                            .help(L("The preview build of main fails. Production is not affected.", "Der Preview-Build von main schlägt fehl. Die Live-Seite ist nicht betroffen."))
                    }
                    EnvChangedNote(item: item, onRedeploy: onRedeploy)
                    if let r = item.rollout {
                        Label(r.text, systemImage: "chart.pie.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                            .help(L("Vercel Rolling Release: only this share of the visitors gets the new deploy. Advance it on the iPhone or at Vercel.",
                                    "Vercel Rolling Release: Nur dieser Anteil der Besucher bekommt den neuen Stand. Weiterschalten am iPhone oder bei Vercel."))
                            .accessibilityHidden(true)   // said with the row's other notes (gapTexts)
                    }
                    if item.paused {
                        Label(L("Paused", "Pausiert"), systemImage: "pause.circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                            .help(L("\(item.platform.rawValue) paused this project: its production serves nothing.", "\(item.platform.rawValue) hat dieses Projekt pausiert: Die Live-Seite liefert nichts aus."))
                        if onUnpause != nil {
                            Button(L("Resume …", "Fortsetzen …")) { confirmingUnpause = true }
                                .buttonStyle(.link).font(.caption)
                                .alert(L("Resume the project?", "Projekt fortsetzen?"), isPresented: $confirmingUnpause) {
                                    Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                                    Button(L("Resume", "Fortsetzen")) { onUnpause?() }
                                } message: {
                                    Text(L("\(Demo.mask(item.name)) serves its production again.", "\(Demo.mask(item.name)) liefert die Live-Seite wieder aus."))
                                }
                        }
                    }
                    if item.staged != nil {
                        Label(item.stagedTitle, systemImage: "pause.circle")
                            .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                            .help(item.stagedHelp)
                        if onPromote != nil {
                            Button(L("Promote …", "Live schalten …")) { confirmingPromote = true }
                                .buttonStyle(.link).font(.caption)
                                .alert(L("Put the finished build live?", "Den fertigen Build live schalten?"), isPresented: $confirmingPromote) {
                                    Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                                    Button(L("Promote", "Live schalten")) { onPromote?() }
                                } message: {
                                    Text(item.promoteQuestion)
                                }
                        }
                    }
                    // A list read only in part: a quiet mark, the reason in its tooltip.
                    let gaps = Self.gapTexts(item)
                    if !gaps.isEmpty {
                        // Not the circled "i": that one opens the details.
                        Image(systemName: "exclamationmark.circle").font(.caption2).foregroundStyle(.secondary)
                            .help(gaps.joined(separator: "\n"))
                            .accessibilityLabel(gaps.joined(separator: ". "))
                    }
                    if showPlatform {
                        Text("· " + item.platform.rawValue).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .help(moreText)
                if let w = waitWhy, item.hasNewCommits, item.notShipping {
                    HStack(spacing: 6) {
                        Label(w, systemImage: "pause.circle").font(.caption).foregroundStyle(.secondary).lineLimit(1).help(w)
                        if let f = waitFix { Button(f.title, action: f.run).buttonStyle(.link).font(.caption) }
                    }
                }
                reasonLine
            }
            .lineLimit(compact ? 1 : nil)

            Spacer()

            if let note = item.note, item.state == .idle {
                // From the platform, not one's own note (that one is italic, under the name): it says so.
                Text(item.platform.rawValue + ": " + note)
                    .font(.caption).lineLimit(1)
                    .help(L("Reported by \(item.platform.rawValue)", "Meldung von \(item.platform.rawValue)") + ": " + note)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(item.auto ? Color.orange.opacity(0.2) : Color.secondary.opacity(0.15)))
            }
            status
            if let showDetails {
                Button(action: showDetails) { Image(systemName: RowHints.infoWarns(item) ? "info.circle.fill" : "info.circle").hitArea() }
                    .buttonStyle(.borderless).foregroundStyle(RowHints.infoWarns(item) ? Color.warningText : Color.accentColor)
                    .help(L("Details: waiting commits, files, CI, open PRs", "Details: wartende Commits, Dateien, CI, offene PRs"))
                    .accessibilityLabel(L("Details for \(Demo.mask(item.name))", "Details zu \(Demo.mask(item.name))"))
            } else {
                // No repo, no details: a greyed symbol read as a fault. It keeps its room, so rows line up.
                Image(systemName: "info.circle").hitArea().hidden()
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, compact ? 1 : 4)
        .contentShape(Rectangle())
        .onHover { inside in
            hoverTask?.cancel()
            guard inside, item.hasNewCommits, let loadHover else {
                // Leaving the row on the way into the popover must not close it: wait a moment and
                // stay open when the pointer is in the popover (`overPopover`).
                if showHover {
                    hoverTask = Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        guard !Task.isCancelled, !overPopover else { return }
                        showHover = false
                    }
                }
                return
            }
            hoverTask = Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard !Task.isCancelled, Date() >= Self.hoverQuietUntil else { return }
                let l = await loadHover()
                guard !Task.isCancelled, !l.isEmpty else { return }
                hoverLines = l; showHover = true
            }
        }
        .popover(isPresented: $showHover, arrowEdge: .bottom) {
            // Long lists scroll inside a capped popover, so it never covers the window; a close
            // button and Esc close it, and closing keeps it shut for a moment (`hoverQuietUntil`).
            VStack(alignment: .trailing, spacing: 6) {
                Button { showHover = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                    .help(L("Close", "Schließen")).accessibilityLabel(L("Close", "Schließen"))
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(hoverLines.enumerated()), id: \.offset) { Text($0.element).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
                .frame(maxHeight: 320)
            }
            .padding(10)
            .frame(maxWidth: 560)
            .onHover { inside in
                overPopover = inside
                hoverTask?.cancel()
                if !inside {
                    hoverTask = Task {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        guard !Task.isCancelled, !overPopover else { return }
                        showHover = false
                    }
                }
            }
        }
        .onChange(of: showHover) { _, open in
            if !open { hoverTask?.cancel(); Self.hoverQuietUntil = Date().addingTimeInterval(3) }
        }
        // Not dimmed as a whole (the text would fall under 3:1): the tick is faint and a line says why.
        .onTapGesture { if !item.state.isActive && !readOnly { toggle() } }
        // A double click opens the details; the two single clicks inside it tick and untick again.
        .simultaneousGesture(TapGesture(count: 2).onEnded { showDetails?() })
    }

    /// Why a deploy failed or was skipped, and why a project cannot be ticked: on screen, not only
    /// in a tooltip, so the keyboard and the trackpad-less get it too. The first line only.
    @ViewBuilder private var reasonLine: some View {
        switch item.state {
        case .failed(let m) where !m.isEmpty:
            Text(Self.errorLine(LogTools.maskSecrets(Demo.scrub(m, items: [item])))).font(.caption)
                .foregroundStyle(Store.isUnknownEnd(m) ? Color.warningText : Color.dangerText).lineLimit(compact ? 1 : 2)
                .help(LogTools.maskSecrets(Demo.scrub(m, items: [item])))
        case .skipped(let m) where !m.isEmpty:
            Text(Self.firstLine(Demo.scrub(m, items: [item]))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .help(Demo.scrub(m, items: [item]))
        default:
            if let e = earlierError {
                let shown = LogTools.maskSecrets(Demo.scrub(e, items: [item]))
                Text(Self.errorLine(shown)).font(.caption).foregroundStyle(Color.dangerText).lineLimit(compact ? 1 : 2)
                    .help(L("From an earlier run:\n", "Aus einem früheren Lauf:\n") + shown)
            }
            if !item.deployable {
                HStack(spacing: 6) {
                    Text(item.kind == "cron_job" ? L("Cron job: each run takes the newest commit by itself", "Cron-Job: jeder Lauf nimmt selbst den neuesten Commit")
                         : L("Cannot be deployed here (no Git source to build from)", "Hier nicht deploybar (keine Git-Quelle zum Bauen)"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        // On a small window the line wraps instead of being cut off; the tooltip says why.
                        .help(item.kind == "cron_job" ? L("Render has no deploy for cron jobs.", "Render hat für Cron-Jobs keinen Deploy.")
                              : L("Deploy Center builds from a Git source (GitHub or GitLab). This project has none it can use.",
                                  "Deploy Center baut aus einer Git-Quelle (GitHub oder GitLab). Dieses Projekt hat keine, die es nutzen kann."))
                    if let onLinkRepo, item.repo == nil {
                        Button(L("Link repo …", "Repo verknüpfen …"), action: onLinkRepo).buttonStyle(.link).font(.caption)
                            .help(L("Tell Deploy Center which repo this project is, to see its commits. Stays on this Mac; it does not make the project deployable.",
                                    "Deploy Center sagen, zu welchem Repo das Projekt gehört, um seine Commits zu sehen. Bleibt auf diesem Mac; das Projekt wird dadurch nicht deploybar."))
                    }
                }
            }
        }
    }

    /// Who made the last deploy, when the platform's list shows deploys by more than one person;
    /// alone at it, a name on every row says nothing.
    static func teamDeployer(_ by: String?, among all: [String?]) -> String? {
        teamDeployer(by, several: severalDeployers(among: all))
    }
    /// The list asks this once and then each row the one below: over all projects for every row was quadratic.
    static func severalDeployers(among all: some Sequence<String?>) -> Bool {
        var first: String?
        for name in all {
            guard let name, !name.isEmpty else { continue }
            if let first { if name != first { return true } } else { first = name }
        }
        return false
    }
    static func teamDeployer(_ by: String?, several: Bool) -> String? {
        guard several, let by, !by.isEmpty else { return nil }
        return by
    }

    /// The error to show under a row whose newest deploy failed before this run (after a restart,
    /// or a failure the script or autoship journaled): the newest ended deploy of the project, when
    /// it failed, has a message and is not older than the deploy the row knows. Nil while a deploy
    /// of this run runs or has its own message.
    static func earlierError(_ i: Item, _ last: JournalEntry?) -> String? {
        guard i.state == .idle, keyFigure(i) == .failed, let e = last, e.result == "failed",
              let d = e.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty else { return nil }
        // A failure older than the deploy the platform reports is about another deploy. Five
        // minutes of slack: the journal has this Mac's clock, `lastAt` the platform's.
        if let at = i.lastAt, e.at < at.addingTimeInterval(-300) { return nil }
        return d
    }

    /// `earlierError` from the journal as it is now.
    static func earlierError(_ i: Item) -> String? {
        earlierError(i, Journal.lastEndedNow()["\(i.platform.rawValue)/\(i.name)"])
    }

    static func firstLine(_ s: String) -> String {
        String(s.split(whereSeparator: \.isNewline).first ?? Substring(s)).trimmingCharacters(in: .whitespaces)
    }

    /// A failed build the database blocks (NeedsYou): "Needs you" with the fix instead of "Fix with Claude".
    private var needsYou: String? { NeedsYou.line(state: item.state, autofix: autofix) }

    private func forVoiceOver(_ v: some View) -> some View {
        v
        // VoiceOver: one stop per project, its buttons as actions (VO-Command-Space).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        // Voice Control and Switch Control name the row by the project, not by the whole sentence.
        .accessibilityInputLabels([Demo.mask(item.name)])
        // A ticked row carries the "selected" trait, so VoiceOver's rotor finds it; no second "selected" as value.
        .accessibilityValue(!item.deployable ? L("cannot be deployed here", "hier nicht deploybar") : item.nothingNewer ? L("nothing newer to put live", "nichts Neueres zum Live-Stellen") : readOnly || item.selected ? "" : L("not selected", "nicht ausgewählt"))
        .accessibilityAddTraits(item.releasable && !readOnly ? .isButton : [])
        .accessibilityAddTraits(item.releasable && !readOnly && item.selected ? .isSelected : [])
        // Observer mode has no tick, for VoiceOver either.
        .accessibilityAction { if item.releasable && !item.state.isActive && !readOnly { toggle() } }
        .accessibilityActions {
            if let showDetails { Button(L("Details", "Details"), action: showDetails) }
            // The hover popover, for the keyboard and VoiceOver.
            if item.hasNewCommits, let loadHover {
                Button(L("Waiting commits", "Wartende Commits")) {
                    Task {
                        let l = await loadHover()
                        guard !l.isEmpty else { return }
                        hoverLines = l; showHover = true
                        AccessibilityNotification.Announcement(l.joined(separator: ". ")).post()
                    }
                }
            }
            if let onLinkRepo, !item.deployable, item.repo == nil { Button(L("Link repo", "Repo verknüpfen"), action: onLinkRepo) }
            // The row's own buttons; Resume and Promote open the same question.
            if item.paused, onUnpause != nil { Button(L("Resume", "Fortsetzen")) { confirmingUnpause = true } }
            if item.staged != nil, onPromote != nil { Button(L("Promote", "Live schalten")) { confirmingPromote = true } }
            if let f = waitFix, waitWhy != nil, item.hasNewCommits, item.notShipping { Button(f.title, action: f.run) }
            if let showLog { Button(L("Build log", "Build-Log"), action: showLog) }
            if let blocker, let onShowBlocker, item.state == .queued { Button(QueueBlock.showTitle(blocker), action: onShowBlocker) }
            if case .failed = item.state, let onRetry { Button(L("Try again", "Nochmal versuchen"), action: onRetry) }
            if let onAutofix, !autofixBusy, needsYou == nil { Button(L("Fix with Claude", "Mit Claude beheben"), action: onAutofix) }
            if let needsYou { Button(L("Copy the fix", "Fix-Hinweis kopieren")) { Pasteboard.copy(NeedsYou.hint(needsYou)) } }
            if item.state.isActive, let onCancel { Button(L("Cancel the deploy", "Deploy abbrechen"), action: onCancel) }
            if let u = item.link.flatMap(URL.init(string:)) { Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) } }
            if let onDeployMerged { Button(L("Put the merged fix live", "Gemergten Fix live schalten"), action: onDeployMerged) }
            if let onDismissAutofix { Button(L("Dismiss the fix chip", "Fix-Chip verwerfen"), action: onDismissAutofix) }
            if let copy = Self.waitingCopy(item) { Button(L("Copy the waiting commits", "Wartende Commits kopieren")) { Pasteboard.copy(copy) } }
            if case .failed(let m) = item.state, !m.isEmpty {
                Button(L("Copy the error", "Fehler kopieren")) {
                    Pasteboard.copy(Self.errorCopy(item, m))
                }
            }
        }
    }

    /// The known cause of an error in plain words; an unknown one keeps its first line.
    static func errorLine(_ raw: String) -> String { ErrorPatterns.match(raw)?.title ?? firstLine(raw) }

    /// What the row's one line shows: a failed last deploy first, then what waits, then the last deploy.
    enum KeyFigure: Equatable { case failed, waiting, unknown, lastDeploy, never }
    static func keyFigure(_ i: Item) -> KeyFigure {
        // The same rule as the widget (`Item.failed`): the newest attempt counts, not only production.
        // A first deploy that failed has no `lastAt` yet and counts too.
        if i.anyFailure { return .failed }
        if i.hasNewCommits { return .waiting }
        if i.headUnknown { return .unknown }
        return i.lastAt == nil ? .never : .lastDeploy
    }

    /// The link colour only where a click opens something: the waiting changes in the details.
    @ViewBuilder private func opensDetails(_ label: some View) -> some View {
        if let showDetails {
            Button(action: showDetails) { label.foregroundStyle(Color.infoText) }
                .buttonStyle(.plain)
                .help(L("Details: waiting commits, files, CI, open PRs", "Details: wartende Commits, Dateien, CI, offene PRs"))
        } else {
            label.foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var keyFigure: some View {
        switch Self.keyFigure(item) {
        case .waiting where sharedChanges:
            Label(Self.sharedText, systemImage: "arrow.turn.left.up").font(.caption).foregroundStyle(.secondary)
                .help(Self.waitingText(item))
        case .waiting:
            HStack(spacing: 4) {
                // One loud value: the age once it is a week, else the count.
                opensDetails(Label(Self.waitingText(item), systemImage: "arrow.up.circle.fill")
                    .font(.caption.weight(Self.waitingDays(item) == nil ? .semibold : .regular)))
                AuthorAvatars(names: item.pendingAuthors ?? [])
                // A backlog of a week or more should not look like this morning's merge.
                if let days = Self.waitingDays(item) {
                    Text(L("for \(days) days", "seit \(days) Tagen")).font(.caption).foregroundStyle(Color.warningText)
                        .help(Self.waitingSince(item))
                }
                if let copy = Self.waitingCopy(item) {
                    CopyButton(title: L("Copy the waiting commits", "Wartende Commits kopieren"), systemImage: "doc.on.doc") { copy }
                        .buttonStyle(.borderless)
                }
            }
        case .failed:
            // An old failure does not take the waiting changes off the screen.
            HStack(spacing: 6) {
                lastDeploy
                if item.hasNewCommits {
                    opensDetails(Text(sharedChanges ? Self.sharedText : Self.waitingText(item))
                        .font(.caption.weight(.semibold)).lineLimit(1))
                }
            }
        case .unknown:
            HStack(spacing: 6) {
                lastDeploy
                Label(L("State unknown", "Stand unbekannt"), systemImage: "questionmark.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).help(item.unknownText)
                Text(Item.unknownStep(item.unknownWhy ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(item.unknownText)
            }
        case .lastDeploy, .never:
            lastDeploy
        }
    }

    /// Whole days the oldest waiting commit has waited, from a week on; else nil.
    /// The kind of the strongest red reason: what the chip names.
    private static func topRisk(_ r: Risk) -> String? {
        let order = ["destructive", "migrations", "env", "runtime", "size", "lockfile", "config"]
        return r.reasons.filter { $0.level == "red" }.min { (order.firstIndex(of: $0.kind) ?? order.count) < (order.firstIndex(of: $1.kind) ?? order.count) }?.kind
    }

    /// The chip's symbol: its own one for a change that deletes data.
    static func riskSymbol(_ r: Risk) -> String {
        topRisk(r) == "destructive" ? "trash.fill" : "exclamationmark.triangle.fill"
    }

    /// What VoiceOver says for a red risk; a change that deletes data is named.
    static func riskSpoken(_ r: Risk) -> String {
        L("risky to ship", "riskant zum Ausliefern") + (topRisk(r) == "destructive" ? ": " + riskWord(r) : "")
    }

    /// The strongest red reason as the chip's word.
    static func riskWord(_ r: Risk) -> String {
        switch topRisk(r) {
        case "destructive": return L("Deletes data", "Löscht Daten")
        case "migrations": return L("migration", "Migration")
        case "env": return L("env files", "Env-Dateien")
        case "runtime": return L("runtime", "Laufzeit")
        case "size": return L("large diff", "großer Diff")
        case "lockfile": return L("dependencies", "Abhängigkeiten")
        case "config": return L("config", "Konfiguration")
        default: return L("risky", "riskant")
        }
    }

    /// What "for 91 days" counts from: the oldest waiting commit, and when the last deploy was.
    static func waitingSince(_ i: Item) -> String {
        var lines: [String] = []
        if let d = i.oldestPendingAt { lines.append(L("Oldest waiting commit: ", "Ältester wartender Commit: ") + uiTime(d)) }
        lines.append(i.lastAt.map { L("Last deploy: ", "Letzter Deploy: ") + uiTime($0) } ?? L("Never deployed", "Noch nie deployt"))
        return lines.joined(separator: "\n")
    }

    static func waitingDays(_ i: Item, now: Date = Date()) -> Int? {
        guard i.hasNewCommits, let since = i.oldestPendingAt else { return nil }
        let days = now.timeIntervalSince(since) / 86400
        return days >= 7 && days < 100_000 ? Int(days) : nil
    }

    /// Everything the row no longer shows as text: source, last deploy, newest commit, costs, open PRs.
    private var moreText: String {
        var lines = [Demo.on ? item.platform.rawValue : item.detail]
        if Self.keyFigure(item) != .waiting, item.hasNewCommits { lines.append(Self.waitingText(item)) }
        if let at = item.lastAt, Self.keyFigure(item) == .waiting {
            lines.append(L("Last deploy ", "Zuletzt deployt ") + Self.ago(at) + " (" + (item.failReason ?? Self.stateText(item.lastState ?? "")) + ")")
        }
        lines.append(contentsOf: commitTexts)
        if let o = item.openPRs, o > 0 { lines.append(Self.openText(item, o)) }
        lines.append(contentsOf: Self.gapTexts(item))
        if let c = costText { lines.append(c) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Newest and oldest waiting commit: in the tooltip, and said by VoiceOver.
    private var commitTexts: [String] {
        guard item.hasNewCommits else { return [] }
        var lines: [String] = []
        if let m = item.headMsg {
            lines.append(L("Newest commit: ", "Neuester Commit: ") + (Demo.on ? "…" : m) + (item.headAt.map { " (\(Self.ago($0)))" } ?? ""))
        }
        if let since = item.oldestPendingAt {
            lines.append(L("Oldest waiting commit ", "Ältester wartender Commit ") + Self.ago(since))
        }
        return lines
    }
    private var costText: String? {
        guard let cost, cost >= 0.01 else { return nil }
        return L("Builds 7 days: ", "Builds 7 Tage: ") + uiMoney(cost)
            + (perBuild.map { L(", about ", ", etwa ") + uiMoney($0) + L(" per build", " pro Build") } ?? "")
    }

    /// The row's warnings and reasons in words, in the order they appear, for `spoken`.
    static func stateTexts(_ i: Item, unread: Bool, slower: Int?, mainRedSince: String?, waitWhy: String?) -> [String] {
        var parts: [String] = []
        if unread { parts.append(L("new commits", "neue Commits")) }
        if let slower { parts.append(L("build \(slower) % longer", "Build \(slower) % länger")) }
        if let s = mainRedSince { parts.append(L("main is red since \(String(s.prefix(7)))", "main ist rot seit \(String(s.prefix(7)))")) }
        if i.paused { parts.append(L("Paused", "Pausiert")) }
        if i.staged != nil { parts.append(i.stagedTitle) }
        if let w = waitWhy, i.hasNewCommits, i.notShipping { parts.append(w) }
        return parts
    }

    /// What VoiceOver says for the row: name, what waits, the last deploy and what runs now.
    private var spoken: String {
        var parts = [Demo.mask(item.name), Demo.on ? item.platform.rawValue : item.detail]
        if pinned { parts.append(L("pinned", "angeheftet")) }
        if item.selected, item.tickedByFix { parts.append(FixTickText.mark) }
        if let colorTag { parts.append(L("marked: ", "markiert: ") + Self.tagName(colorTag)) }
        parts += Self.stateTexts(item, unread: unread, slower: slower, mainRedSince: mainRedSince, waitWhy: waitWhy)
        if item.hasNewCommits { parts.append(Self.waitingText(item)) }
        if item.hasNewCommits, let by = AuthorAvatars.spoken(item.pendingAuthors ?? []) { parts.append(by) }
        if item.headUnknown { parts.append(item.unknownText) }
        if item.hasNewCommits, let r = item.risk, r.isRed { parts.append(Self.riskSpoken(r)) }
        if item.hasNewCommits, item.risk?.docsOnly == true { parts.append(L("docs only", "nur Doku")) }
        if let o = item.openPRs, o > 0 { parts.append(Self.openText(item, o)) }
        if item.hasNewCommits, let r = item.risk, r.isRed { parts.append(contentsOf: r.reasons.prefix(3).map { r.text($0) }) }
        if let at = item.lastAt {
            let s = item.lastState ?? ""
            parts.append(L("last deploy ", "zuletzt deployt ") + Self.ago(at) + (Self.look(s) == .ok ? "" : ", " + Self.stateText(s)))
        }
        switch item.state {
        case .queued: parts.append(queueText ?? L("queued", "in der Warteschlange"))
        case .starting: parts.append(L("starting", "startet"))
        case .running(let s):
            parts.append(s)
            // As of when the row was last drawn; the visible clock ticks on its own.
            if let start = item.startedAt, case let m = Int(Date().timeIntervalSince(start)) / 60, m > 0 {
                parts.append(L("running for \(plural(m, "minute", "minutes"))", "läuft seit \(plural(m, "Minute", "Minuten"))"))
            }
        case .done: parts.append(item.previewId != nil ? L("preview ready", "Vorschau fertig") : item.rolledBack ? L("rolled back", "zurückgerollt") : L("live", "live"))
        case .failed(let m): parts.append(L("failed: ", "fehlgeschlagen: ") + Demo.scrub(m, items: [item]))
        case .skipped: parts.append(L("skipped", "übersprungen"))
        case .idle: break
        }
        if item.state == .idle, let e = earlierError {
            parts.append(L("earlier error: ", "früherer Fehler: ") + Self.firstLine(LogTools.maskSecrets(Demo.scrub(e, items: [item]))))
        }
        if let autofix { parts.append(AgentChips.text(autofix)) }
        if let allowedUntil { parts.append(AgentChips.allowedText(allowedUntil)) }
        parts.append(contentsOf: commitTexts)
        if let costText { parts.append(costText) }
        if let note { parts.append(L("note: ", "Notiz: ") + note) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static var sharedText: String { L("Same changes as above", "Dieselben Änderungen wie oben") }

    static func waitingText(_ i: Item) -> String {
        if i.rewritten { return L("New changes (branch was rewritten)", "Neue Änderungen (Branch wurde umgeschrieben)") }
        guard let c = i.pendingCommits, c > 0 else { return L("New changes", "Neue Änderungen") }
        let prs = i.pendingPRs ?? 0
        if i.pendingPartial && prs > 0 {
            return L("\(c) \(c == 1 ? "commit" : "commits"), at least \(prs) \(prs == 1 ? "PR" : "PRs") waiting",
                     "\(c) \(c == 1 ? "Commit" : "Commits"), mindestens \(prs) \(prs == 1 ? "PR wartet" : "PRs warten")")
        }
        // As many pull requests as commits (squash merges): one number says both.
        if prs == c { return L("\(prs) \(prs == 1 ? "PR" : "PRs") waiting", "\(prs) \(prs == 1 ? "PR wartet" : "PRs warten")") }
        let commits = L("\(c) \(c == 1 ? "commit" : "commits")", "\(c) \(c == 1 ? "Commit" : "Commits")")
        return prs > 0 ? commits + " · " + L("\(prs) \(prs == 1 ? "PR" : "PRs") waiting", "\(prs) \(prs == 1 ? "PR wartet" : "PRs warten")")
                       : commits + L(" waiting", c == 1 ? " wartet" : " warten")
    }

    /// "Copy the commits": what the row knows about the waiting changes, for a chat message. Nil when nothing waits.
    /// Tokens are masked like the error copy; in demo mode names and messages are the stand-ins.
    static func waitingCopy(_ i: Item) -> String? {
        guard i.hasNewCommits else { return nil }
        var s = (Demo.on ? Demo.mask(i.name) : i.name) + ": " + waitingText(i)
        if let m = i.headMsg, !m.isEmpty, !Demo.on {
            s += "\n" + L("Newest: ", "Neuester: ") + (i.headSha.map { String($0.prefix(7)) + " " } ?? "") + m
        }
        return LogTools.maskSecrets(s)
    }

    /// "Copy the error": tokens masked like the log's Copy; in demo mode with the stand-ins the screen shows.
    static func errorCopy(_ i: Item, _ msg: String) -> String {
        LogTools.maskSecrets(Demo.on ? Demo.mask(i.name) + ": " + Demo.scrub(msg, items: [i]) : i.name + ": " + msg)
    }

    /// What the list could not read this time, in words: shown quietly, it is no error.
    static func gapTexts(_ i: Item) -> [String] {
        var out: [String] = []
        if i.partial {
            out.append(L("The newest builds could not be read: a build under way may not show",
                         "Die neuesten Builds waren nicht lesbar: ein laufender Build fehlt vielleicht"))
        }
        if let r = i.rollout { out.append(r.text) }
        if let w = i.fetchWarn { out += w.components(separatedBy: " · ").map { CLIText.shown($0) } }
        if i.budgetLow {
            out.append(L("GitHub's hourly budget was nearly spent: waiting commits were not counted this time",
                         "GitHubs Stundenbudget war fast aufgebraucht: wartende Commits wurden diesmal nicht gezählt"))
        }
        return out
    }

    static func openText(_ i: Item, _ o: Int) -> String {
        var parts: [String] = []
        if let d = i.openDrafts, d > 0 { parts.append(L("\(d) \(d == 1 ? "draft" : "drafts")", "\(d) \(d == 1 ? "Entwurf" : "Entwürfe")")) }
        if let b = i.openBots, b > 0 { parts.append(L("\(b) \(b == 1 ? "bot" : "bots")", "\(b) \(b == 1 ? "Bot" : "Bots")")) }
        let base = i.openPRsPartial
            ? L("at least \(o) open \(o == 1 ? "PR" : "PRs")", "mindestens \(o) \(o == 1 ? "offener PR" : "offene PRs")")
            : L("\(o) open \(o == 1 ? "PR" : "PRs")", "\(o) \(o == 1 ? "offener PR" : "offene PRs")")
        return parts.isEmpty ? base : base + " (" + parts.joined(separator: ", ") + ")"
    }

    /// Built once: a formatter per row and render was the most expensive part of a list update. Its language is
    /// the one at start, like `L()`: a change in Settings applies after a restart.
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: isGerman ? "de_DE" : "en_US")
        f.unitsStyle = .full
        return f
    }()

    // A time a little ahead (clock skew, GitHub's clock) reads "now", never "in 3 minutes".
    static func ago(_ d: Date) -> String { let now = Date(); return relative.localizedString(for: min(d, now), relativeTo: now) }

    /// Vercel's and Render's deploy states in words ("build_failed" → "Build failed"); see DeployState.
    static func stateText(_ raw: String) -> String { DeployState.text(raw) }

    /// How the last deploy's state looks: live, failed, stopped by someone, or still on its way.
    enum DeployLook: Equatable { case ok, failed, cancelled, other }
    static func look(_ raw: String) -> DeployLook {
        let s = raw.lowercased()
        switch DeployWord(s) {
        case .ready, .live, .succeeded: return .ok
        // A cancelled deploy is no failure: grey, and both spellings (Vercel "canceled", others "cancelled").
        // Render's "deactivated" was replaced before it went live, like a cancelled one.
        case .canceled, .cancelled, .deactivated: return .cancelled
        // Vercel's "blocked" never builds: a failure, though the word does not say so.
        case .blocked: return .failed
        default: break
        }
        if Item.isFailureState(s) { return .failed }
        return .other
    }

    private func lastDeployHelp(_ at: Date) -> String {
        var when: String = uiDate(at, date: .complete, time: .shortened)
        // A failed deploy names its error in one sentence (secrets masked, project names scrubbed in the demo).
        if Self.look((item.lastState ?? "").lowercased()) == .failed, let e = earlierError ?? item.failReason, !e.isEmpty {
            when += "\n" + Self.errorLine(LogTools.maskSecrets(Demo.scrub(e, items: [item])))
        }
        guard let msg = item.lastMsg else { return when }
        let label: String = item.triggered ? L("Last triggered: ", "Zuletzt ausgelöst: ") : L("Live now: ", "Jetzt live: ")
        return when + "\n" + label + (Demo.on ? "…" : msg)
    }

    @ViewBuilder private var lastDeploy: some View {
        if let at = item.lastAt {
            let s = (item.lastState ?? "").lowercased()
            let look = Self.look(s)
            let ok = look == .ok, failed = look == .failed
            // A deploy that failed in this run says so on the right, with its own log button: not twice.
            let saidRight: Bool = { if case .failed = item.state { return true } else { return false } }()
            HStack(spacing: 4) {
                // Cancelled is neither red nor orange: someone stopped it on purpose.
                if noColour {
                    Image(systemName: ok ? "checkmark.circle" : failed ? "xmark.circle" : look == .cancelled ? "minus.circle" : "clock").font(.caption2).accessibilityHidden(true)
                } else {
                    Circle().fill(ok ? Color.good : failed ? Color.red : look == .cancelled ? Color.secondary : Color.orange).frame(width: 7, height: 7)
                }
                Text(L("Last deploy ", "Zuletzt deployt ") + Self.ago(at) + (Demo.person(deployedBy).map { L(" by ", " von ") + $0 } ?? "") + (ok || (saidRight && failed) ? "" : " · " + (item.failReason ?? Self.stateText(s))))
                    .font(.caption).foregroundStyle(.secondary)
                if failed, !saidRight, let showLog {
                    Button(action: showLog) { Image(systemName: "text.alignleft").font(.caption2) }
                        .buttonStyle(.borderless).help(L("Show the build log of the failed deploy", "Build-Log des fehlgeschlagenen Deploys zeigen"))
                        .accessibilityLabel(L("Build log", "Build-Log"))
                }
            }
            .help((failed ? L("The last build failed", "Der letzte Build ist fehlgeschlagen") + "\n" : "") + lastDeployHelp(at))
        } else if item.anyFailure {
            HStack(spacing: 4) {
                Label(L("First deploy failed", "Erster Deploy fehlgeschlagen"), systemImage: "xmark.circle.fill")
                    .font(.caption).foregroundStyle(Color.red)
                if let showLog {
                    Button(action: showLog) { Image(systemName: "text.alignleft").font(.caption2) }
                        .buttonStyle(.borderless).help(L("Show the build log of the failed deploy", "Build-Log des fehlgeschlagenen Deploys zeigen"))
                        .accessibilityLabel(L("Build log", "Build-Log"))
                }
            }
        } else {
            Text(L("Never deployed", "Noch nie deployt")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var cancelButton: some View {
        if let onCancel {
            Button(action: onCancel) { Image(systemName: "stop.circle") }
                .buttonStyle(.borderless).help(L("Cancel", "Abbrechen")).accessibilityLabel(L("Cancel the deploy", "Deploy abbrechen"))
        }
    }

    @ViewBuilder private var status: some View {
        switch item.state {
        case .idle:
            EmptyView()
        case .queued:
            HStack(spacing: 6) {
                Image(systemName: "hourglass").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(queueText ?? L("queued", "in der Warteschlange")).font(.caption)
                if let blocker, let onShowBlocker {
                    Button(QueueBlock.showTitle(blocker), action: onShowBlocker).buttonStyle(.link).font(.caption)
                        .help(L("This frontend goes out after the backend of its repo. Shows that row.",
                                "Dieses Frontend geht nach dem Backend seines Repos raus. Zeigt diese Zeile."))
                }
                cancelButton
            }
        case .starting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); Text(L("starting", "startet")).font(.caption)
                StuckHint(state: item.state, startedAt: item.startedAt, usualMinutes: usualMinutes, showLog: showLog)
            }
        case .running(let s):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                if let start = item.startedAt {
                    // Seconds since the start, so a long build is seen as long.
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        // A clock that is a little off must not show "-1:-1".
                        let secs = max(0, Int(ctx.date.timeIntervalSince(start)))
                        if let u = usualMinutes, u > 0 {
                            // How far along against the usual time; it stops short of full, the build says when it is done.
                            ProgressView(value: Self.progress(seconds: secs, usualMinutes: u)).frame(width: 60).accessibilityHidden(true)
                        }
                        Text("\(s) · \(Self.clock(secs))"
                             + (usualMinutes.map { L(" (usually ~\($0) min)", " (meist ~\($0) Min)") } ?? ""))
                            .font(.caption.monospacedDigit()).lineLimit(2).help(s)
                            // Twice as long as usual: something may be stuck.
                            .foregroundStyle(usualMinutes.map { secs > 120 * $0 } == true ? Color.warningText : Color.primary)
                            // VoiceOver reads minutes, not a clock that changes every second.
                            .accessibilityLabel(L("\(s), running for \(plural(secs / 60, "minute", "minutes"))", "\(s), läuft seit \(plural(secs / 60, "Minute", "Minuten"))"))
                    }
                } else { Text(s).font(.caption) }
                StuckHint(state: item.state, startedAt: item.startedAt, usualMinutes: usualMinutes, showLog: showLog)
                cancelButton
            }
        case .done(let url):
            HStack(spacing: 6) {
                // A preview is not live: it says so, in blue.
                if item.previewId != nil {
                    Label(L("Preview ready", "Vorschau fertig"), systemImage: "eye.circle.fill").foregroundStyle(Color.infoText).font(.caption.weight(.semibold))
                } else if item.rolledBack {
                    Label(L("Rolled back", "Zurückgerollt") + (item.rolledBackNote.map { " " + $0 } ?? ""), systemImage: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(Color.infoText).font(.caption.weight(.semibold)).lineLimit(1).help(Demo.scrub(item.rolledBackNote ?? "", items: [item]))
                } else {
                    Label(RowHints.liveText(since: item.lastAt), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText).font(.caption.weight(.semibold))
                }
                if let url, let u = URL(string: url) {
                    Button { SafeLink.open(u) } label: { Image(systemName: "arrow.up.right.square") }
                        .buttonStyle(.borderless).help(url).accessibilityLabel(L("Open the deployed site", "Deployte Seite öffnen"))
                    if item.previewId != nil {
                        CopyButton(title: L("Copy the preview link", "Vorschau-Link kopieren"), systemImage: "link") { url }
                            .buttonStyle(.borderless)
                    }
                }
            }
        case .skipped(let msg):
            Label(L("Skipped", "Übersprungen"), systemImage: "forward.circle.fill")
                .foregroundStyle(.secondary).font(.caption.weight(.semibold))
                .help(Demo.scrub(msg, items: [item]))
        case .failed(let msg):
            HStack(spacing: 4) {
                Label(Store.isUnknownEnd(msg) ? L("Status unknown", "Status unbekannt") : L("Failed", "Fehlgeschlagen"),
                      systemImage: Store.isUnknownEnd(msg) ? "questionmark.diamond.fill" : "xmark.octagon.fill")
                    .foregroundStyle(Store.isUnknownEnd(msg) ? Color.warningText : Color.dangerText).font(.caption.weight(.semibold))
                    .help(Demo.scrub(msg, items: [item]))
                CopyButton(title: L("Copy the error", "Fehler kopieren"), systemImage: "doc.on.doc") { Self.errorCopy(item, msg) }
                    .buttonStyle(.borderless)
                if let showLog {
                    Button(action: showLog) { Image(systemName: "text.alignleft").hitArea() }
                        .buttonStyle(.borderless).help(L("Build log", "Build-Log")).accessibilityLabel(L("Build log", "Build-Log"))
                }
                if let onRetry {
                    Button(action: onRetry) { Image(systemName: "arrow.clockwise").hitArea() }
                        .buttonStyle(.borderless).help(L("Try again", "Nochmal versuchen")).accessibilityLabel(L("Try again", "Nochmal versuchen"))
                }
            }
        }
    }
}

/// "Is the deploy stuck?" with the build log, once a deploy takes twice its usual time, also in the
/// phase before the build (IDEEN-17 4). Own view: it redraws every 15 seconds, the row does not.
struct StuckHint: View {
    let state: RunState
    let startedAt: Date?
    let usualMinutes: Int?
    let showLog: (() -> Void)?

    /// Without a usual time a deploy that has not reached its build after this long is suspect.
    static let preBuildLimit: TimeInterval = 600

    /// Before the build: starting, queued or initializing on the platform.
    static func preBuild(_ state: RunState) -> Bool {
        switch state {
        case .starting: return true
        case .running(let s):
            let pre: Set<String> = ["queued", "created", "initializing", DeployState.running("queued").lowercased(),
                                    L("started", "gestartet").lowercased()]
            return pre.contains(s.lowercased())
        default: return false
        }
    }

    /// Twice the usual build time has passed (any phase), or, with no usual time, ten minutes before the build.
    static func maybeStuck(_ state: RunState, startedAt: Date?, usualMinutes: Int?, now: Date) -> Bool {
        guard let startedAt else { return false }
        switch state { case .starting, .running: break; default: return false }
        let limit: TimeInterval
        if let u = usualMinutes { limit = TimeInterval(120 * max(1, u)) }
        else if preBuild(state) { limit = preBuildLimit }
        else { return false }
        return now.timeIntervalSince(startedAt) > limit
    }

    static var help: String {
        L("This deploy takes twice as long as usual (or has not reached its build for ten minutes). The build log shows where it stands; Cancel stops it.",
          "Dieser Deploy dauert doppelt so lange wie üblich (oder hat seit zehn Minuten nicht mit dem Bauen begonnen). Das Build-Log zeigt, wo er steht; Abbrechen beendet ihn.")
    }

    var body: some View {
        if startedAt != nil {
            TimelineView(.periodic(from: .now, by: 15)) { ctx in
                if Self.maybeStuck(state, startedAt: startedAt, usualMinutes: usualMinutes, now: ctx.date) {
                    if let showLog {
                        Button(L("Stuck? Log", "Hängt es? Log"), action: showLog)
                            .buttonStyle(.link).font(.caption).help(Self.help)
                            .accessibilityLabel(L("The deploy may be stuck: show the build log", "Der Deploy hängt vielleicht: Build-Log zeigen"))
                    } else {
                        Text(L("Stuck?", "Hängt es?")).font(.caption).foregroundStyle(Color.warningText).help(Self.help)
                    }
                }
            }
        }
    }
}

/// Autofix and a temporary auto-deploy allowance, as small chips on the row. Own view, so the
/// row's body stays short enough for the type checker of older Xcode versions.
struct AgentChips: View {
    let autofix: RowAutofix?
    let allowedUntil: Date?
    /// The hand-over behind the chip: how long, which error, which steps are done.
    var fire: AutofixReport.Fire? = nil
    var busy = false
    /// The line of a build that needs a person (NeedsYou): a "Needs you" chip with the fix, and no Claude button.
    var needsYou: String? = nil
    var onFix: (() -> Void)? = nil
    /// A merged fix: the chip asks to put this project live, and only this one (the PR is in the row's menu).
    var onDeployMerged: (() -> Void)? = nil
    /// "Dismiss": the chip goes until a newer hand-over (Store.dismissAutofix).
    var onDismiss: (() -> Void)? = nil

    static func text(_ a: RowAutofix) -> String {
        switch a {
        case .fixing: return L("Claude is fixing it · no PR yet", "Claude behebt gerade · noch kein PR")
        case .waiting(.rateLimit): return L("Autofix waits for the rate limit", "Autofix wartet auf das Rate-Limit")
        case .waiting(.starting): return L("Handing over to Claude …", "Übergabe an Claude …")
        case .waiting(.unclear): return L("Hand-over not confirmed", "Übergabe nicht bestätigt")
        case .prOpen(let n, _): return L("Fix PR #\(n) open", "Fix-PR #\(n) offen")
        case .merged: return L("Fix merged – deploy now", "Fix gemergt – jetzt deployen")
        case .handedBack(.startFailed): return L("Claude could not start", "Claude konnte nicht starten")
        case .handedBack(.fixFailed): return L("Fix failed – over to you", "Fix fehlgeschlagen – an dich übergeben")
        case .noPR(let u): return u == nil ? L("Claude opened no PR", "Claude hat keinen PR geöffnet")
            : L("Claude opened no PR · see the session", "Claude hat keinen PR geöffnet · Sitzung ansehen")
        case .unsupported(let r): return NeedsYou.line(reason: r) != nil ? NeedsYou.title : L("Autofix: GitHub repos only", "Autofix: nur GitHub-Repos")
        }
    }
    /// The longer reason, for the tooltip.
    static func help(_ a: RowAutofix) -> String? {
        switch a {
        case .waiting(.rateLimit): return L("Nothing runs yet. The next hand-over comes after the rate limit; you can try by hand.",
                                            "Noch läuft nichts. Die nächste Übergabe kommt nach dem Rate-Limit; du kannst es von Hand versuchen.")
        case .waiting(.unclear): return L("The start was never confirmed. Fix with Claude tries again.",
                                          "Der Start wurde nie bestätigt. „Mit Claude beheben“ versucht es erneut.")
        case .handedBack(.startFailed): return L("The session did not start (token or API). Fix with Claude tries again.",
                                                 "Die Sitzung startete nicht (Token oder API). „Mit Claude beheben“ versucht es erneut.")
        case .unsupported(let r): return NeedsYou.line(reason: r).map(NeedsYou.hint) ?? r
        default: return nil
        }
    }
    /// The chip itself already says "Needs you" (the script refused the hand-over for the database).
    static func saysNeedsYou(_ a: RowAutofix?) -> Bool {
        if case .unsupported(let r)? = a { return NeedsYou.line(reason: r) != nil }
        return false
    }
    /// Chips that can be waved away: the reporting ones, and a running fix (the hand stop).
    static func dismissable(_ a: RowAutofix?) -> Bool {
        switch a {
        case .fixing?, .noPR?, .handedBack?, .unsupported?, .waiting(.unclear)?: return true
        default: return false
        }
    }
    static func allowedText(_ until: Date) -> String {
        let t = uiDate(until, date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened)
        return L("Auto-deploy allowed until \(t)", "Auto-Deploy erlaubt bis \(t)")
    }
    /// The page a chip opens; none in demo mode, where a URL would show the repo.
    static func link(_ a: RowAutofix) -> URL? {
        switch a {
        case .fixing(let u), .noPR(let u): return u
        case .prOpen(_, let u), .merged(_, _, let u): return u
        case .handedBack, .waiting, .unsupported: return nil
        }
    }

    var body: some View {
        // The refused hand-over says "Needs you" itself; else the chip comes from the failure text.
        if let autofix { chip(autofix) }
        if let needsYou, !Self.saysNeedsYou(autofix) {
            Label(NeedsYou.title, systemImage: "person.fill.questionmark")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText).lineLimit(1)
                .help(Demo.on ? L("The database needs you, code cannot fix it", "Die Datenbank braucht dich, Code kann das nicht beheben")
                      : LogTools.maskSecrets(NeedsYou.hint(needsYou)))
        }
        if let allowedUntil {
            Label(Self.allowedText(allowedUntil), systemImage: "bolt.badge.clock")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText)
                .help(L("A temporary allowance: pushes deploy by themselves until then, then auto-deploy goes off again",
                        "Vorübergehend erlaubt: Pushes deployen bis dahin von selbst, danach ist Auto-Deploy wieder aus"))
        }
        if let onFix {
            Button(action: onFix) {
                HStack(spacing: 4) {
                    if busy { ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt")) } else { Image(systemName: "wand.and.stars") }
                    Text(L("Fix with Claude", "Mit Claude beheben"))
                }
            }
            .buttonStyle(.link).font(.caption.weight(.semibold)).disabled(busy)
            .help(L("Hand this failed build to your Claude Code routine now; it opens a fix PR",
                    "Diesen fehlgeschlagenen Build jetzt an deine Claude-Code-Routine übergeben; sie öffnet einen Fix-PR"))
        }
    }

    /// The chip's words: with the hand-over known, "for 12 min" instead of a bare "fixing".
    private func label(_ a: RowAutofix) -> String {
        if let fire {
            switch a {
            case .fixing: return fire.progressText(autoMerge: AutofixMenuSection.autoMergeOn)
            // With the age; "see the session" only when there is one to see.
            case .noPR(let u): return u == nil && !fire.isLocal ? L("No PR after \(fire.age())", "Nach \(fire.age()) kein PR") : fire.progressText(autoMerge: AutofixMenuSection.autoMergeOn)
            default: break
            }
        }
        return Self.text(a)
    }
    /// Steps, error and commit; else the short reason. In demo mode not the hand-over's error: it names the project.
    private func tip(_ a: RowAutofix, link: URL? = nil) -> String {
        var lines: [String] = Demo.on ? [] : fire?.detailLines(autoMerge: AutofixMenuSection.autoMergeOn) ?? []
        if lines.isEmpty, let h = Self.help(a) { lines.append(h) }
        if let link { lines.append(L("Click: ", "Klick: ") + link.absoluteString) }
        return LogTools.maskSecrets(lines.joined(separator: "\n"))
    }

    @ViewBuilder private func chip(_ a: RowAutofix) -> some View {
        let (icon, colour): (String, Color) = {
            switch a {
            case .fixing: return ("sparkles", .purple)
            case .waiting: return ("hourglass", .secondary)
            case .unsupported: return ("nosign", .secondary)
            case .prOpen: return ("arrow.triangle.pull", .blue)
            case .merged: return ("checkmark.seal.fill", Color.successText)
            case .handedBack: return ("person.fill.questionmark", Color.warningText)
            case .noPR: return ("exclamationmark.bubble", Color.warningText)
            }
        }()
        if case .merged = a, let onDeployMerged {
            Button(action: onDeployMerged) { Label(label(a), systemImage: icon) }
                .buttonStyle(.link).font(.caption.weight(.semibold)).foregroundStyle(colour)
                .help(L("Put the fix of this project live, after a confirmation", "Den Fix dieses Projekts live schalten, nach einer Rückfrage"))
        } else if let u = Self.link(a), !Demo.on {
            Button { SafeLink.open(u) } label: { Label(label(a), systemImage: icon) }
                .buttonStyle(.link).font(.caption.weight(.semibold)).foregroundStyle(colour)
                .help(tip(a, link: u))
        } else if case .unsupported = a {
            // It would sit on every such row for good: the symbol, the words in the tooltip.
            Image(systemName: icon).font(.caption).foregroundStyle(colour)
                .help([label(a), tip(a)].filter { !$0.isEmpty }.joined(separator: "\n"))
                .accessibilityLabel(label(a))
        } else {
            Label(label(a), systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(colour)
                .lineLimit(1).truncationMode(.tail)
                // The words first: they may be cut off, and there may be nothing more to say.
                .help([label(a), tip(a)].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        if let onDismiss {
            // A word, not a bare ×: it says what happens to the note.
            Button(L("Dismiss", "Verwerfen"), action: onDismiss)
                .buttonStyle(.link).font(.caption)
                .help(L("Stop Autofix for this project until its build is green", "Autofix für dieses Projekt anhalten, bis der Build grün ist"))
        }
    }
}

/// Above the list while any project may deploy by itself for a while.
struct AllowanceBanner: View {
    @ObservedObject var store: Store
    let allItems: [Item]
    @Environment(\.colorSchemeContrast) private var contrast

    /// Its own function: as one expression in the body it was too long for the type checker on CI.
    static func text(_ on: [AutoDeployAllowance], until last: Date) -> String {
        let names: String = on.prefix(4).map { Demo.mask($0.project) }.joined(separator: ", ")
        let more: String = on.count > 4 ? L(" and \(on.count - 4) more", " und \(on.count - 4) weitere") : ""
        let style: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(last) ? .omitted : .abbreviated
        let when: String = uiDate(last, date: style, time: .shortened)
        return L("Auto-deploy is allowed for a while: ", "Auto-Deploy ist vorübergehend erlaubt: ") + names + more + " · " + L("until ", "bis ") + when
    }
    var body: some View {
        let on = store.activeAllowances
        if let last = on.map(\.expiresAt).max() {
            HStack(spacing: 10) {
                Image(systemName: "bolt.badge.clock.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(Self.text(on, until: last)).font(.caption)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.orange.opacity(contrast == .increased ? 0.2 : 0.08))   // stronger with "Increase contrast"
        }
    }
}

/// A tick the person did not set: a merged fix did.
enum FixTickText {
    static var mark: String { L("ticked by the fix", "vom Fix angehakt") }
}

/// In the row: says whose tick it is, and takes it away.
struct FixTickChip: View {
    let untick: () -> Void
    var body: some View {
        Button(action: untick) { Label(FixTickText.mark, systemImage: "xmark.circle") }
            .buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
            .help(L("A merged fix ticked this project. Click to untick it.", "Ein gemergter Fix hat dieses Projekt angehakt. Ein Klick entfernt den Haken."))
            .accessibilityHidden(true)   // said in `spoken`; the row's own action unticks
    }
}

/// In the footer: how many ticks are a fix's, and one click to take them all away.
struct FixTickNote: View {
    let items: [Item]
    let untick: (Item) -> Void
    var body: some View {
        let byFix = items.filter(\.tickedByFix)
        if !byFix.isEmpty {
            Button(L("\(byFix.count) ticked by the fix · Untick", "\(byFix.count) vom Fix angehakt · Haken entfernen")) { byFix.forEach(untick) }
                .buttonStyle(.link).font(.caption).lineLimit(1)
                .help(L("A merged fix ticked these, not you: ", "Diese hat ein gemergter Fix angehakt, nicht du: ") + byFix.map { Demo.mask($0.name) }.joined(separator: ", "))
        }
    }
}
