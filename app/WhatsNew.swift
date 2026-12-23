// Deploy Center — "What's new": after an update, a sheet with the CHANGELOG sections the update brought (every
// version after the one seen last, up to the running one, newest first). The CHANGELOG comes with the app
// (build.sh copies it into Resources); nothing is fetched. A fresh install shows nothing: there is no "before".
// Help → What's new opens it any time, with the running version's section. A release has hundreds of lines, so a
// section shows its "### Highlights" and folds the rest away.

import SwiftUI
import AppKit

enum WhatsNew {
    /// The version whose news were seen last (set when the sheet closes, or silently on a fresh install).
    static let key = "whatsNewSeenVersion"
    static let show = Notification.Name("DeployCenterShowWhatsNew")

    struct Section: Identifiable, Equatable {
        let version: String
        let date: String?
        let lines: [String]
        var id: String { version }
    }

    /// The released sections of a CHANGELOG ("## 1.2.3 - 2026-01-02"); "## Unreleased" and the text above are left out.
    nonisolated static func sections(_ text: String) -> [Section] {
        var out: [Section] = []
        var version: String?, date: String?, lines: [String] = []
        func flush() {
            if let v = version {
                var l = lines
                while l.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { l.removeFirst() }
                while l.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { l.removeLast() }
                out.append(Section(version: v, date: date, lines: l))
            }
            version = nil; date = nil; lines = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line.hasPrefix("## ") {
                flush()
                let words = line.dropFirst(3).split(separator: " ").map(String.init)
                if let v = words.first.map({ $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }), parts(v) != nil {
                    version = v
                    date = words.count >= 3 && words[1] == "-" ? words[2] : nil
                }
            } else if version != nil {
                lines.append(line)
            }
        }
        flush()
        return out
    }

    /// "1.12.3" as numbers; nil for anything else. A beta ("1.12.3-beta.2", "1.12.3+45") reads as its release numbers.
    nonisolated static func parts(_ v: String) -> [Int]? {
        let core = v.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? v
        let p = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 3, p.allSatisfy({ $0 != nil }) else { return nil }
        return p.compactMap { $0 }
    }

    /// "1.12.3-beta.2" is a beta: older than 1.12.3 itself, newer than 1.12.2.
    nonisolated static func isBeta(_ v: String) -> Bool { v.contains("-") && parts(v) != nil }

    /// a > b by version numbers (1.10.0 is newer than 1.9.0; a beta is older than its release); false when either is not a version.
    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        if x == y { return !isBeta(a) && isBeta(b) }
        return !x.lexicographicallyPrecedes(y)
    }

    /// A section's lines as the sheet shows them: its "### Highlights", and behind "All changes" the rest. A section
    /// without highlights is shown whole unless it has more than `few` lines.
    nonisolated static func split(_ lines: [String], few: Int = 12) -> (shown: [String], rest: [String]) {
        func blank(_ l: String) -> Bool { l.trimmingCharacters(in: .whitespaces).isEmpty }
        var end = min(few, lines.count)
        if let start = lines.firstIndex(where: { $0.hasPrefix("### Highlights") }) {
            // Up to the next heading, or the empty line behind the bullets (not every section has "### All changes").
            var bullets = false
            end = start + 1
            while end < lines.count, !lines[end].hasPrefix("#"), !(bullets && blank(lines[end])) {
                bullets = bullets || !blank(lines[end]); end += 1
            }
        }
        // That heading would only repeat the button's words.
        let rest = lines[end...].drop { blank($0) || $0.hasPrefix("### All changes") }
        return (Array(lines[..<end]), Array(rest))
    }

    /// How many versions one update shows at most; older ones are on GitHub.
    static let maxSections = 3

    /// The sections after `seen` up to and with `running`, newest first, the last `limit` of them.
    nonisolated static func between(_ all: [Section], seen: String, running: String, limit: Int = 3) -> [Section] {
        Array(all.filter { newer($0.version, than: seen) && !newer($0.version, than: running) }
            .sorted { newer($0.version, than: $1.version) }.prefix(limit))
    }

    /// Show the sheet: only after an update (something was seen before, and this version is newer).
    nonisolated static func due(seen: String?, running: String) -> Bool {
        guard let s = seen, !s.isEmpty else { return false }
        return newer(running, than: s)
    }

    /// The CHANGELOG that came with the app, or nil (a build without it).
    static func bundled() -> String? {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

/// The sheet itself.
struct WhatsNewView: View {
    let sections: [WhatsNew.Section]
    let onClose: () -> Void
    /// The versions whose "All changes" are open.
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("What's new", "Was ist neu")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(L("Version \(Updater.runningVersion)", "Version \(Updater.runningVersion)")).foregroundStyle(.secondary)
            }.padding(16)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if sections.isEmpty {
                        Text(L("This version has no notes in the changelog that came with the app.",
                               "Diese Version hat keine Notizen im Changelog, das mit der App kam."))
                            .foregroundStyle(.secondary)
                    }
                    if isGerman {
                        Text(L("The change notes are in English only.", "Die Änderungsnotizen gibt es nur auf Englisch.")).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(sections) { s in
                        // Flat in the lazy stack, so only the lines on screen are drawn.
                        let parts = WhatsNew.split(s.lines)
                        Text(s.date.map { "\(s.version) · \($0)" } ?? s.version).font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 10)
                        rows(parts.shown)
                        if !parts.rest.isEmpty {
                            Button { if expanded.remove(s.id) == nil { expanded.insert(s.id) } } label: {
                                Label(L("All changes", "Alle Änderungen"), systemImage: expanded.contains(s.id) ? "chevron.down" : "chevron.right")
                            }.buttonStyle(.link)
                            if expanded.contains(s.id) { rows(parts.rest) }
                        }
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            Divider()
            HStack {
                Button(L("All releases on GitHub", "Alle Versionen auf GitHub")) {
                    if let u = URL(string: "https://github.com/\(Updater.repo)/releases") { NSWorkspace.shared.open(u) }
                }
                Spacer()
                Button(L("Done", "Fertig")) { onClose() }.keyboardShortcut(.defaultAction)
            }.padding(12)
        }
        .frame(width: 560, height: 520)
    }

    private func rows(_ lines: [String]) -> some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in WhatsNewLine(line: line, onClose: onClose) }
    }
}

