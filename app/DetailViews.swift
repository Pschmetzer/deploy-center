// Deploy Center — The build log and the details of one project.

import SwiftUI
import AppKit
import Charts
import UserNotifications
import ServiceManagement
import CryptoKit

extension View {
    /// Right click: the link itself, for a browser of your choice. Not in demo mode: it names the repo.
    @ViewBuilder func copyLinkMenu(_ url: URL) -> some View {
        if Demo.on { self } else { contextMenu { Button(L("Copy link", "Link kopieren")) { Pasteboard.copy(url.absoluteString) } } }
    }
}

// MARK: - Where a repo lives

/// GitHub or GitLab, from the script's repo string (lib/githost.sh): GitHub repos are "owner/name",
/// GitLab ones carry their host ("gitlab.com/group/name", or a self-managed host, which may have
/// no dot). A GitHub repo never has three parts, so three or more start with a host.
enum GitHost: Equatable {
    case github
    case gitlab(host: String)

    init(repo: String?) {
        let parts = (repo ?? "").split(separator: "/")
        // "https:" in front is a URL's scheme, not a host.
        if parts.count >= 3, !parts[0].hasSuffix(":"), !["github.com", "www.github.com"].contains(parts[0].lowercased()) {
            self = .gitlab(host: String(parts[0]))
        } else { self = .github }
    }
    init(_ item: Item) { self.init(repo: item.repo) }

    /// "GitHub" or "GitLab", for "On GitHub", "Asking GitLab …".
    var name: String { self == .github ? "GitHub" : "GitLab" }

    /// The repo's web page.
    static func web(_ repo: String) -> String {
        switch GitHost(repo: repo) {
        case .github:
            var path = repo
            for p in ["github.com/", "www.github.com/"] where path.lowercased().hasPrefix(p) { path.removeFirst(p.count) }
            return "https://github.com/" + path
        case .gitlab: return "https://" + repo
        }
    }
    /// A pull request (GitHub) or merge request (GitLab) by its number.
    static func prURL(_ repo: String, _ n: Int) -> URL? {
        URL(string: web(repo) + (GitHost(repo: repo) == .github ? "/pull/\(n)" : "/-/merge_requests/\(n)"))
    }
    /// "#12" on GitHub, "!12" on GitLab, as each site writes it.
    static func prLabel(_ repo: String?, _ n: Int) -> String { GitHost(repo: repo) == .github ? "#\(n)" : "!\(n)" }
    // The compare link is `Item.compareURL`, built on `web` above.
}

// MARK: - Build log

struct BuildLog: View {
    @ObservedObject var store: Store
    /// The row as it was when the sheet opened; `live` follows the store.
    let item: Item
    /// Opened from a search hit: this line is marked and scrolled to.
    var line: Int? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage("demoMode") private var demoMode = false
    @State private var text: String?
    @State private var lines: [String] = []
    @State private var firstError: Int?
    @State private var error: String?
    @State private var onlyErrors = false
    /// Off: the log stays where the reader left it, however much is added.
    @State private var follow = true
    @State private var askRebuild = false
    @State private var jump = 0
    @State private var nextError = 0
    /// "Error 3 of 12": where the arrows stand in the log (empty until one was used).
    @State private var errorPosition = ""
    @State private var prevError = 0
    @State private var attempt = 0
    /// The last lines first; "Load more" asks for ten times as many.
    @State private var lineCount = 200
    @State private var loadingMore = false
    /// The lines as the screen shows them (scrubbed in demo mode), made once per load.
    @State private var shownLines: [String] = []
    /// ⌘+ and ⌘− in the log; remembered.
    @AppStorage("logFontSize") private var fontSize = Double(NSFont.smallSystemFontSize)
    /// When the log on screen was read, and since when reading it again fails.
    @State private var loadedAt: Date?
    @State private var reloadFailed: Date?

    private var live: Item { store.items[item.platform]?.first { $0.id == item.id } ?? item }
    /// What failed in this run, so "Build again" repeats it: a failed preview stays a preview, with its commit and cache
    /// choice (as the row's retry does), instead of going live. Nil for a failure read from the platform.
    private var rebuildJob: Store.Job? {
        if case .deploy(let j)? = store.failedAttempt(live) { return j }
        return nil
    }

    private func copy(_ s: String) { Pasteboard.copy(s) }

    /// Changes when a deploy starts or ends, so the log is read again then and not on every poll.
    private var reloadKey: String { "\(attempt)|\(lineCount)|\(live.state.isActive)|\(live.lastAt?.timeIntervalSince1970 ?? 0)|\(live.state == .idle)" }

