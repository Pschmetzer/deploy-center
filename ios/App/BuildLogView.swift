// Deploy Center for iPhone — The build log of one deploy: masked lines around the first error or the whole log,
// search with hits, error lines marked, follow while it builds. Copy takes the masked text only, on this device.

import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Build output around the first error, with secrets masked. Copy takes the whole masked log.
struct BuildLogView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    let record: DeployRecord?
    @State private var log: BuildLog?
    /// The lines on screen, split and classified once per log and per scope (IDEEN-74 740).
    @State private var lines: LogLines?
    @State private var wholeLines: LogLines?
    /// The excerpt is shorter than the whole masked log: only then is there a choice of scope.
    @State private var excerptOnly = false
    @State private var hint: FailureHint.Hint?
    /// The hint card closed for this log.
    @State private var hintClosed = false
    @State private var copied = false
    /// Read the log again every few seconds while the build runs (IDEEN-72 B37); off by default, stops with the view.
    @State private var following = false
    /// Scrolled up while following: new lines come in, the place stays.
    @State private var followPaused = false
    @State private var finished: String?
    /// The followed deploy once its host said it is over: nothing reloads the list by itself in the foreground.
    @State private var ended: (id: String, state: String)?
    /// What is typed, and what is searched (200 ms later, so typing in a long log stays smooth).
    @State private var search = LogSearch()
    @State private var applied = LogSearch()
    @State private var hits: [Int] = []
    @State private var shownIndices: [Int] = []
    @State private var hitAt: Int?
    @State private var errorCursor: Int?
    /// Why the last read brought nothing while older lines are still shown.
    @State private var reloadProblem: String?
    /// The whole masked log instead of the part around the error.
    @State private var showAll = false
    @State private var foldInstall = false
    @State private var retrying = false
    @State private var slow = false
    @State private var barHidden = false
    @State private var noteOpen = false
    @State private var selecting = false
    @State private var aim: Aim?
    @FocusState private var searchFocus: Bool
    @AccessibilityFocusState private var focusedLine: Int?
    @AppStorage("logLineNumbers") private var lineNumbers = false
    @AppStorage("logWrap") private var wrap = true
    @AppStorage("logFontStep") private var fontStep = 1
    @AppStorage("logJumpToError") private var jumpOnOpen = false

    /// A place in the log to scroll to; the serial makes the same line twice a change.
    private struct Aim: Equatable { let line: Int; let serial: Int; var end = false }

    private var current: PhoneProject { store.projects.first { $0.key == project.key } ?? project }
    /// The deploy whose log is shown: the one from the history, else the newest the list knows.
    private var deployId: String? { record?.id ?? current.latestId }
    private var endState: String? { ended.flatMap { $0.id == deployId ? $0.state : nil } }
    /// Only of the shown deploy: an old one in the history has no "Follow" while another build runs.
    private var running: Bool { endState == nil && (record.map { DeployRule.buildingStates.contains($0.state.lowercased()) } ?? current.building) }
    private var failedDeploy: Bool { endState.map { DeployRule.failedStates.contains($0) && $0 != "canceled" } ?? record?.failed ?? current.failed }
    private var logFont: Font { [Font.caption2, .caption, .footnote, .callout, .body][min(max(fontStep, 0), 4)].monospaced() }
    /// Slower while the host's limit runs low (IDEEN-74 804).
    private var followEvery: Int {
        let host = project.provider == .vercel ? "api.vercel.com" : "api.render.com"
        return KeyHealth.limit(host: host).map(KeyHealth.low) == true ? 20 : 6
    }

    private func load(clear: Bool = true) async {
        if clear { log = nil; reloadProblem = nil }
        let next = await store.buildLog(current, record)
        // A short outage while lines are on screen: they, the place and the search stay, the message goes below.
        if next.problem != nil, next.lines.isEmpty, let log, !log.lines.isEmpty { reloadProblem = next.problem; return }
        reloadProblem = nil
        show(next)
    }

    private func show(_ l: BuildLog) {
        let first = log == nil
        log = l
        wholeLines = nil
        excerptOnly = !l.full.isEmpty && l.full.count > l.lines.joined(separator: "\n").count
        // A guessed cause only for a build that failed: a successful one can warn about "deprecated" too.
        hint = failedDeploy ? FailureHint.hint(lines: l.lines, errorAt: l.errorAt) : nil
        rebuild(keepPlace: !first)
        if first, jumpOnOpen, failedDeploy, let e = lines?.errorAt { go(to: e) }
    }

    /// `keepPlace` when the same log was read again: the hit and the error line stepped to stay.
    private func rebuild(keepPlace: Bool = false) {
        guard let log else { lines = nil; return }
        let v: LogLines
        if showAll || !applied.isEmpty {
            if wholeLines == nil { wholeLines = LogLines.make(log, whole: true) }
            v = wholeLines ?? LogLines.make(log, whole: true)
        } else { v = LogLines.make(log, whole: false) }
        lines = v
        hits = applied.hits(v.lines)
        shownIndices = applied.shown(v.lines, hits: hits)
        // The dependency install folded to its first line; a search and the first error are never hidden.
        if foldInstall && applied.isEmpty { shownIndices = LogSections.folded(shownIndices, v.lines, keep: v.errorAt) }
        if !keepPlace || (hitAt ?? 0) >= hits.count { hitAt = nil }
        if !keepPlace { errorCursor = nil }
    }

    private func go(to line: Int, end: Bool = false) { aim = Aim(line: line, serial: (aim?.serial ?? 0) + 1, end: end) }

    /// Only on this device, gone after ten minutes: a log is no thing for Universal Clipboard.
    private func copyLocal(_ text: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
        Haptics.success()
        copied = true
    }

    private var subtitle: String {
        project.shownName + (record?.at.map { " · " + $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale)) } ?? "")
    }

    var body: some View {
        content
            .navigationTitle(L("Build log", "Build-Log"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .background { keys }
            .task(id: following && scenePhase == .active) {
                // In the background the loop rests: no battery, no API calls (IDEEN-74 803).
                while following && running && scenePhase == .active && !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(followEvery))
                    if following && running && !Task.isCancelled {
                        // The state first, so the log read after it holds the last lines of an ended build.
                        let id = deployId
                        var state: String?
                        if let id, !store.demo { state = try? await store.status(current, id) }
                        await load(clear: false)
                        if !followPaused, let last = lines?.lines.indices.last { go(to: last, end: true) }
                        if let id, let state, DeployRule.over(state) { ended = (id, state.lowercased()) }
                    }
                }
            }
            .onChange(of: following) { _, on in if on { followPaused = false; finished = nil } }
            .onChange(of: running) { was, now in
                guard was, !now, following else { return }
                // The build ended while followed: said and shown, then the last log read once more.
                let text = endState == "canceled" ? L("Build finished: canceled", "Build fertig: abgebrochen")
                    : failedDeploy ? L("Build finished: failed", "Build fertig: fehlgeschlagen") : L("Build finished: ready", "Build fertig: bereit")
                finished = text
                following = false
                AccessibilityNotification.Announcement(text).post()
                Task { await load(clear: false) }
            }
            // A log that is not there yet while the deploy builds: read again by itself instead of a button to hammer.
            .task(id: log?.problem != nil && running) {
                while log?.problem != nil && running && !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled && log?.problem != nil { await load(clear: false) }
                }
            }
            .task(id: search) {
                if !search.text.isEmpty {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                }
                applied = search
            }
            .onChange(of: applied) { rebuild() }
            .onChange(of: showAll) { rebuild() }
            .onChange(of: foldInstall) { rebuild(keepPlace: true) }
            // "Copied" is said once and goes back to "Copy" (IDEEN-12 C44).
            .task(id: copied) {
                guard copied else { return }
                AccessibilityNotification.Announcement(L("Copied, clears in 10 minutes", "Kopiert, wird in 10 Minuten gelöscht")).post()
                try? await Task.sleep(for: .seconds(3))
                copied = false
            }
            .task {
                // Back from a sheet or a pushed view: the log and the place in it stay.
                if log == nil { await load() }
            }
            .task {
                try? await Task.sleep(for: .seconds(10))
                slow = true
            }
            .sheet(isPresented: $selecting) { selectSheet }
            // The demo tour ticks its second step once a build log was open.
            .onAppear { if store.demo { UserDefaults.standard.set(true, forKey: DemoTour.logKey) } }
    }

    @ViewBuilder private var content: some View {
        if let log {
            if let problem = log.problem { problemView(problem) }
            else if let v = lines { logView(log, v) }
            else { loadingView }
        } else { loadingView }
    }

    private var savedCopy: BuildLog? { LogCache.load(project.key, deploy: record?.id ?? project.latestId) }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView().accessibilityHidden(true)
            Text(L("Reading the log from \(project.provider.rawValue) …", "Log wird von \(project.provider.rawValue) gelesen …"))
                .font(.footnote).foregroundStyle(.secondary)
            // A slow read with a copy on the phone: that one at once (IDEEN-74 797).
            if slow, let saved = savedCopy {
                Button(L("Show saved copy", "Gespeicherte Kopie zeigen")) { show(saved) }.buttonStyle(.bordered)
            }
        }
        .padding()
    }

    private func problemView(_ problem: String) -> some View {
        let offline = store.offline
        let title = offline ? L("Offline", "Offline") : running ? L("No log yet", "Noch kein Log") : L("No log", "Kein Log")
        let icon = offline ? "wifi.slash" : running ? "hourglass" : "doc.text.magnifyingglass"
        return ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: { Text(problem) } actions: {
            // A log that is not there yet (a deploy that just started) or a failed read: ask again (IDEEN-12 C50).
            Button {
                Task { retrying = true; await load(clear: false); retrying = false }
            } label: {
                if retrying { ProgressView().accessibilityLabel(L("Loading log", "Log wird geladen")) } else { Text(L("Try again", "Erneut versuchen")) }
            }
            .buttonStyle(.borderedProminent).disabled(retrying)
            if let u = current.dashboardURL {
                Link(destination: u) { Label(L("Open in dashboard", "Im Dashboard öffnen"), systemImage: "safari") }
            }
            ShareLink(item: project.shownName + " (" + project.provider.rawValue + "): " + problem) {
                Label(L("Share the message", "Meldung teilen"), systemImage: "square.and.arrow.up")
            }.managedShare()
        }
    }

    private func logView(_ log: BuildLog, _ v: LogLines) -> some View {
        ScrollViewReader { scroller in
            ScrollView(wrap ? .vertical : [.vertical, .horizontal]) {
                if !applied.isEmpty && hits.isEmpty {
                    // Nothing found: only that, not the counts and the hint above an empty list.
                    ContentUnavailableView.search(text: applied.text)
                } else {
                    header(v)
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if voiceOver {
                            ForEach(LogLines.spokenBlocks(shownIndices, kinds: v.kinds, hits: hits), id: \.[0]) { block in blockRows(v, block) }
                        } else {
                            ForEach(shownIndices, id: \.self) { i in lineRow(v, i) }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
            .overlay(alignment: .trailing) { if applied.isEmpty { errorMarks(v) } }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { old, new in
                // Up: follow pauses and the bar comes back. Down: the bar makes room (not for VoiceOver).
                if new < old - 12 { followPaused = following; barHidden = false }
                else if new > old + 12 && !voiceOver && !following { barHidden = true }
            }
            .refreshable { await load(clear: false) }
            .searchable(text: $search.text, prompt: L("Find in the log", "Im Log suchen"))
            .searchFocused($searchFocus)
            .accessibilityRotor(L("Error lines", "Fehlerzeilen")) {
                ForEach(v.errorLines, id: \.self) { i in AccessibilityRotorEntry(Text(v.lines[i]), id: i) }
            }
            .safeAreaInset(edge: .bottom) { if !barHidden { bar(log, v) } }
            .onChange(of: aim) { _, a in
                guard let a else { return }
                withAnimation(reduceMotion ? nil : .default) { scroller.scrollTo(a.line, anchor: a.end ? .bottom : .center) }
                if !a.end { focusedLine = a.line }
            }
        }
    }

    @ViewBuilder private func header(_ v: LogLines) -> some View {
        // The counts of the lines shown (the whole log when it is shown); a tap goes to the next error line.
        if let t = HistoryInsight.logCountText(v.counts) {
            Button {
                if let e = v.nextError(after: errorCursor) { errorCursor = e; go(to: e) }
            } label: {
                Label(t, systemImage: "arrow.down.circle").font(.footnote)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal)
            .accessibilityHint(L("Goes to the next error line", "Springt zur nächsten Fehlerzeile"))
        }
        if let sha = record?.sha, !sha.isEmpty {
            ShaRow(label: L("Commit", "Commit"), sha: sha, repo: project.repo, at: record?.at)
                .font(.footnote).padding(.horizontal)
        }
        if let hint, !hintClosed { HintCard(hint: hint, store: store, project: current, onClose: { hintClosed = true }) }
    }

    /// With VoiceOver: a block of plain lines is one element, with the error line one action away.
    @ViewBuilder private func blockRows(_ v: LogLines, _ block: [Int]) -> some View {
        if block.count == 1 {
            lineRow(v, block[0]).accessibilityActions { errorLineAction(v) }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(block, id: \.self) { i in lineRow(v, i) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(v.spoken(block))
            .accessibilityHidden(block.allSatisfy { LogLines.decorative(v.lines[$0]) })
            .accessibilityActions {
                errorLineAction(v)
                Button(L("Copy these lines", "Diese Zeilen kopieren")) { copyLocal(block.map { v.lines[$0] }.joined(separator: "\n")) }
            }
        }
    }

    @ViewBuilder private func errorLineAction(_ v: LogLines) -> some View {
        if let e = v.errorAt {
            Button(L("Read error line", "Fehlerzeile vorlesen")) { AccessibilityNotification.Announcement(v.lines[e]).post() }
        }
    }

    private func lineRow(_ v: LogLines, _ i: Int) -> some View {
        let l = v.lines[i]
        let kind = v.kinds[i]
        let first = i == v.errorAt
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if lineNumbers {
                Text(verbatim: String(i + 1)).foregroundStyle(.secondary).frame(minWidth: 36, alignment: .trailing)
            }
            Text(styled(l))
                .foregroundStyle(first ? Color.errorText : Color.primary)
                .fontWeight(first ? .bold : .regular)
                .fixedSize(horizontal: !wrap, vertical: false)
        }
        .font(logFont)
        .padding(.horizontal, 2)
        .background(kind == .error ? Color.errorText.opacity(0.08) : kind == .warning ? Color.orange.opacity(0.1) : Color.clear)
        .accessibilityElement(children: .ignore)
        // Colour is no information for VoiceOver: an error or warning line says so (IDEEN-12 C45).
        .accessibilityLabel(kind == .error ? L("Error: ", "Fehler: ") + l : kind == .warning ? L("Warning: ", "Warnung: ") + l : l)
        .accessibilityHidden(LogLines.decorative(l))
        .accessibilityFocused($focusedLine, equals: i)
        .id(i)
        .contextMenu {
            Button { copyLocal(l) } label: { Label(L("Copy line", "Zeile kopieren"), systemImage: "doc.on.doc") }
            if let e = v.errorAt, e != i {
                Button { copyLocal(v.lines[min(i, e)...max(i, e)].joined(separator: "\n")) } label: {
                    Label(L("Copy from here to the error", "Von hier bis zum Fehler kopieren"), systemImage: "text.append")
                }
            }
        }
    }

    /// A time at the start in grey, search hits marked.
    private func styled(_ l: String) -> AttributedString {
        guard !l.isEmpty else { return AttributedString(" ") }
        var out = AttributedString()
        for p in LogPiece.pieces(l, timeEnd: LogLines.timestampEnd(l), hits: applied.isEmpty ? [] : applied.ranges(in: l)) {
            var a = AttributedString(p.text)
            switch p.kind {
            case .plain: break
            case .time: a.foregroundColor = .secondary
            case .hit: a.backgroundColor = Color.yellow.opacity(0.45)
            }
            out += a
        }
        return out
    }

    /// Marks at the edge where the error lines are in a long log.
    @ViewBuilder private func errorMarks(_ v: LogLines) -> some View {
        let marks = Array(v.errorLines.prefix(200))
        if v.lines.count > 80 && !marks.isEmpty {
            GeometryReader { g in
                ForEach(marks, id: \.self) { i in
                    Capsule().fill(Color.errorText).frame(width: 3, height: 3)
                        .position(x: 2, y: g.size.height * CGFloat(i) / CGFloat(max(v.lines.count - 1, 1)))
                }
            }
            .frame(width: 4).padding(.vertical, 12).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func jumpToError(_ log: BuildLog, _ v: LogLines) {
        // The error line among the hits: the search stays. Else it is cleared (and said), back to the lines around the error.
        if let e = v.errorAt, applied.isEmpty || shownIndices.contains(e) { go(to: e); return }
        let hadSearch = !search.text.isEmpty
        search.text = ""
        applied = search
        rebuild()
        if hadSearch { AccessibilityNotification.Announcement(L("Search cleared", "Suche gelöscht")).post() }
        if let e = lines?.errorAt { Task { @MainActor in await Task.yield(); go(to: e) } }
    }

    private func step(_ forward: Bool) {
        hitAt = LogSearch.step(hitAt, count: hits.count, forward: forward)
        if let h = hitAt { go(to: hits[h]) }
    }

    private var scopeText: String {
        showAll || !applied.isEmpty ? L("The whole log (at most the last 60,000 characters).", "Das ganze Log (höchstens die letzten 60.000 Zeichen).")
            : log?.errorAt != nil ? L("From shortly before the first error line.", "Ab kurz vor der ersten Fehlerzeile.")
            : L("The last 60 lines.", "Die letzten 60 Zeilen.")
    }

    private func bar(_ log: BuildLog, _ v: LogLines) -> some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 4) {
                if let finished { Label(finished, systemImage: "flag.checkered").font(.footnote.bold()) }
                if let saved = log.savedAt { savedRow(saved) }
                if let reloadProblem { Text(reloadProblem).font(.footnote).foregroundStyle(Color.warningText) }
                if applied.invalid {
                    Text(L("Not a valid regular expression.", "Kein gültiger regulärer Ausdruck.")).font(.footnote).foregroundStyle(Color.warningText)
                }
                if !hits.isEmpty { hitRow }
                HStack(spacing: 16) {
                    if v.errorAt != nil || log.errorAt != nil {
                        Button { jumpToError(log, v) } label: {
                            Label(L("Jump to the error", "Zum Fehler springen"), systemImage: "arrow.down.to.line").frame(minHeight: 44)
                        }
                        .keyboardShortcut("e")
                    }
                    if log.errorAt != nil {
                        ShareLink(item: FailureHint.shareText(project: project.shownName, platform: project.provider.rawValue, lines: log.lines,
                                                              errorAt: log.errorAt, german: appIsGerman, at: record?.at, sha: record?.sha)) {
                            Label(L("Share the error", "Fehler teilen"), systemImage: "square.and.arrow.up").frame(minHeight: 44)
                        }.managedShare()
                    }
                }
                .font(.footnote)
                if excerptOnly {
                    Picker(L("Show", "Zeigen"), selection: $showAll) {
                        Text(L("Around the error", "Um den Fehler")).tag(false)
                        Text(L("Whole log", "Ganzes Log")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                note
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity).background(.bar)
    }

    private func savedRow(_ saved: Date) -> some View {
        HStack {
            Label(LogLines.savedLabel(saved, locale: appLocale) + " · " + (store.offline ? L("offline", "offline") : L("the read failed", "das Lesen schlug fehl")),
                  systemImage: "internaldrive").foregroundStyle(Color.warningText)
            if !store.offline {
                Button(L("Load the current log", "Aktuelles Log laden")) { Task { await load(clear: false) } }.frame(minHeight: 44)
            }
        }
        .font(.footnote)
    }

    private var hitRow: some View {
        HStack(spacing: 12) {
            Text(hitAt.map { L("\($0 + 1) of \(hits.count)", "\($0 + 1) von \(hits.count)") } ?? plural(hits.count, ("matching line", "Trefferzeile"), ("matching lines", "Trefferzeilen")))
                .font(.footnote).monospacedDigit()
            Button { step(false) } label: { Image(systemName: "chevron.up").frame(minWidth: 44, minHeight: 44) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .accessibilityLabel(L("Previous match", "Vorheriger Treffer"))
            Button { step(true) } label: { Image(systemName: "chevron.down").frame(minWidth: 44, minHeight: 44) }
                .keyboardShortcut("g")
                .accessibilityLabel(L("Next match", "Nächster Treffer"))
        }
    }

    /// What the lines are and the masking caveat once, not repeated in every variant. At the largest text sizes it
    /// folds behind a button, so the log keeps the screen.
    @ViewBuilder private var note: some View {
        if typeSize.isAccessibilitySize && !noteOpen {
            Button { noteOpen = true } label: { Label(L("About these lines", "Zu diesen Zeilen"), systemImage: "info.circle").frame(minHeight: 44) }
                .font(.footnote)
        } else {
            Text(scopeText).font(.footnote).foregroundStyle(.secondary)
            Text(L("Secrets are masked as well as known, check before sharing.", "Geheimnisse sind so gut wie möglich maskiert, vor dem Teilen prüfen."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(L("Build log", "Build-Log")).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
        if running {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $following) {
                    Label(L("Follow", "Folgen"), systemImage: "dot.radiowaves.left.and.right")
                        .symbolEffect(.pulse, isActive: following && !reduceMotion)
                }
                .toggleStyle(.button)
                .accessibilityValue(following ? L("on", "an") : L("off", "aus"))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            // iPhone: one menu. iPad: copy and share beside it.
            if sizeClass == .regular {
                HStack {
                    if let full = log?.full, !full.isEmpty {
                        Menu { copyItems(full) } label: { copyLabel }
                        ShareLink(item: TextFile(name: LogLines.fileName(project.shownName, "build.log"), text: full),
                                  preview: SharePreview(LogLines.fileName(project.shownName, "build.log"))) {
                            Label(L("Share the masked log", "Maskiertes Log teilen"), systemImage: "square.and.arrow.up")
                        }.managedShare()
                    }
                    Menu { viewItems } label: { Label(L("View", "Ansicht"), systemImage: "textformat.size") }
                }
            } else {
                Menu {
                    if let full = log?.full, !full.isEmpty {
                        Section { copyItems(full) }
                        ShareLink(item: TextFile(name: LogLines.fileName(project.shownName, "build.log"), text: full),
                                  preview: SharePreview(LogLines.fileName(project.shownName, "build.log"))) {
                            Label(L("Share the masked log", "Maskiertes Log teilen"), systemImage: "square.and.arrow.up")
                        }.managedShare()
                    }
                    Section { viewItems }
                } label: { Label(L("More", "Mehr"), systemImage: copied ? "checkmark.circle" : "ellipsis.circle") }
            }
        }
    }

    private var copyLabel: some View {
        Label(copied ? L("Copied", "Kopiert") : L("Copy", "Kopieren"), systemImage: copied ? "checkmark" : "doc.on.doc")
    }

    /// The whole log, the lines found, or the part around the error: the masked text only (IDEEN-12 C50).
    @ViewBuilder private func copyItems(_ full: String) -> some View {
        Button { copyLocal(full) } label: { Label(L("Copy the whole log", "Ganzes Log kopieren"), systemImage: "doc.on.doc") }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        if let v = lines, !hits.isEmpty {
            Button { copyLocal(hits.map { v.lines[$0] }.joined(separator: "\n")) } label: {
                Label(L("Copy the matching lines", "Trefferzeilen kopieren"), systemImage: "text.magnifyingglass")
            }
        }
        if let log, log.errorAt != nil {
            Button { copyLocal(log.lines.joined(separator: "\n")) } label: {
                Label(L("Copy around the error", "Um den Fehler kopieren"), systemImage: "exclamationmark.triangle")
            }
        }
        Button { selecting = true } label: { Label(L("Select text …", "Text auswählen …"), systemImage: "selection.pin.in.out") }
    }

    @ViewBuilder private var viewItems: some View {
        Button { Task { await load(clear: false) } } label: { Label(L("Reload", "Neu laden"), systemImage: "arrow.clockwise") }
            .keyboardShortcut("r")
        Button { if let first = shownIndices.first { go(to: first) } } label: { Label(L("Top", "Anfang"), systemImage: "arrow.up.to.line") }
            .keyboardShortcut(.upArrow, modifiers: .command)
        Button { if let last = shownIndices.last { followPaused = false; go(to: last, end: true) } } label: { Label(L("End", "Ende"), systemImage: "arrow.down.to.line") }
            .keyboardShortcut(.downArrow, modifiers: .command)
        Toggle(L("Line numbers", "Zeilennummern"), isOn: $lineNumbers)
        Toggle(L("Wrap lines", "Zeilen umbrechen"), isOn: $wrap)
        Toggle(L("Open at the error", "Beim Fehler öffnen"), isOn: $jumpOnOpen)
        Toggle(L("Fold the dependency install", "Installation der Abhängigkeiten einklappen"), isOn: $foldInstall)
        Button { fontStep = min(fontStep + 1, 4) } label: { Label(L("Larger text", "Größere Schrift"), systemImage: "plus.magnifyingglass") }
            .keyboardShortcut("+").disabled(fontStep >= 4)
        Button { fontStep = max(fontStep - 1, 0) } label: { Label(L("Smaller text", "Kleinere Schrift"), systemImage: "minus.magnifyingglass") }
            .keyboardShortcut("-").disabled(fontStep <= 0)
        Section(L("Search", "Suche")) {
            Toggle(L("Match case", "Groß-/Kleinschreibung beachten"), isOn: $search.caseSensitive)
            Toggle(L("Regular expression", "Regulärer Ausdruck"), isOn: $search.regex)
            Toggle(L("Show 2 lines around", "2 Zeilen drumherum"), isOn: Binding(get: { search.context > 0 }, set: { search.context = $0 ? 2 : 0 }))
        }
    }

    /// Keys without a visible button: ⌘F for the search.
    private var keys: some View {
        Button("") { searchFocus = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
    }

    /// Lines over several lines picked by hand: a read-only text view of what is shown.
    private var selectSheet: some View {
        NavigationStack {
            TextEditor(text: .constant(lines.map { v in shownIndices.map { v.lines[$0] }.joined(separator: "\n") } ?? ""))
                .font(logFont)
                .navigationTitle(L("Select text", "Text auswählen"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { selecting = false } } }
        }
    }
}

/// A text shared as a file (a log), so mail gets an attachment instead of a wall of text.
struct TextFile: Transferable {
    let name: String
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { f in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(f.name)
            try Data(f.text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            // A copy to share, in the temporary folder: never part of a backup.
            var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
            return SentTransferredFile(url)
        }
    }
}

/// A table shared as a .csv file, so it opens in Numbers or Excel.
struct CSVFile: Transferable {
    let name: String
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { f in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(f.name)
            try Data(f.text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            // A copy to share, in the temporary folder: never part of a backup.
            var u = url, v = URLResourceValues(); v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
            return SentTransferredFile(url)
        }
    }
}