/// One CHANGELOG line: "### Heading", "- bullet" or text; inline Markdown (`code`, **bold**, links) is rendered.
private struct WhatsNewLine: View {
    let line: String
    let onClose: () -> Void
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    static func rich(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
    var body: some View {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty {
            Spacer().frame(height: 2)
        } else if t.hasPrefix("### ") {
            Text(String(t.dropFirst(4))).font(.subheadline.bold()).padding(.top, 4)
        } else if t.hasPrefix("- ") || t.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(Self.rich(String(t.dropFirst(2)))).fixedSize(horizontal: false, vertical: true)
                if let place = WhatsNewTry.place(for: t) {
                    Spacer(minLength: 8)
                    Button(L("Try it", "Ausprobieren")) {
                        onClose()
                        switch place {
                        case .window(let id): openWindow(id: id)
                        case .settings(let tab, let anchor): SettingsNav.prepare(tab, anchor: anchor); openSettings()
                        }
                        NSApp.activate(ignoringOtherApps: true)
                    }.controlSize(.small)
                }
            }
        } else {
            Text(Self.rich(t)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shows the sheet once after an update, and whenever Help → What's new asks for it.
struct WhatsNewSheet: ViewModifier {
    @AppStorage(WhatsNew.key) private var seen = ""
    @State private var showing: [WhatsNew.Section]?

    func body(content: Content) -> some View {
        content
            .onAppear { checkOnce() }
            .onReceive(NotificationCenter.default.publisher(for: WhatsNew.show)) { _ in
                let all = WhatsNew.sections(WhatsNew.bundled() ?? "")
                let mine = all.filter { $0.version == Updater.runningVersion }
                showing = mine.isEmpty ? Array(all.prefix(1)) : mine
            }
            .sheet(isPresented: Binding(get: { showing != nil }, set: { if !$0 { close() } })) {
                WhatsNewView(sections: showing ?? []) { close() }
            }
    }

    private func checkOnce() {
        let running = Updater.runningVersion
        guard WhatsNew.parts(running) != nil else { return }
        if seen.isEmpty { seen = running; return }  // a fresh install: nothing came "new" for this person
        guard WhatsNew.due(seen: seen, running: running), !Demo.on else { return }
        let s = WhatsNew.between(WhatsNew.sections(WhatsNew.bundled() ?? ""), seen: seen, running: running)
        if s.isEmpty { seen = running } else { showing = s }
    }

    private func close() {
        showing = nil
        if WhatsNew.parts(Updater.runningVersion) != nil { seen = Updater.runningVersion }
    }
}

extension View {
    func whatsNewSheet() -> some View { modifier(WhatsNewSheet()) }
}