    var body: some View {
        let live = self.live
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Build log: ", "Build-Log: ") + Demo.mask(live.name)).font(.headline)
                    // Which deploy this is: the commit and when, or that it is still running.
                    Text([subtitle(live), cutNote].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if live.state.isActive {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                    Toggle(L("Follow", "Folgen"), isOn: $follow).toggleStyle(.button).controlSize(.small)
                        .help(L("Scroll to the newest line while the build runs", "Beim laufenden Build zur neuesten Zeile springen"))
                }
                Spacer()
                if let text {
                    // Loading more lines: say so, the click would look dead otherwise.
                    if loadingMore { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                    Button(L("View in the dashboard", "Im Dashboard ansehen")) { openDashboard(live, store) }
                        .help(L("The platform's own page shows the whole build log", "Die Seite der Plattform zeigt das ganze Build-Log"))
                    if lines.count >= lineCount - 1, let more = Self.nextLineCount(after: lineCount) {
                        Button(L("Load more (\(more))", "Mehr laden (\(more))")) { lineCount = more; loadingMore = true }
                            .help(L("Up to \(more) lines instead of the last \(lineCount)", "Bis zu \(more) Zeilen statt der letzten \(lineCount)"))
                    }
                    Toggle(L("Errors only", "Nur Fehler"), isOn: $onlyErrors).toggleStyle(.button)
                        .disabled(firstError == nil)
                        .help(firstError == nil ? L("No error line found in this log", "In diesem Log wurde keine Fehlerzeile gefunden") : L("Show only the lines around errors", "Nur Zeilen um Fehler zeigen"))
                    LogDiffButton(item: live, lines: lines)
                    ClaudeMenu(store: store, item: live, waiting: false)
                    // The two copies in one menu: the header had too many buttons.
                    Menu(L("Copy", "Kopieren")) {
                        Button(L("Copy the log", "Log kopieren")) {
                            let t = LogTools.maskSecrets(text)
                            copied(Demo.on ? LogTools.maskPlaces(Demo.scrub(t, items: [live])) : t)
                        }
                        Button(L("Save the log as a file …", "Log als Datei speichern …")) {
                            let t = LogTools.maskSecrets(text)
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = Demo.file(live.name) + "-build.log"
                            guard panel.runModal() == .OK, let url = panel.url else { return }
                            do { try PrivateFile.write(Data((Demo.on ? LogTools.maskPlaces(Demo.scrub(t, items: [live])) : t).utf8), to: url) }
                            catch { store.show(Store.Toast(text: error.localizedDescription, ok: false)) }
                        }
                        Button(L("Copy for Claude (prompt with the error)", "Für Claude kopieren (Prompt mit Fehler)")) {
                            var msg: String?
                            if case .failed(let m) = live.state { msg = m }
                            // In demo mode the stand-ins, like on screen: a pasted prompt is seen in the demo too.
                            if Demo.on {
                                copied(LogTools.claudePrompt(name: Demo.mask(live.name), repo: live.repo.map(Demo.mask), ref: live.ref, sha: live.headSha,
                                                             message: msg.map { Demo.scrub($0, items: [live]) }, log: Demo.scrub(text, items: [live])))
                            } else {
                                Task {
                                    let files = await SinceGreen.files(name: live.name, repo: live.repo, sha: live.headSha)
                                    copied(LogTools.claudePrompt(name: live.name, repo: live.repo, ref: live.ref, sha: live.headSha, message: msg, log: text, files: files))
                                }
                            }
                        }
                    }
                    .fixedSize()
                    .help(L("The log, or a prompt with the error and the log around it, ready to paste", "Das Log, oder ein Prompt mit Fehler und Log drumherum, zum Einfügen"))
                    // Text size, remembered: ⌘+ and ⌘−.
                    Button { fontSize = min(20, fontSize + 1) } label: { Image(systemName: "textformat.size.larger") }
                        .keyboardShortcut("+").buttonStyle(.borderless).help(L("Larger text (⌘+)", "Größere Schrift (⌘+)"))
                        .accessibilityLabel(L("Larger text", "Größere Schrift"))
                    Button { fontSize = max(8, fontSize - 1) } label: { Image(systemName: "textformat.size.smaller") }
                        .keyboardShortcut("-").buttonStyle(.borderless).help(L("Smaller text (⌘−)", "Kleinere Schrift (⌘−)"))
                        .accessibilityLabel(L("Smaller text", "Kleinere Schrift"))
                    // ⌘= is the same key as ⌘+ without ⇧; ⌘0 goes back to the usual size.
                    Button("") { fontSize = min(20, fontSize + 1) }.keyboardShortcut("=")
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                    Button("") { fontSize = Double(NSFont.smallSystemFontSize) }.keyboardShortcut("0")
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                }
                if live.failed && live.releasable && !live.state.isActive && !store.observer {
                    Button(L("Build again …", "Nochmal bauen …")) { askRebuild = true }
                }
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            .confirmationDialog(rebuildJob?.preview == true
                                ? L("Build the preview of \(Demo.mask(live.name)) again?", "Vorschau von \(Demo.mask(live.name)) nochmal bauen?")
                                : L("Build \(Demo.mask(live.name)) again and put it live?", "\(Demo.mask(live.name)) nochmal bauen und live schalten?"),
                                isPresented: $askRebuild) {
                Button(rebuildJob?.preview == true ? L("Build preview", "Vorschau bauen") : Wording.goLive) {
                    guard !store.observer else { return }
                    if let j = rebuildJob { store.retry([j]) } else { store.deployOne(live, preview: false) }
                }
                if live.platform == .render && rebuildJob?.clearCache != true {
                    Button(L("Build again without the cache", "Ohne Cache nochmal bauen")) {
                        guard !store.observer else { return }
                        let j = rebuildJob
                        store.deployOne(live, preview: j?.preview ?? false, sha: j?.sha, clearCache: true)
                    }
                }
                Button(L("Cancel", "Abbrechen"), role: .cancel) {}
            }
            Divider()
            if let error {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Demo.scrub(error, items: [live])).foregroundStyle(.secondary).textSelection(.enabled)
                    HStack {
                        Button(L("Try again", "Nochmal versuchen")) { self.error = nil; attempt += 1 }
                        // The page did not load: the platform's own page still shows the build.
                        Button(L("View in the dashboard", "Im Dashboard ansehen")) { openDashboard(live, store) }
                        if let u = ErrorHelp.url(for: error) {
                            Button(L("Help", "Hilfe")) { SafeLink.open(u) }
                                .help(L("Open the troubleshooting page for this message", "Die Hilfeseite zu dieser Meldung öffnen"))
                        }
                    }
                }
                .padding(16)
            }
            else if text != nil {
                if let reloadFailed {
                    // The log on screen is older than it looks: say so, with a way to try again.
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityHidden(true)
                        Text(L("As of \(uiTime(reloadFailed)) – reloading failed",
                               "Stand von \(uiTime(reloadFailed)) – Neuladen fehlgeschlagen"))
                        Button(L("Try again", "Nochmal")) { attempt += 1 }.buttonStyle(.link)
                        Spacer()
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 4)
                }
                if live.failed, let text { ErrorHintCard(log: text, project: FailureCauses.key(platform: live.platform.cli, name: live.name)) }
                LogText(lines: shownLines, onlyErrors: onlyErrors, firstError: firstError, jump: jump, nextError: nextError, prevError: prevError, fontSize: fontSize, line: line,
                        onPosition: { a, b in
                            let text = L("Error \(a) of \(b)", "Fehler \(a) von \(b)")
                            errorPosition = text
                            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.low.rawValue])
                        },
                        label: L("Build log of \(Demo.mask(live.name))", "Build-Log von \(Demo.mask(live.name))"), follow: follow,
                        linkBase: demoMode ? nil : LogLinks.base(repo: live.repo, sha: live.latestSha ?? live.headSha))
                // The error buttons sit in a bar under the log, so they never cover its last lines.
                if firstError != nil {
                    Divider()
                    HStack(spacing: 6) {
                        Spacer()
                        if !errorPosition.isEmpty { Text(errorPosition).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                        Button { prevError += 1 } label: { Image(systemName: "chevron.up") }
                            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                            .help(L("Previous error (⌥⌘↑)", "Voriger Fehler (⌥⌘↑)")).accessibilityLabel(L("Previous error", "Voriger Fehler"))
                        Button { nextError += 1 } label: { Image(systemName: "chevron.down") }
                            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                            .help(L("Next error (⌥⌘↓)", "Nächster Fehler (⌥⌘↓)")).accessibilityLabel(L("Next error", "Nächster Fehler"))
                        Button(L("Jump to the first error", "Zum ersten Fehler")) { jump += 1 }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(8)
                }
            } else { ProgressView().accessibilityLabel(L("Loading", "Lädt")).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        // Not wider than the main window may be (680), so the sheet never sticks out of it.
        .frame(minWidth: 640, idealWidth: 760, maxWidth: .infinity, minHeight: 420, idealHeight: 520, maxHeight: .infinity)
        // Opened from a search hit: the same window the search read (LogSearchView.linesPerProject), so the hit's line number is this log's line.
        .onAppear { if line != nil, lineCount < LogSearchView.linesPerProject { lineCount = LogSearchView.linesPerProject } }
        .task(id: reloadKey) {
            await load()
            // While the build runs, the log follows it: read again every 5 seconds.
            var quiet = 0
            while self.live.state.isActive && !Task.isCancelled {
                // 5 s while it grows, up to 20 s while nothing new comes.
                try? await Task.sleep(nanoseconds: UInt64(min(5 + quiet * 5, 20)) * 1_000_000_000)
                // The app is in the background: nobody reads, so no request until it is back.
                await PollPace.waitUntilActive()
                if Task.isCancelled { break }
                // The content, not the count: a log cut to N lines keeps its length while it grows.
                let before = lines
                await load()
                quiet = lines == before ? quiet + 1 : 0
            }
        }
        .onChange(of: demoMode) { _, _ in shownLines = scrubbed(lines) }
    }

    private func load() async {
        do {
            // Through the project's own platform, the way the store cancels and rolls back:
            // a name on two platforms is not ambiguous then.
            let data = try await Tool.run([item.platform.cli, "logs", item.id, "\(lineCount)"])
            let raw = String(decoding: data, as: UTF8.self)   // bad bytes become U+FFFD, the log is not blank
            let t = raw.isEmpty ? L("(empty)", "(leer)") : raw
            // Split, searched and scrubbed once per load, not on every redraw.
            let l = t.components(separatedBy: "\n")
            if l != lines { lines = l; firstError = LogTools.firstErrorLine(l); shownLines = scrubbed(l) }
            text = t; self.error = nil; loadedAt = Date(); reloadFailed = nil; loadingMore = false
        } catch {
            loadingMore = false
            if text == nil { self.error = error.localizedDescription } else { reloadFailed = loadedAt ?? Date() }
        }
    }

    private func scrubbed(_ l: [String]) -> [String] { Demo.on ? l.map { Demo.scrub($0, items: [live]) } : l }

    private func copied(_ s: String) {
        copy(s)
        AccessibilityNotification.Announcement(L("Copied", "Kopiert")).post()
        store.show(Store.Toast(text: L("Copied", "Kopiert"), ok: true))
    }

    /// The steps of "Load more". 2000 is the most Vercel hands out for one build.
    nonisolated static func nextLineCount(after n: Int) -> Int? { n < 1000 ? 1000 : (n < 2000 ? 2000 : nil) }

    /// Says in the header that the log on screen is only its end.
    private var cutNote: String {
        guard lines.count >= lineCount - 1 else { return "" }
        let cut = L("only the last \(lineCount) lines", "nur die letzten \(lineCount) Zeilen")
        return Self.nextLineCount(after: lineCount) != nil ? cut : cut + L(", the rest is in the dashboard", ", der Rest steht im Dashboard")
    }

    private func subtitle(_ i: Item) -> String {
        if i.state.isActive { return L("Running now – the log follows", "Läuft gerade – das Log läuft mit") }
        var parts: [String] = []
        if let s = i.lastSha { parts.append(String(s.prefix(7))) }
        if let at = i.lastAt { parts.append(Row.ago(at)) }
        if let st = i.lastState, !st.isEmpty { parts.append(Row.stateText(st)) }
        return parts.joined(separator: " · ")
    }
}

/// The log as one text view: several lines can be marked and copied at once, which a list of
/// separate lines does not allow. Set again only when the lines or the filter change, so a poll
/// in the background keeps the selection and the scroll position.
/// GitHub's details of a project, kept for 60 seconds per repo, deployed commit and branch.
@MainActor enum DetailsCache {
    private static var entries: [String: (at: Date, details: Details)] = [:]
    static func hit(_ key: String) -> Details? {
        guard let e = entries[key], Date().timeIntervalSince(e.at) < 60 else { return nil }
        return e.details
    }
    static func when(_ key: String) -> Date? { entries[key]?.at }
    /// However old: shown at once while the fresh answer is on its way.
    static func stale(_ key: String) -> Details? { entries[key]?.details }
    static func put(_ key: String, _ d: Details) {
        if entries.count > 40 { entries = entries.filter { Date().timeIntervalSince($0.value.at) < 60 } }
        entries[key] = (Date(), d)
    }
}

struct LogText: NSViewRepresentable {
    let lines: [String]
    let onlyErrors: Bool
    let firstError: Int?
    let jump: Int
    var nextError = 0
    var prevError = 0
    var fontSize = Double(NSFont.smallSystemFontSize)
    /// A line (from 1) to mark once, when the log first shows.
    var line: Int? = nil
    /// Told where the error cursor stands after a jump or an arrow: (number from 1, how many errors).
    var onPosition: ((Int, Int) -> Void)? = nil
    /// What VoiceOver calls the text view ("Build log of shop").
    var label = ""
    /// Keep the newest line in view.
    var follow = true
    /// The repo at the deployed commit (LogLinks.base): file paths in the log open there.
    var linkBase: URL? = nil
    @Environment(\.accessibilityDifferentiateWithoutColor) private var noColour

    /// An error line as the log shows it: with "Differentiate without colour" a mark in front, not red alone.
    static func shown(_ line: String, bad: Bool, noColour: Bool) -> String { bad && noColour ? "✖ " + line : line }

    final class Coordinator { var follow = true; var shown: [String]?; var filter = false; var noColour = false; var jump = 0; var errorRange: NSRange?; var size = 0.0; var marked = false
        // Error flags are worked out once per text, not on every update; the ranges serve next/previous.
        var firstError: Int?; var flagsFor: [String]?; var flags: [Bool] = []; var errorRanges: [NSRange] = []; var cursor = -1; var next = 0; var prev = 0
        @MainActor lazy var rotor = LogErrorRotor { [weak self] in self?.errorRanges ?? [] } }
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// How many lines went from the front of `old` when `new` continues it (0: none, it only grew); nil when it does not.
    static func overlap(_ old: [String], _ new: [String]) -> Int? {
        // The log ends in an empty line, which every new load moves.
        let old = old.last == "" ? Array(old.dropLast()) : old
        guard !old.isEmpty, !new.isEmpty else { return nil }
        // The longest end of `old` that starts `new`, found in one walk (KMP): many equal or blank lines cost nothing extra.
        var back = [Int](repeating: 0, count: new.count), m = 0
        for i in 1..<new.count {
            while m > 0 && new[i] != new[m] { m = back[m - 1] }
            if new[i] == new[m] { m += 1 }
            back[i] = m
        }
        m = 0
        for line in old {
            while m > 0 && (m == new.count || line != new[m]) { m = back[m - 1] }
            if line == new[m] { m += 1 }
        }
        return m > 0 ? old.count - m : nil
    }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSTextView.scrollableTextView()
        if let tv = sv.documentView as? NSTextView {
            tv.isEditable = false; tv.isSelectable = true; tv.drawsBackground = false
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.isAutomaticLinkDetectionEnabled = false
            tv.usesFindBar = true; tv.isIncrementalSearchingEnabled = true
            context.coordinator.rotor.attach(to: tv)
        }
        sv.drawsBackground = false
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? NSTextView else { return }
        if tv.accessibilityLabel() != label { tv.setAccessibilityLabel(label) }
        let c = context.coordinator
        if c.shown != lines || c.filter != onlyErrors || c.size != fontSize || c.noColour != noColour {
            // Follow the end only when the reader was there (or on the first fill); a filter change
            // goes to the first error; a size change keeps the place.
            let first = c.shown == nil, filterChanged = c.filter != onlyErrors, sizeChanged = c.size != fontSize && !first
            let visible = sv.contentView.documentVisibleRect
            let atEnd = first || (follow && visible.maxY >= tv.bounds.height - 30)
            // Only new lines at the end: they are appended, so a marked text and the find indicator stay.
            let old = c.shown ?? []
            let appendOnly = !first && !filterChanged && !sizeChanged && c.noColour == noColour && c.firstError == firstError
                && lines.count >= old.count && Array(lines.prefix(old.count)) == old && tv.textStorage != nil
            // Past the line limit the log loses lines at the front as new ones come: cut those and append,
            // so a marked text and the find indicator stay.
            var dropped: Int? = nil
            if !appendOnly && !first && !filterChanged && !sizeChanged && !onlyErrors && c.noColour == noColour {
                dropped = Self.overlap(old, lines)
                if let k = dropped, c.firstError.map({ $0 - k }) != firstError { dropped = nil }
            }
            var appendFrom = appendOnly ? old.count : 0
            if let dropped, let storage = tv.textStorage {
                let cut = old.prefix(dropped).reduce(0) { $0 + (Self.shown($1, bad: LogTools.isErrorLine($1), noColour: noColour) as NSString).length + 1 }
                storage.deleteCharacters(in: NSRange(location: 0, length: min(cut, storage.length)))
                if old.last == "", storage.length > 0 { storage.deleteCharacters(in: NSRange(location: storage.length - 1, length: 1)) }
                appendFrom = (old.last == "" ? old.count - 1 : old.count) - dropped
                c.errorRanges = c.errorRanges.compactMap { $0.location >= cut ? NSRange(location: $0.location - cut, length: $0.length) : nil }
                c.errorRange = c.errorRange.flatMap { $0.location >= cut ? NSRange(location: $0.location - cut, length: $0.length) : nil }
                c.cursor = -1
            }
            let grows = appendOnly || dropped != nil
            let base = grows ? (tv.textStorage?.length ?? 0) : 0, from = appendFrom
            c.shown = lines; c.filter = onlyErrors; c.size = fontSize; c.noColour = noColour; c.firstError = firstError
            let font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
            let bold = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .bold)
            let out = NSMutableAttributedString()
            if !grows { c.errorRange = nil; c.errorRanges = []; c.cursor = -1 }
            if c.flagsFor != lines { c.flags = lines.map(LogTools.isErrorLine); c.flagsFor = lines }
            for (n, raw) in lines.enumerated() where n >= from {
                let bad = c.flags[n]
                if onlyErrors && !bad { continue }
                let line = Self.shown(raw, bad: bad, noColour: noColour)
                var attrs: [NSAttributedString.Key: Any] = [.font: bad && noColour ? bold : font,
                                                            .foregroundColor: bad ? NSColor.dangerText : NSColor.textColor]
                if n == firstError { attrs[.backgroundColor] = NSColor.systemRed.withAlphaComponent(0.12) }
                let start = base + out.length
                let text = NSMutableAttributedString(string: line + "\n", attributes: attrs)
                if let linkBase { LogLinks.mark(text, base: linkBase) }
                out.append(text)
                if bad { c.errorRanges.append(NSRange(location: start, length: (line as NSString).length)) }
                if n == firstError { c.errorRange = NSRange(location: start, length: (line as NSString).length) }
            }
            if grows { tv.textStorage?.append(out) } else { tv.textStorage?.setAttributedString(out) }
            if filterChanged, let r = c.errorRange { tv.scrollRangeToVisible(r) }
            else if sizeChanged || !atEnd { tv.scroll(visible.origin) }
            else { tv.scrollToEndOfDocument(nil) }
        }
        // "Follow" switched on again: to the newest line at once.
        if c.follow != follow { c.follow = follow; if follow { tv.scrollToEndOfDocument(nil) } }
        if let line, !c.marked, !onlyErrors, line >= 1, line <= lines.count {
            c.marked = true
            let at = zip(lines, c.flags).prefix(line - 1).reduce(0) { $0 + (Self.shown($1.0, bad: $1.1, noColour: noColour) as NSString).length + 1 }
            let range = NSRange(location: at, length: (Self.shown(lines[line - 1], bad: c.flags[line - 1], noColour: noColour) as NSString).length)
            // After the first layout, so there is something to scroll.
            DispatchQueue.main.async {
                guard NSMaxRange(range) <= tv.textStorage?.length ?? 0 else { return }
                tv.setSelectedRange(range); tv.scrollRangeToVisible(range); tv.showFindIndicator(for: range)
            }
        }
        if c.jump != jump {
            c.jump = jump; c.cursor = c.errorRange.flatMap { r in c.errorRanges.firstIndex(of: r) } ?? -1
            if let r = c.errorRange { tv.scrollRangeToVisible(r); tv.showFindIndicator(for: r) }
            report(c)
        }
        // Next and previous error: the ranges are rebuilt with the text, so the place is the index.
        let step = (nextError != c.next ? 1 : 0) - (prevError != c.prev ? 1 : 0)
        c.next = nextError; c.prev = prevError
        if step != 0, !c.errorRanges.isEmpty {
            let n = c.errorRanges.count
            c.cursor = c.cursor < 0 ? (step > 0 ? 0 : n - 1) : (c.cursor + step + n) % n
            let r = c.errorRanges[c.cursor]
            tv.scrollRangeToVisible(r); tv.showFindIndicator(for: r)
            report(c)
        }
    }

    /// Tells the bar under the log which error the cursor is on (after this update, not during it).
    private func report(_ c: Coordinator) {
        guard c.cursor >= 0, let tell = onPosition else { return }
        let a = c.cursor + 1, b = c.errorRanges.count
        DispatchQueue.main.async { tell(a, b) }
    }
}

/// The platform's own page of a project: its link, else the script opens it and says when it could not.
@MainActor private func openDashboard(_ item: Item, _ store: Store) {
    if let u = item.dashboardURL { SafeLink.open(u); return }
    let id = item.id
    Task {
        do { _ = try await Tool.run(["open", id, "--dashboard"], timeout: 30) }
        catch { store.show(Store.Toast(text: Demo.scrub(Tool.shorten(error.localizedDescription), items: [item]), ok: false)) }
    }
}

// MARK: - One project in detail

/// The projects `ProjectDetail.scrub` masks, set at the start of each redraw.
final class ScrubItems { var items: [Item] = [] }

struct ProjectDetail: View {
    @ObservedObject var store: Store
    /// The row as it was when the sheet opened; `live` follows the store.
    let item: Item
    var deployCommit: ((String) -> Void)? = nil
    /// A preview of one commit (not live); offered where the platform builds previews.
    var previewCommit: ((String) -> Void)? = nil
    /// Opens the build log (the window closes this sheet first).
    var openLog: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// The monorepo hint, folded once read; remembered.
    @AppStorage("monorepoHintOpen") private var monorepoOpen = true
    /// Long lists show this many; the rest is on GitHub.
    private let listLimit = 50
    @State private var commitToDeploy: Details.Commit?
    @State private var askedAt = Date()
    @State private var confirmedCommit: String?
    /// Commits marked "not live yet" (`deploys park`), and why a mark could not be written.
    @State private var parked: [ParkedCommit] = []
    @State private var parkError: String?
    @State private var details: Details?
    @State private var error: String?
    @AppStorage("demoMode") private var demoMode = false
    @AppStorage("hideBotCommits") private var hideBots = false
    @State private var attempt = 0
    @State private var loadedAt: Date?
    @State private var reloadFailed: Date?
    /// Set while an older cached answer is on screen and the fresh one is not there yet.
    @State private var staleSince: Date?
    /// Which repo, live commit and branch the list on screen answers.
    @State private var askedKey: String?
    /// The list on screen answers an older question (a deploy ended, a commit came in): no deploy from it.
    static func showsOlder(shown: String?, asked: String) -> Bool { shown.map { $0 != asked } ?? false }
    @State private var showAllCommits = false
    /// Waiting commits listed at first; the rest behind "Show … more".
    static let commitsShown = 30
    /// Vercel's Ignored Build Step: compares with the last deployed commit, so a deploy by hand over several
    /// commits is not skipped because the newest one touched another folder. Without a previous deploy
    /// the variable is empty; then the last commit stands in, never an empty argument (that would skip).
    static let ignoredBuildStep = "git diff --quiet ${VERCEL_GIT_PREVIOUS_SHA:-HEAD^} HEAD -- ."

    private var live: Item { store.items[item.platform]?.first { $0.id == item.id } ?? item }
    private var allItems: [Item] { store.allItems }
    /// Every project, gathered once per redraw for `scrub` (it runs for each commit line).
    @State private var scrubItems = ScrubItems()
    private func scrub(_ s: String) -> String {
        guard Demo.on else { return s }
        return Demo.scrub(s, items: scrubItems.items)
    }

    /// The release notes for the clipboard; in demo mode with stand-ins, as the screen shows them.
    static func releaseNotes(_ item: Item, _ commits: [Details.Commit], all: [Item]) -> String {
        let notes = LogTools.releaseNotes(name: Demo.mask(item.name), commits: Demo.on ? commits.map {
            // No address: it names the real repo, and the notes would link to it.
            Details.Commit(sha: $0.sha, full: $0.full, url: nil, msg: Demo.scrub($0.msg, items: all), author: Demo.person($0.author),
                           bot: $0.bot, at: $0.at, pr: $0.pr)
        } : commits, prMark: GitHost(item) == .github ? "#" : "!")
        return notes
    }

    var body: some View {
        let item = self.live
        // A plain box, not state: filling it here does not ask for another redraw.
        scrubItems.items = Demo.on ? allItems : []
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Logo(domain: Demo.on ? nil : item.domain, name: Demo.mask(item.name), repo: Demo.on ? nil : item.repo)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Demo.mask(item.name)).font(.title3.weight(.semibold))
                    Text(demoMode ? item.platform.rawValue : item.detail).font(.caption).foregroundStyle(.secondary)
                    SameRepoLine(item: item, store: store)
                    if let b = store.budgetLight(item) {
                        HStack(spacing: 4) {
                            BudgetLightMark(light: b.light, budget: b.budget)
                            Text(L("Budget \(uiMoney(b.budget)) a month", "Budget \(uiMoney(b.budget)) im Monat")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if item.state.isActive { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Spacer()
                // What one does from here, without closing the sheet first.
                if staleSince == nil, let d = details, let newest = d.commits.first, deployCommit != nil, item.releasable, !item.state.isActive, newest.full != nil {
                    Button(L("Deploy …", "Deployen …")) { commitToDeploy = newest }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help(L("Put the newest waiting commit live, asks first (⌘↩)", "Den neuesten wartenden Commit live schalten, fragt vorher (⌘↩)"))
                }
                if let openLog {
                    Button { dismiss(); openLog() } label: { Image(systemName: "text.alignleft") }
                        .keyboardShortcut("l")
                        .buttonStyle(.borderless).help(L("Build log (⌘L)", "Build-Log (⌘L)")).accessibilityLabel(L("Build log", "Build-Log"))
                }
                if let u = item.link.flatMap(URL.init(string:)) {
                    Button { SafeLink.open(u) } label: { Image(systemName: "safari") }
                        .keyboardShortcut("o")
                        .buttonStyle(.borderless).help(L("Open site (⌘O)", "Seite öffnen (⌘O)")).accessibilityLabel(L("Open site", "Seite öffnen"))
                }
                Button { askedAt = Date(); attempt += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r")
                    .buttonStyle(.borderless).help(L("Ask \(GitHost(item).name) again (⌘R)", "\(GitHost(item).name) neu fragen (⌘R)")).accessibilityLabel(L("Reload", "Neu laden"))
                ClaudeMenu(store: store, item: item, waiting: !(details?.commits.isEmpty ?? true))
                if let d = details, !d.commits.isEmpty {
                    CopyButton(title: L("Copy release notes", "Release-Notes kopieren")) { Self.releaseNotes(item, d.commits, all: allItems) }
                    .help(L("The waiting commits as a list, ready for a mail or a chat message", "Die wartenden Commits als Liste, fertig für Mail oder Chat"))
                }
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            ProjectSessionHint(item: item)
            Divider()
            DeployLaterSection(store: store, item: live).padding(.horizontal, 16)
            DeployHistorySection(item: item)   // the last ten deploys from the journal
            ShippedSection(item: item, observer: store.observer)   // which PRs the next deploy takes live, and which the last ones did
            WhyNotLiveSection(item: item)   // what holds it back (deploys why --offline): lock, snooze, window, failure ...
            EnvDiffNote(item: item)   // production and preview variable names differ (switch off by default)
            ProjectCuts(project: item.platform.rawValue + "/" + item.id)   // videos cut for this project
            if let error {
                VStack(alignment: .leading, spacing: 10) {
                    Text(scrub(error)).foregroundStyle(.secondary).textSelection(.enabled)
                    HStack {
                        Button(L("Try again", "Nochmal versuchen")) { self.error = nil; askedAt = Date(); attempt += 1 }
                        // The page did not load: the platform's own page still shows the build.
                        Button(L("View in the dashboard", "Im Dashboard ansehen")) { openDashboard(live, store) }
                        if let u = ErrorHelp.url(for: error) {
                            Button(L("Help", "Hilfe")) { SafeLink.open(u) }
                                .help(L("Open the troubleshooting page for this message", "Die Hilfeseite zu dieser Meldung öffnen"))
                        }
                    }
                }
                .padding(20)
            } else if let d = details {
                if let reloadFailed {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityHidden(true)
                        Text(L("As of \(uiTime(reloadFailed)) – reloading failed",
                               "Stand von \(uiTime(reloadFailed)) – Neuladen fehlgeschlagen"))
                        Button(L("Try again", "Nochmal")) { attempt += 1 }.buttonStyle(.link)
                        Spacer()
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 4)
                } else if let staleSince {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).accessibilityLabel(L("Loading", "Lädt"))
                        Text(L("As of \(uiTime(staleSince)) – updating …", "Stand von \(uiTime(staleSince)) – wird aktualisiert …"))
                        Spacer()
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 4)
                } else if let loadedAt {
                    // Also when all went well: an answer from the last minute is shown again, not asked anew.
                    Text(L("As of \(uiTime(loadedAt))", "Stand von \(uiTime(loadedAt))"))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 4)
                }
                ScrollView { content(d).padding(16) }
            } else {
                // After 15 seconds: say it takes long, and offer to ask again.
                TimelineView(.periodic(from: askedAt, by: 1)) { ctx in
                    VStack(spacing: 8) {
                        ProgressView(L("Asking \(GitHost(item).name) …", "Frage \(GitHost(item).name) …"))
                        if SlowCheck.isSlow(since: askedAt, now: ctx.date) {
                            Text(L("This takes longer than usual.", "Das dauert länger als sonst.")).font(.caption).foregroundStyle(.secondary)
                            Button(L("Ask again", "Nochmal fragen")) { askedAt = Date(); attempt += 1 }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 620, maxWidth: .infinity, minHeight: 420, idealHeight: 560, maxHeight: .infinity)
        // The same question as everywhere else (names the commit); the older alert had its own wording.
        .sheet(isPresented: Binding(get: { commitToDeploy != nil }, set: { if !$0 { commitToDeploy = nil } }), onDismiss: {
            // After the sheet is gone (as DeployConfirmSheet asks): a question that follows is not lost.
            if let full = confirmedCommit { confirmedCommit = nil; deployCommit?(full); dismiss() }
        }) {
            let c = commitToDeploy
            DeployConfirmSheet(items: [live], platforms: false, costNote: store.costNote(for:), marks: store.confirmMarks,
                               note: L("This commit goes live: \(c?.sha ?? "") – \(scrub(c?.msg ?? "")). Newer commits stay waiting.\n\n",
                                       "Dieser Commit geht live: \(c?.sha ?? "") – \(scrub(c?.msg ?? "")). Neuere Commits warten weiter.\n\n"),
                               onDeploy: {
                confirmedCommit = c?.full
            }, upTo: c?.full)
        }
        .task { if !Demo.on { parked = await Parking.load() } }
        // Asked again when what is live or the branch moves (a deploy ended, a new commit came in).
        .task(id: "\(attempt)|\(item.lastSha ?? "")|\(item.headSha ?? "")") {
            guard let repo = item.repo else { return }
            do {
                // Without a known branch the branch's newest commit stands in for it: "main" would
                // compare the wrong branch in a repo on "master" or "develop".
                let ck = "\(repo)|\(item.lastSha ?? "")|\(item.ref ?? item.headSha ?? "main")"
                // Opened again within a minute (a sheet closed and reopened): the same answer, no new GitHub requests.
                if attempt == 0, let hit = DetailsCache.hit(ck) { details = hit; askedKey = ck; error = nil; loadedAt = DetailsCache.when(ck); reloadFailed = nil; staleSince = nil; return }
                if details == nil, let old = DetailsCache.stale(ck) { details = old; loadedAt = DetailsCache.when(ck); staleSince = loadedAt }
                // A reload (⌘R) says so too, instead of looking the same until GitHub answers.
                else if attempt > 0 || Self.showsOlder(shown: askedKey, asked: ck) { staleSince = loadedAt; reloadFailed = nil }
                askedKey = ck
                details = try await Tool.json(["details", repo, item.lastSha ?? "", item.ref ?? item.headSha ?? "main"], as: Details.self, timeout: 60)
                // A half-read answer is not kept: opening the sheet again asks again.
                if let d = details, d.complete { DetailsCache.put(ck, d) }
                error = nil; loadedAt = Date(); reloadFailed = nil; staleSince = nil
            } catch {
                // Replaced by a newer read (what is live or the branch moved): not a failed reload.
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                if details == nil { self.error = error.localizedDescription } else { reloadFailed = loadedAt ?? Date() }
            }
        }
    }

    /// Autofix for this project: what Claude is doing, or the button to hand the failed build over.
    @ViewBuilder private func autofixBlock(_ item: Item) -> some View {
        let state = store.autofixState(item), can = store.canFixWithClaude(item)
        let busy = store.autofixBusy(item), result = store.autofixResult[Store.key(item)]
        if state != nil || can || result != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    AgentChips(autofix: state, allowedUntil: nil, fire: state == nil ? nil : store.autofixFire(item))
                    if can {
                        Button { Task { await store.fixWithClaude(item) } } label: {
                            HStack(spacing: 4) {
                                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                                Text(L("Fix with Claude", "Mit Claude beheben"))
                            }
                        }
                        .disabled(busy)
                    }
                }
                if state != nil, let f = store.autofixFire(item) {
                    Text(scrub(f.detailLines(autoMerge: AutofixMenuSection.autoMergeOn).joined(separator: "\n"))).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let result {
                    Text(scrub(result.text)).font(.caption).foregroundStyle(result.ok ? Color.secondary : Color.dangerText).textSelection(.enabled)
                }
            }
        }
        if let until = store.allowance(item)?.expiresAt {
            Label(AgentChips.allowedText(until), systemImage: "bolt.badge.clock").font(.callout).foregroundStyle(Color.warningText)
        }
    }

    /// Security check: counts per tool; secrets as "rotate this key", the rest can go to a bug scan.
    @ViewBuilder private func checkBlock(_ item: Item) -> some View {
        if item.repo != nil, store.scan?.tools?.any == true {
            let c = store.checkRun(item)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Button { Task { await store.securityCheck(item) } } label: {
                        HStack(spacing: 4) {
                            if c?.running == true { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                            Text(L("Security check", "Sicherheits-Check"))
                        }
                    }
                    .disabled(!store.canCheck(item))
                    if let c, c.status == "done" {
                        Text(L("\(plural(c.osv ?? 0, "vulnerable package", "vulnerable packages")) · \(plural(c.gitleaks ?? 0, "secret", "secrets")) · \(plural(c.semgrep ?? 0, "code finding", "code findings"))",
                               "\(plural(c.osv ?? 0, "unsicheres Paket", "unsichere Pakete")) · \(plural(c.gitleaks ?? 0, "Secret", "Secrets")) · \(plural(c.semgrep ?? 0, "Code-Fund", "Code-Funde"))"))
                            .font(.caption).foregroundStyle(c.fixable + (c.gitleaks ?? 0) == 0 ? Color.successText : Color.warningText)
                        if c.fixable > 0, !store.observer {
                            Button(L("Fix with Claude", "Mit Claude beheben")) { Task { await store.scanForBugs(item, findings: true) } }
                                .disabled(!store.canScan(item))
                        }
                    } else if let c, c.status == "failed" {
                        Text(scrub(c.error ?? L("Check failed", "Check fehlgeschlagen"))).font(.caption).foregroundStyle(Color.dangerText).lineLimit(2)
                            .help(scrub(c.error ?? ""))
                    }
                }
                if let c, let leaks = store.checkLeaks[c.id], !leaks.isEmpty {
                    Text(L("Rotate these keys (a commit does not remove them from the history):",
                           "Diese Keys neu erzeugen (ein Commit entfernt sie nicht aus der Historie):")).font(.caption).foregroundStyle(Color.dangerText)
                    ForEach(leaks, id: \.self) { l in
                        Text("\(l.rule) – \(scrub(l.file))\(l.line.map { ":\($0)" } ?? "")\(l.commit.map { " (\($0))" } ?? "")")
                            .font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .task(id: c?.id) { if let c, c.status == "done" { await store.loadLeaks(c) } }
        }
    }

    /// Bug scan: Claude Code on this Mac looks through the repo and opens one fix PR.
    @ViewBuilder private func scanBlock(_ item: Item) -> some View {
        if item.repo != nil, !store.observer {
            let run = store.scanRun(item), starting = item.repo.map { store.scanStarting.contains($0) } ?? false
            HStack(spacing: 10) {
                Button { Task { await store.scanForBugs(item) } } label: {
                    HStack(spacing: 4) {
                        if starting || run?.running == true { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                        Text(L("Find bugs with Claude", "Mit Claude nach Bugs suchen"))
                    }
                }
                .disabled(!store.canScan(item))
                if let run {
                    switch run.status {
                    case "running": Text(L("Claude is looking for bugs …", "Claude sucht nach Bugs …")).font(.caption).foregroundStyle(.secondary)
                    case "clean": Text(L("Last scan: nothing to fix", "Letzter Scan: nichts zu beheben")).font(.caption).foregroundStyle(Color.successText)
                    case "pr":
                        if let u = run.prUrl.flatMap(URL.init(string:)) {
                            Button(L("Fix PR with \(plural(run.fixes ?? 0, "fix", "fixes"))", "Fix-PR mit \(plural(run.fixes ?? 0, "Fix", "Fixes"))")) { SafeLink.open(u) }.buttonStyle(.link).font(.caption).copyLinkMenu(u)
                        }
                    default: Text(scrub(run.error ?? L("Scan failed", "Scan fehlgeschlagen"))).font(.caption).foregroundStyle(Color.dangerText).lineLimit(2)
                        .help(scrub(run.error ?? ""))
                    }
                }
            }
        }
    }

    @ViewBuilder private func content(_ d: Details) -> some View {
        let item = self.live
        VStack(alignment: .leading, spacing: 18) {
            autofixBlock(item)
            scanBlock(item)
            checkBlock(item)
            // What is live, and what the branch would bring.
            if let live = item.lastMsg {
                labelled(item.triggered ? L("Last triggered", "Zuletzt ausgelöst") : L("Live now", "Jetzt live"), scrub(live) + (item.lastSha.map { "  (\($0.prefix(7)))" } ?? ""))
            }
            if let by = item.lastBy, !item.triggered {
                labelled(L("Last deployed by", "Zuletzt deployt von"), (Demo.person(by) ?? by) + (item.lastSource.map { "  (\(deploySourceLabel($0)))" } ?? ""))
            }
            if let checks = d.checks, checks.total > 0 {
                HStack(spacing: 6) {
                    Image(systemName: checks.failed > 0 ? "xmark.octagon.fill" : (checks.running > 0 ? "clock.fill" : "checkmark.seal.fill"))
                        .foregroundStyle(checks.failed > 0 ? Color.dangerText : (checks.running > 0 ? Color.warningText : Color.good))
                        .accessibilityHidden(true)
                    Text(checks.failed > 0
                         ? L("CI on the branch: \(checks.failed) of \(plural(checks.total, "check", "checks")) failed", "CI auf dem Branch: \(checks.failed) von \(plural(checks.total, "Check", "Checks")) rot")
                         : checks.running > 0
                           ? L("CI on the branch: \(plural(checks.running, "check", "checks")) still running", "CI auf dem Branch: " + plural(checks.running, "Check läuft", "Checks laufen") + " noch")
                           : checks.total == 1 ? L("CI on the branch: the check passed", "CI auf dem Branch: der Check ist grün")
                           : L("CI on the branch: all \(checks.total) checks passed", "CI auf dem Branch: alle \(checks.total) Checks grün"))
                        .font(.callout)
                }
            }
            risk(item)
                        TwinAhead(item: item, all: allItems)
            waiting(d)
            let checks = SiteLog.checks(Store.key(item))
            if let up = SiteLog.uptime(checks) {
                Text(L("Up in \(decimal(up * 100)) % of \(plural(checks.count, "check", "checks")) after deploys (30 days, this Mac)",
                       "Erreichbar bei \(decimal(up * 100)) % von \(plural(checks.count, "Prüfung", "Prüfungen")) nach Deploys (30 Tage, dieser Mac)"))
                    .font(.caption).foregroundStyle(up < 0.99 ? Color.warningText : .secondary)
            }
            if let slow = SiteLog.p95(checks) {
                Text(L("95 % of the answers within \(slow) ms", "95 % der Antworten in höchstens \(slow) ms")).font(.caption).foregroundStyle(.secondary)
            }
            SiteHourBar(checks: checks)
            SiteShotButton(project: Store.key(item))
            Toggle(L("Roll back if the check fails", "Zurückrollen, wenn der Check fehlschlägt"),
                   isOn: Binding(get: { store.rollsBack(item) }, set: { store.setRollsBack(item, $0) }))
                .toggleStyle(.checkbox)
                .help(L("After going live the site (or the page to check) is asked three times. If it answers 5xx or not at all, a notification counts down \(Store.rollbackSeconds) seconds – with Cancel – and production goes back to the deploy before.",
                        "Nach dem Live-Gang wird die Seite (oder die Prüfseite) dreimal abgefragt. Antwortet sie mit 5xx oder gar nicht, zählt eine Mitteilung \(Store.rollbackSeconds) Sekunden herunter – mit Abbrechen – und Live geht auf den Deploy davor zurück."))
            if item.platform == .vercel, let repo = item.repo,
               // Vercel projects only: a Render backend in the same repo builds on Render, not here.
               (store.items[.vercel] ?? []).filter({ $0.repo == repo }).count > 1 {
                DisclosureGroup(isExpanded: $monorepoOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("In Vercel's project settings, Build and Deployment → Ignored Build Step, this command skips a build when nothing in the project's folder changed:",
                           "In Vercels Projekteinstellungen unter Build and Deployment → Ignored Build Step überspringt dieser Befehl einen Build, wenn sich im Ordner des Projekts nichts geändert hat:"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(Self.ignoredBuildStep).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        CopyButton(title: L("Copy the command", "Befehl kopieren"), systemImage: "doc.on.doc") { Self.ignoredBuildStep }
                            .buttonStyle(.borderless)
                    }
                    .padding(6).background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.1)))
                    Text(L("It compares with the last deployed commit, so a deploy by hand over several commits still builds when any of them touched the folder.",
                           "Er vergleicht mit dem zuletzt deployten Commit, darum baut ein Handdeploy über mehrere Commits trotzdem, wenn einer davon den Ordner betraf."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                } label: {
                    Text(L("Fewer builds in a monorepo", "Weniger Builds im Monorepo")).font(.headline)
                }
            }
            openPRs(d)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How risky what waits is (`deploys risk`): the level and every reason, from the list read.
    @ViewBuilder private func risk(_ item: Item) -> some View {
        let title = Self.riskHeadline(item.risk, hasNewCommits: item.hasNewCommits, budgetLow: item.budgetLow)
        if item.hasNewCommits, let r = item.risk, let title {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    // A shape per level, so the colour is not the only sign.
                    Image(systemName: r.isRed ? "exclamationmark.octagon.fill" : (r.level == "yellow" ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                        .foregroundStyle(r.isRed ? Color.dangerText : (r.level == "yellow" ? Color.warningText : Color.successText))
                        .accessibilityHidden(true)
                    Text(title).font(.headline)
                }
                if r.reasons.isEmpty {
                    Text(L("No risk found in the waiting changes.", "In den wartenden Änderungen wurde kein Risiko erkannt.")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(r.reasons.enumerated()), id: \.offset) { _, reason in
                    Label(r.text(reason), systemImage: reason.level == "red" ? "exclamationmark.octagon.fill" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(reason.level == "red" ? Color.dangerText : Color.secondary).textSelection(.enabled)
                    if reason.kind == "migrations", !Demo.on, let repo = item.repo, let at = item.headSha ?? item.ref {
                        ForEach((reason.files ?? []).prefix(5), id: \.self) { f in
                            if let u = MigrationFile.url(repo: repo, at: at, file: f) {
                                Button(f) { SafeLink.open(u) }.buttonStyle(.link).font(.caption.monospaced())
                                    .help(L("Open the migration file", "Migrationsdatei öffnen"))
                                    .copyLinkMenu(u)
                            }
                        }
                        if let fs = reason.files, !fs.isEmpty {
                            Button(L("What does this migration do?", "Was tut diese Migration?")) {
                                ClaudeOpen.open(prompt: ClaudeQuestions.migration(repo: repo, at: at, files: fs))
                            }
                            .buttonStyle(.link).font(.caption)
                            .help(L("Opens Claude with a prepared question; you send it", "Öffnet Claude mit einer fertigen Frage; du schickst sie ab"))
                        }
                    }
                }
            }
        } else if let title {
            Label(title, systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Low, medium or high, or why there is no answer; nil when there is nothing to rate.
    static func riskHeadline(_ r: Risk?, hasNewCommits: Bool, budgetLow: Bool) -> String? {
        if hasNewCommits, let r {
            if r.isRed { return L("Risk: high", "Risiko: hoch") }
            return r.level == "yellow" ? L("Risk: medium", "Risiko: mittel") : L("Risk: low", "Risiko: niedrig")
        }
        if budgetLow { return L("Risk not checked: GitHub's budget is low", "Risiko nicht geprüft: GitHub-Budget knapp") }
        return hasNewCommits ? L("Risk not checked", "Risiko nicht geprüft") : nil
    }

    /// The file inside the comparison: GitHub marks each with the SHA-256 of its path. GitLab: the comparison itself.
    nonisolated static func fileDiffURL(compare: URL, file: String, github: Bool) -> URL {
        guard github else { return compare }
        let hash = SHA256.hash(data: Data(file.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL(string: compare.absoluteString + "#diff-" + hash) ?? compare
    }

    @ViewBuilder private func waiting(_ d: Details) -> some View {
        let item = self.live
        if !d.commits.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("Waiting to go live", "Wartet darauf, live zu gehen")).font(.headline)
                    if d.onlyBots {
                        Text(L("dependency updates only", "nur Abhängigkeits-Updates"))
                            .font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    if d.docsOnly {
                        Text(L("docs only", "nur Doku"))
                            .font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    Spacer()
                    if let u = d.compareUrl.flatMap(URL.init(string:)) {
                        Button(L("On \(GitHost(item).name)", "Auf \(GitHost(item).name)")) { SafeLink.open(u) }.buttonStyle(.link).copyLinkMenu(u)
                    }
                }
                Text(L(plural(d.files, "file", "files") + ", +\(d.additions) −\(d.deletions) lines",
                       plural(d.files, "Datei", "Dateien") + ", +\(d.additions) −\(d.deletions) Zeilen"))
                    .font(.caption).foregroundStyle(.secondary)
                if d.docsOnly {
                    HStack(spacing: 8) {
                        Text(L("Only Markdown files or docs/ changed. Unless the site shows them, this deploy can wait.",
                               "Nur Markdown-Dateien oder docs/ geändert. Zeigt die Seite sie nicht an, kann dieser Deploy warten."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L("Not today", "Heute nicht")) { store.snoozeToday(item); dismiss() }
                            .buttonStyle(.link).font(.caption)
                            .help(L("Hides the project until tomorrow", "Blendet das Projekt bis morgen aus"))
                    }
                }
                let twins = Self.sharedWith(item, allItems)
                if !twins.isEmpty {
                    let names = twins.map(Demo.mask).joined(separator: ", ")
                    Text(L("The same waiting commits as \(names)", "Dieselben wartenden Commits wie \(names)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !d.risky.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warningText).accessibilityHidden(true)
                        if !Demo.on, let compare = d.compareUrl.flatMap(URL.init(string:)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Worth a look before it goes live:", "Vor dem Live-Gang ansehen:")).font(.caption)
                                ForEach(d.risky.prefix(8), id: \.self) { f in
                                    let u = Self.fileDiffURL(compare: compare, file: f, github: GitHost(item) == .github)
                                    Button(f) { SafeLink.open(u) }.buttonStyle(.link).font(.caption.monospaced())
                                        .help(L("Show this file in the comparison", "Diese Datei im Vergleich zeigen"))
                                        .copyLinkMenu(u)
                                }
                                if d.risky.count > 8 { Text("…").font(.caption) }
                            }
                        } else {
                            Text(L("Worth a look before it goes live: ", "Vor dem Live-Gang ansehen: ") + d.risky.prefix(8).joined(separator: ", ")
                                 + (d.risky.count > 8 ? " …" : ""))
                                .font(.caption).textSelection(.enabled)
                        }
                    }
                }
                if d.commits.contains(where: { $0.bot == true }) && !d.onlyBots {
                    Toggle(L("Hide dependency updates", "Abhängigkeits-Updates ausblenden"), isOn: $hideBots)
                        .toggleStyle(.checkbox).font(.caption)
                }
                let commits = d.commits.filter { !(hideBots && !d.onlyBots && $0.bot == true) }
                if let parkError { Text(parkError).font(.caption).foregroundStyle(Color.warningText).textSelection(.enabled) }
                LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(commits.prefix(showAllCommits ? listLimit : Self.commitsShown)) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let pr = c.pr, let repo = item.repo, let u = GitHost.prURL(repo, pr) {
                            Button(GitHost.prLabel(repo, pr)) { SafeLink.open(u) }.buttonStyle(.link).font(.caption.monospacedDigit())
                                .accessibilityLabel(L("Open pull request \(pr): \(scrub(c.msg))", "Pull Request \(pr) öffnen: \(scrub(c.msg))"))
                                .copyLinkMenu(u)
                        } else if let u = c.url.flatMap(URL.init(string:)) {
                            Button(c.sha) { SafeLink.open(u) }.buttonStyle(.link).font(.caption.monospaced()).copyLinkMenu(u)
                                .accessibilityLabel(L("Open commit \(c.sha): \(scrub(c.msg))", "Commit \(c.sha) öffnen: \(scrub(c.msg))"))
                        }
                        Text(scrub(c.msg)).font(.callout).lineLimit(2).help(scrub(c.msg))
                            .contextMenu {
                                Button(L("Copy SHA", "SHA kopieren")) { Pasteboard.copy(c.full ?? c.sha) }
                                Button(L("Copy line", "Zeile kopieren")) { Pasteboard.copy("\(c.sha) \(scrub(c.msg))") }
                                // Asks first, like the paper plane: nothing starts from the menu itself.
                                if staleSince == nil, deployCommit != nil, item.releasable, let full = c.full, full != item.headSha {
                                    Button(L("Deploy up to this commit …", "Bis zu diesem Commit deployen …")) { commitToDeploy = c }
                                }
                                if !Demo.on, let full = c.full {
                                    let mark = Parking.mark(Parking.marks(parked, platform: item.platform.cli, name: item.name), on: full)
                                    Button(mark == nil ? L("Not live yet", "Noch nicht live") : L("Allow going live again", "Darf wieder live")) {
                                        setParked(mark.map { ["remove", $0.project, $0.sha] } ?? [Parking.key(platform: item.platform.cli, name: item.name), full])
                                    }
                                }
                                if staleSince == nil, let previewCommit, item.releasable, store.provider(item.platform)?.caps.preview == true, let full = c.full {
                                    Button(L("Preview of this commit (not live)", "Vorschau dieses Commits (nicht live)")) { previewCommit(full); dismiss() }
                                }
                            }
                        if !Demo.on, let mark = Parking.mark(Parking.marks(parked, platform: item.platform.cli, name: item.name), on: c.full ?? c.sha) {
                            Text(L("Not yet", "Noch nicht")).font(.caption2.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.warningText.opacity(0.18)))
                                .help((mark.reason ?? "").isEmpty ? L("Marked \"not live yet\"", "Als „noch nicht live“ markiert") : mark.reason ?? "")
                                .accessibilityLabel(L("Marked not live yet", "Als noch nicht live markiert"))
                        }
                        if c.byAgent {
                            Text(L("Agent", "Agent")).font(.caption2.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                                .help(L("A coding agent co-authored this commit", "Ein Coding-Agent hat an diesem Commit mitgearbeitet"))
                                .accessibilityLabel(L("Coding agent commit", "Commit eines Coding-Agenten"))
                        }
                        Spacer(minLength: 8)
                        Text([Demo.person(c.author), Row.ago(Date(timeIntervalSince1970: c.at))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        // Not at the branch's newest commit: there it is a plain deploy of everything.
                        if staleSince == nil, deployCommit != nil, item.releasable, let full = c.full, full != item.headSha {
                            Button { commitToDeploy = c } label: { Image(systemName: "paperplane") }
                                .buttonStyle(.borderless).accessibilityLabel(L("Deploy up to this commit", "Bis zu diesem Commit deployen")).help(L("Deploy up to this commit", "Bis zu diesem Commit deployen"))
                        }
                    }
                }
                }
                // A long list would push the risk notes out of sight; the rest on request, and past
                // `listLimit` on GitHub.
                if !showAllCommits && commits.count > Self.commitsShown {
                    let hidden = min(commits.count, listLimit) - Self.commitsShown
                    Button(L("Show \(plural(hidden, "more commit", "more commits"))", "\(plural(hidden, "weiteren Commit", "weitere Commits")) zeigen")) { showAllCommits = true }
                        .buttonStyle(.link).font(.caption)
                } else if showAllCommits && commits.count > listLimit {
                    moreOnGitHub(commits.count - listLimit, d.compareUrl.flatMap(URL.init(string:)), host: GitHost(item))
                }
            }
        } else if let why = d.compareError {
            Label(scrub(Details.unread(L("Could not compare what is live with the branch:", "Live-Stand und Branch ließen sich nicht vergleichen:"), why)),
                  systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Color.warningText).textSelection(.enabled)
        } else if item.hasNewCommits {
            Text(L("\(GitHost(item).name) could not compare what is live with the branch (rewritten branch, or the live commit is unknown).",
                   "\(GitHost(item).name) konnte Live-Stand und Branch nicht vergleichen (Branch umgeschrieben oder Live-Commit unbekannt)."))
                .font(.callout).foregroundStyle(.secondary)
        } else if item.headUnknown {
            Label(item.unknownText, systemImage: "questionmark.circle.fill").font(.callout).foregroundStyle(Color.warningText).textSelection(.enabled)
        } else {
            Label(L("Everything merged is live", "Alles Gemergte ist live"), systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
        }
    }

    /// Writes or removes one mark, then reads the list again.
    private func setParked(_ args: [String]) {
        Task {
            do { _ = try await Tool.run(["park"] + args, timeout: 30); parkError = nil }
            catch { parkError = error.localizedDescription }
            parked = await Parking.load()
        }
    }

    /// The other projects that wait for exactly these commits: same repo, branch and live commit.
    static func sharedWith(_ item: Item, _ all: [Item]) -> [String] {
        guard item.hasNewCommits, let key = RepoGroup.sharedKey(item) else { return [] }
        return all.filter { o in
            (o.platform != item.platform || o.id != item.id) && o.hasNewCommits && RepoGroup.sharedKey(o) == key
                && Item.sameCommit(o.lastSha ?? "", item.lastSha ?? "")
        }.map(\.name)
    }

    /// GitHub's CI word for a pull request, in words a person reads.
    static func ciText(_ ci: String) -> String {
        switch ci {
        case "failed": return L("CI: failed", "CI: rot")
        case "running": return L("CI: still running", "CI: läuft noch")
        case "passed": return L("CI: passed", "CI: grün")
        default: return L("CI: no checks", "CI: keine Checks")
        }
    }

    private func openPRs(_ d: Details) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let prList = live.repo.flatMap { URL(string: GitHost.web($0) + (GitHost(repo: $0) == .github ? "/pulls" : "/-/merge_requests")) }
            HStack {
                Text(L("Open pull requests (not merged)", "Offene Pull Requests (nicht gemergt)")).font(.headline)
                Spacer()
                // A list cut short: the whole one is a click away, without scrolling to its end.
                if d.open.count > listLimit || live.openPRsPartial, !Demo.on, let u = prList {
                    Button(L("All on \(GitHost(live).name)", "Alle auf \(GitHost(live).name)")) { SafeLink.open(u) }.buttonStyle(.link)
                }
            }
            if let why = d.openError {
                Label(scrub(Details.unread(L("Could not read the open pull requests:", "Die offenen Pull Requests ließen sich nicht lesen:"), why)),
                      systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Color.warningText).textSelection(.enabled)
            } else if d.open.isEmpty {
                Text(L("None", "Keine")).font(.callout).foregroundStyle(.secondary)
            }
            LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(d.open.prefix(listLimit)) { pr in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button(GitHost.prLabel(live.repo, pr.number)) { if let u = URL(string: pr.url) { SafeLink.open(u) } }
                        .buttonStyle(.link).font(.caption.monospacedDigit())
                        .accessibilityLabel(L("Open pull request \(pr.number): \(scrub(pr.title))", "Pull Request \(pr.number) öffnen: \(scrub(pr.title))"))
                        .contextMenu {
                            if !Demo.on { Button(L("Copy link", "Link kopieren")) { Pasteboard.copy(pr.url) } }
                        }
                    Text(scrub(pr.title)).font(.callout).lineLimit(2).help(scrub(pr.title))
                        .contextMenu {
                            Button(L("Copy line", "Zeile kopieren")) { Pasteboard.copy("\(GitHost.prLabel(live.repo, pr.number)) \(scrub(pr.title))") }
                        }
                    if pr.draft { tag(L("draft", "Entwurf")) }
                    if pr.bot == true { tag(L("bot", "Bot")) }
                    if pr.mergeReady { tag(L("ready to merge", "merge-bereit")) }
                    Spacer(minLength: 8)
                    Image(systemName: pr.ci == "failed" ? "xmark.circle.fill" : pr.ci == "running" ? "clock" : pr.ci == "passed" ? "checkmark.circle.fill" : "minus.circle")
                        .foregroundStyle(pr.ci == "failed" ? Color.dangerText : pr.ci == "passed" ? Color.successText : Color.secondary)
                        .help(Self.ciText(pr.ci)).accessibilityLabel(Self.ciText(pr.ci))
                }
            }
            }
            if d.open.count > listLimit {
                moreOnGitHub(d.open.count - listLimit, prList, host: GitHost(live))
            }
        }
    }

    private func moreOnGitHub(_ n: Int, _ url: URL?, host: GitHost = .github) -> some View {
        HStack {
            Text(L("and \(n) more", "und \(n) weitere")).font(.caption).foregroundStyle(.secondary)
            if let url, !Demo.on { Button(L("on \(host.name)", "auf \(host.name)")) { SafeLink.open(url) }.buttonStyle(.link).font(.caption) }
        }
    }

    private func labelled(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled)
        }
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.15)))
    }
}

/// How a deploy was started, in words: the host's own `source` ("git", "cli", "api-trigger-git-deploy-hook" ...).
func deploySourceLabel(_ s: String) -> String {
    let k = s.lowercased()
    if k.contains("hook") { return L("deploy hook", "Deploy-Hook") }
    if k == "git" { return L("Git push", "Git-Push") }
    if k == "cli" { return L("command line or app", "Kommandozeile oder App") }
    return k
}
