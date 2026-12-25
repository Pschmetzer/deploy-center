// Deploy Center — Claude in the app: explain a failed build, plain release notes, "is this safe to ship?".
// Opt-in and off by default. Every request goes through `deploys ai …`, so the app and the CLI share
// one key (the keychain item `deploy-center-anthropic`, written by the script), one masker (the
// one autofix uses) and one monthly cap. No server of ours, no telemetry: the user's own key,
// straight to the Anthropic API, and only masked text.

import SwiftUI
import AppKit

struct ClaudeAIStatus: Decodable {
    let key: Bool
    let source: String
    let model: String
    let models: [String]
    let cap: Int
    let used: Int
    let month: String
    /// Newer scripts: ANTHROPIC_API_KEY from the environment is used while a key waits in the keychain.
    var envHidesKeychain: Bool? = nil
}

struct ClaudeAnswer: Decodable {
    let text: String
    let model: String
    let tokens: Int
    let used: Int
    let cap: Int
}

enum ClaudeAI {
    static let enabledKey = "claudeInApp"
    /// Posted when Settings saved or forgot the key, so "Ask Claude" shows up without a restart.
    static let keyChanged = Notification.Name("claudeAIKeyChanged")
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// A token limit as people write it: "1000000", "1.000.000", "1 000 000", "500k", "1 Mio", "2m"; nil when it is not a positive number (IDEEN-11 257).
    nonisolated static func parseCap(_ text: String) -> Int? {
        var t = text.lowercased().filter { !$0.isWhitespace }
        // "5 Tsd." ends in a dot; "t" alone is not a suffix (English "T" is a trillion, German "t" is unclear).
        while t.hasSuffix(".") && t.dropLast().contains(where: { $0.isLetter }) { t.removeLast() }
        var mult = 1
        for (suffix, m) in [("mio", 1_000_000), ("tsd", 1_000), ("m", 1_000_000), ("k", 1_000)] where t.hasSuffix(suffix) {
            t.removeLast(suffix.count); mult = m; break
        }
        // "1,5m" and "1.5 Mio" are decimals; "1.000.000" and "500.000k" are thousands groups.
        if mult > 1, t.range(of: #"^\d+[.,]\d{1,2}$"#, options: .regularExpression) != nil {
            let parts = t.split(whereSeparator: { $0 == "." || $0 == "," })
            if let a = Int(parts[0]), let b = Int(parts[1]), a <= Int.max / mult / 2 {
                let v = a * mult + b * mult / (parts[1].count == 1 ? 10 : 100)
                return v > 0 ? v : nil
            }
        }
        t = t.filter { $0 != "." && $0 != "," && $0 != "'" && $0 != "_" }
        guard let n = Int(t), n > 0, n <= Int.max / mult else { return nil }
        return n * mult
    }

    /// Forgets the kept answers (key deleted or changed).
    static func forgetAnswers() { answers.clear() }

    static func status() async -> ClaudeAIStatus? {
        try? await Tool.json(["ai", "status"], as: ClaudeAIStatus.self, timeout: 15)
    }

    @MainActor private static var keyCheck: (at: Date, task: Task<Bool, Never>)?
    /// Is a key saved? Every row's menu asks at once (the app became active): one `deploys ai status` answers them all.
    @MainActor static func hasKey(ask: @escaping () async -> Bool = { await status()?.key ?? false }) async -> Bool {
        if let k = keyCheck, Date().timeIntervalSince(k.at) < 5 { return await k.task.value }
        let task = Task { await ask() }
        keyCheck = (Date(), task)
        return await task.value
    }
    /// The key was saved or deleted: the next look asks again.
    @MainActor static func forgetKeyCheck() { keyCheck = nil }

    enum Ask: Identifiable, Equatable {
        case explain, notes(String), ship
        /// Your own question about the project (`deploys ai ask`); empty = the sheet waits for it to be typed.
        case question(String)
        var id: String { switch self { case .explain: return "explain"; case .notes(let l): return "notes-\(l)"; case .ship: return "ship"; case .question(let q): return "question-\(q)" } }
        /// Longest question the script takes.
        static let maxQuestion = 2000
        var title: String {
            switch self {
            case .explain: return L("Explain this failure", "Diesen Fehler erklären")
            case .notes: return L("Release notes for humans", "Release-Notes für Menschen")
            case .ship: return L("Is this safe to ship?", "Kann das live gehen?")
            case .question: return L("Ask your own question", "Eigene Frage stellen")
            }
        }
        /// The script call, without the project: `deploys ai <what> <project> --json …`.
        func args(project: String) -> [String] {
            switch self {
            case .explain: return ["ai", "explain", project, "--json"]
            case .notes(let lang): return ["ai", "notes", project, "--json", "--lang", lang]
            case .ship: return ["ai", "ship", project, "--json"]
            case .question(let q): return ["ai", "ask", project, "--json", "--question", q]
            }
        }
    }

    /// Answers of the last 30 minutes, so switching the language back or opening the sheet again
    /// costs no tokens. Keyed by question (with its language) and project.
    private static let answers = AnswerCache()
    final class AnswerCache: @unchecked Sendable {
        private let lock = NSLock(); private var kept: [String: (at: Date, answer: ClaudeAnswer)] = [:]
        func get(_ k: String) -> ClaudeAnswer? {
            lock.lock(); defer { lock.unlock() }
            if Demo.on { kept = [:]; return nil }   // explanations of real logs must not show in a screen recording
            guard let e = kept[k], Date().timeIntervalSince(e.at) < 1800 else { return nil }
            return e.answer
        }
        func set(_ k: String, _ a: ClaudeAnswer) { lock.lock(); kept[k] = (Date(), a); lock.unlock() }
        /// After the key was deleted or replaced: answers about real logs do not stay in memory (IDEEN-11 223).
        func clear() { lock.lock(); kept = [:]; lock.unlock() }
    }

    /// Always asks anew: without the build it is about, a kept answer could be about another one.
    static func ask(_ what: Ask, project: String) async throws -> ClaudeAnswer {
        try await askNow(what, project: project)
    }
    /// What a kept answer is about: the failed build's commit for an explanation; what is live and the branch
    /// head for release notes and the ship check (the newest build's commit stays put while pushes wait);
    /// for your own question also the newest build, which it may be about. nil: not known, so nothing is kept.
    static func cacheVersion(_ what: Ask, item: Item) -> String? {
        if what == .explain { return item.latestSha.flatMap { $0.isEmpty ? nil : $0 } }
        guard let head = item.headSha, !head.isEmpty else { return nil }
        let waiting = (item.lastSha ?? "") + ".." + head
        if case .question = what { return waiting + "+" + (item.latestId ?? item.latestSha ?? "") }
        return waiting
    }
    /// Kept per question, project and `version` (`cacheVersion`): asking again about the same thing costs no tokens.
    /// `fresh` skips the kept answer ("Ask again") and keeps the new one instead.
    static func ask(_ what: Ask, project: String, version: String, fresh: Bool = false) async throws -> ClaudeAnswer {
        let key = what.id + "|" + project + "@" + version
        if !fresh, let a = answers.get(key) { return a }
        let a = try await askNow(what, project: project)
        answers.set(key, a)
        return a
    }

    private static func askNow(_ what: Ask, project: String) async throws -> ClaudeAnswer {
        try await Tool.json(what.args(project: project), as: ClaudeAnswer.self, timeout: 180)
    }

    /// "claude-opus-5-5" → "Claude Opus 5.5", also for models this app does not know yet
    /// ("claude-sonnet-6-0-20270101" → "Claude Sonnet 6.0"). Anything else stays as it came.
    static func modelName(_ id: String) -> String {
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", parts[1].allSatisfy(\.isLetter) else { return id }
        let nums = parts.dropFirst(2).prefix { $0.count <= 2 && $0.allSatisfy(\.isNumber) }
        guard !nums.isEmpty else { return id }
        return "Claude " + parts[1].prefix(1).uppercased() + parts[1].dropFirst() + " " + nums.joined(separator: ".")
    }

    /// A build that ended in an error on the platform, or a deploy started here that failed.
    /// Broader than `Item.lastFailed` (what autofix can fix): every failure state can be explained.
    static func isFailed(_ item: Item) -> Bool {
        if case .failed = item.state { return true }
        return item.anyFailure
    }

    /// Claude answers in Markdown: bold, code and links rendered, line breaks and list dashes kept.
    /// Text that is no valid Markdown is shown as written.
    static func rendered(_ text: String) -> AttributedString {
        guard var out = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        return showingLinkTargets(&out)
    }

    /// A link in an answer may come from a log (prompt injection): only web links stay clickable, and the domain stands
    /// behind each one, so the click is not blind. "[docs](https://example.com/x)" reads "docs (example.com)".
    static func showingLinkTargets(_ s: inout AttributedString) -> AttributedString {
        let links = s.runs.compactMap { r in r.link.map { (range: r.range, url: $0) } }
        // From the back, so the places of the earlier links stay as they are.
        for (range, url) in links.reversed() {
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased(), !host.isEmpty else {
                s[range].link = nil
                continue
            }
            let shown = String(s[range].characters)
            if shown.lowercased().contains(host) { continue }
            s.characters.insert(contentsOf: " (\(host))", at: range.upperBound)
        }
        return s
    }
}

// MARK: - Settings > Claude in the app

struct ClaudeAISettings: View {
    @AppStorage(ClaudeAI.enabledKey) private var enabled = false
    @State private var status: ClaudeAIStatus?
    @State private var unread = false
    @State private var askForget = false
    /// The projects, so the script's output shows stand-ins in demo mode.
    let items: [Item]
    /// Read so the output redraws at once when demo mode is switched (⇧⌘D).
    @AppStorage("demoMode") private var demoMode = false
    @AppStorage(ShipVerdict.autoKey) private var autoVerdict = false
    init(status: ClaudeAIStatus? = nil, items: [Item] = []) { _status = State(initialValue: status); self.items = items }
    @State private var key = ""
    @State private var cap = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false

    var body: some View {
        Section {
            Toggle(L("Ask Claude with my own API key", "Claude mit meinem eigenen API-Schlüssel fragen"), isOn: $enabled)
            Text(L("Explain a failed build, write plain release notes and check what is about to ship, with your own Anthropic API key. Only masked text is sent (log excerpts, commit titles, file names), straight to Anthropic. Off by default.",
                   "Fehlgeschlagene Builds erklären, verständliche Release-Notes schreiben und prüfen, was live gehen soll, mit deinem eigenen Anthropic-API-Schlüssel. Gesendet wird nur maskierter Text (Log-Auszüge, Commit-Titel, Dateinamen), direkt an Anthropic. Standardmäßig aus."))
                .font(.caption).foregroundStyle(.secondary)
            if enabled {
                HStack {
                    SecureField(L("API key", "API-Schlüssel"), text: $key, prompt: Text("sk-ant-…"))
                    Button(L("Save", "Speichern")) { Task { await saveKey() } }
                        .disabled(!key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-ant-") || busy)   // saveKey trims too
                    Image(systemName: status?.key == true ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(status?.key == true ? Color.good : .secondary)
                        .accessibilityLabel(status?.key == true ? L("Key saved", "Schlüssel gespeichert") : L("No key", "Kein Schlüssel"))
                }
                if status?.envHidesKeychain == true {
                    // Often another account's key (Claude Code's): its credit is spent, not this one's.
                    Text(L("ANTHROPIC_API_KEY in the environment is used, not the key saved here. Set DEPLOYS_ANTHROPIC_API_KEY or unset it to use the saved key.",
                           "ANTHROPIC_API_KEY aus der Umgebung wird benutzt, nicht der hier gespeicherte Schlüssel. Setze DEPLOYS_ANTHROPIC_API_KEY oder entferne sie, um den gespeicherten zu nutzen."))
                        .font(.caption).foregroundStyle(Color.warningText).fixedSize(horizontal: false, vertical: true)
                } else if status?.source == "env" {
                    Text(L("ANTHROPIC_API_KEY is set in the environment and is used instead.", "ANTHROPIC_API_KEY ist in der Umgebung gesetzt und wird stattdessen benutzt."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(L("Verify", "Prüfen")) { Task { await run(["ai", "verify"], show: true) } }
                        .disabled(status?.key != true || busy)
                        .help(L("Looks up the chosen model with the key; costs nothing", "Fragt mit dem Schlüssel das gewählte Modell ab; kostet nichts"))
                    Button(L("Get a key", "Schlüssel holen")) { NSWorkspace.shared.open(URL(string: "https://console.anthropic.com/settings/keys")!) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                    if status?.source == "keychain" {
                        Button(L("Forget key …", "Schlüssel löschen …"), role: .destructive) { askForget = true }
                            .confirmationDialog(L("Delete the saved key?", "Den gespeicherten Schlüssel löschen?"), isPresented: $askForget) {
                                Button(L("Forget key", "Schlüssel löschen"), role: .destructive) { Task { await run(["ai", "forget-key"]) } }
                            } message: {
                                Text(L("It is removed from the keychain; to use Claude here again, you enter a key again.",
                                       "Er wird aus dem Schlüsselbund entfernt; um Claude hier wieder zu nutzen, gibst du erneut einen Schlüssel ein."))
                            }
                    }
                }
                if let s = status {
                    Picker(L("Model", "Modell"), selection: Binding(get: { s.model }, set: { m in Task { await run(["ai", "model", m]) } })) {
                        ForEach(s.models, id: \.self) { Text(ClaudeAI.modelName($0)).tag($0) }
                    }
                    Text(L("Each question uses a model of its own: the small one explains a failed build, the large one judges whether something can go live. This picker is the model for everything else and, once chosen, for all questions; in Terminal: deploys ai model <question> <model|auto>.",
                           "Jede Frage hat ihr eigenes Modell: das kleine erklärt einen fehlgeschlagenen Build, das große urteilt, ob etwas live gehen kann. Die Auswahl hier gilt für alles andere und, einmal gewählt, für alle Fragen; im Terminal: deploys ai model <Frage> <Modell|auto>."))
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle(L("Check critical projects before going live", "Kritische Projekte vor dem Live-Schalten prüfen"), isOn: $autoVerdict)
                    Text(L("For a project marked critical, the \"Put this live now?\" question asks Claude \"Is this safe to ship?\" and shows a traffic light. It never stops a deploy and uses tokens each time the question opens.",
                           "Bei einem als kritisch markierten Projekt fragt der Dialog „Jetzt live schalten?“ Claude „Kann das live gehen?“ und zeigt eine Ampel. Er hält nie einen Deploy auf und braucht jedes Mal Tokens, wenn er sich öffnet."))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField(L("Monthly cap (tokens)", "Monatslimit (Tokens)"), text: $cap, prompt: Text("\(s.cap)"))
                            .onSubmit { Task { await saveCap() } }
                        Button(L("Set", "Setzen")) { Task { await saveCap() } }.disabled(ClaudeAI.parseCap(cap) == nil || busy)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: Double(min(s.used, s.cap)), total: Double(max(s.cap, 1)))
                            .tint(s.used >= s.cap ? .red : s.used * 5 >= s.cap * 4 ? .orange : .accentColor)
                        Text(L("\(uiInt(s.used)) of \(uiInt(s.cap)) tokens this month (counted on this Mac)",
                               "\(uiInt(s.used)) von \(uiInt(s.cap)) Tokens diesen Monat (auf diesem Mac gezählt)"))
                            .font(.caption).foregroundStyle(.secondary)
                        // From 80 % on, before the red bar at 100 %: the person can raise the cap or wait for the next month.
                        if s.cap > 0, s.used * 5 >= s.cap * 4, s.used < s.cap {
                            Text(L("80 % of the monthly cap is used.", "80 % des Monatslimits sind verbraucht.")).font(.caption).foregroundStyle(Color.warningText)
                        }
                    }
                }
                if unread {
                    ErrorText(L("The state of the key could not be read (deploys ai status).", "Der Stand des Schlüssels ließ sich nicht lesen (deploys ai status)."))
                }
                if let message {
                    if failed { ErrorText(Demo.scrub(message, items: items)) }
                    else { Text(Demo.scrub(message, items: items)).font(.caption).textSelection(.enabled).foregroundStyle(.secondary) }
                }
            }
        } header: {
            Text(L("Claude in the app", "Claude in der App"))
        }
        .task(id: enabled) { if enabled { await reload() } }
    }

    private func reload() async {
        let had = status?.key, model = status?.model
        status = await ClaudeAI.status()
        unread = status == nil
        // A kept answer came from the model before.
        if status?.model != model { ClaudeAI.forgetAnswers() }
        if status?.key != had { ClaudeAI.forgetAnswers(); ClaudeAI.forgetKeyCheck(); NotificationCenter.default.post(name: ClaudeAI.keyChanged, object: nil) }
    }

    private func saveKey() async {
        busy = true; defer { busy = false }
        do {
            _ = try await Tool.run(["ai", "set-key"], stdin: key.trimmingCharacters(in: .whitespacesAndNewlines), timeout: 20)
            key = ""; message = L("Key saved in the keychain.", "Schlüssel im Schlüsselbund gespeichert."); failed = false
            // Another key in place of one: "a key is there" does not change, the kept answers go all the same.
            ClaudeAI.forgetAnswers()
            await PhoneLinkModel.shared.pushIfOn()
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await reload()
    }

    private func saveCap() async {
        guard let n = ClaudeAI.parseCap(cap) else { return }
        await run(["ai", "cap", "\(n)"]); cap = ""
    }

    private func run(_ args: [String], show: Bool = false) async {
        busy = true; defer { busy = false }
        do {
            let out = String(data: try await Tool.run(args, timeout: 30), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            message = show ? out : nil; failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await reload()
    }
}

/// Claude's Markdown, shown as such: paragraphs and list lines with bold, italics, links and
/// `code`, and fenced code blocks in a monospaced box.
struct MarkdownText: View {
    let text: String

    struct Block: Identifiable, Equatable { let id: Int; let code: Bool; let text: String }

    /// Code fences (also one never closed) and the text between them. Pure.
    nonisolated static func blocks(_ text: String) -> [Block] {
        var out: [Block] = [], buf: [String] = [], inCode = false
        func flush() {
            let t = buf.joined(separator: "\n")
            if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(Block(id: out.count, code: inCode, text: t)) }
            buf = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { flush(); inCode.toggle(); continue }
            buf.append(line)
        }
        flush()
        return out
    }

    /// A heading is one to six # and then a space; "#42 adds a migration" is not one.
    static func isHeading(_ line: String) -> Bool {
        let marks = line.prefix { $0 == "#" }.count
        return (1...6).contains(marks) && line.dropFirst(marks).first == " "
    }

    /// One line as shown: a heading without its marks, a list line with a bullet. Pure.
    static func plainLine(_ l: String) -> String {
        var t = l
        if isHeading(t) { t = String(t.drop { $0 == "#" }.drop { $0 == " " }) }
        if t.hasPrefix("- ") || t.hasPrefix("* ") { t = "• " + t.dropFirst(2) }
        return t == l ? l : t.trimmingCharacters(in: .whitespaces)
    }

    /// The lines of a paragraph as inline Markdown; headings are bold. Pure.
    static func lines(_ s: String) -> String {
        s.components(separatedBy: "\n").map { l in
            isHeading(l) ? "**" + plainLine(l).replacingOccurrences(of: "**", with: "") + "**" : plainLine(l)
        }.joined(separator: "\n")
    }

    private func inline(_ s: String) -> AttributedString {
        // Headings and bullets read as plain lines; the rest is Markdown inside a line.
        ClaudeAI.rendered(Self.lines(s))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.blocks(text)) { b in
                if b.code {
                    Text(b.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .accessibilityLabel(L("Code: ", "Code: ") + b.text)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
                } else {
                    Text(inline(b.text)).textSelection(.enabled)
                        .accessibilityAddTraits(Self.isHeading(b.text) ? .isHeader : [])
                }
            }
        }
        // A link in an answer is data from a log or a commit text that may carry an injection:
        // only http(s) opens, anything else (file:, custom schemes) is dropped (IDEEN-11 206).
        .environment(\.openURL, OpenURLAction { SafeLink.ok($0) ? .systemAction : .discarded })
    }
}

// MARK: - "Ask Claude" in the detail sheet and the build log

/// One menu, shown only when Claude in the app is on and a key is there. The answer opens in a sheet.
struct ClaudeMenu: View {
    @ObservedObject var store: Store
    let item: Item
    /// Release notes and the ship check need waiting commits (the detail sheet); the build log offers only the failure.
    var waiting = true
    @AppStorage(ClaudeAI.enabledKey) private var enabled = false
    @State private var hasKey = false
    @State private var asking: ClaudeAI.Ask?

    var body: some View {
        // Asking (your API key, an answer here) and fixing (Autofix, a pull request) in one menu,
        // each item saying what it does.
        let canAsk = enabled && hasKey && (waiting || ClaudeAI.isFailed(item))
        let canFix = store.canFixWithClaude(item)
        Group {
            if canAsk || canFix {
                Menu {
                    if canAsk {
                        if ClaudeAI.isFailed(item) {
                            Button(ClaudeAI.Ask.explain.title + L(" – answer here", " – Antwort hier")) { asking = .explain }
                        }
                        if waiting {
                            Button(ClaudeAI.Ask.notes(isGerman ? "de" : "en").title) { asking = .notes(isGerman ? "de" : "en") }
                            Button(ClaudeAI.Ask.ship.title) { asking = .ship }
                        }
                        if waiting || ClaudeAI.isFailed(item) {
                            Button(ClaudeAI.Ask.question("").title + " …") { asking = .question("") }
                        }
                    }
                    if canFix {
                        if canAsk { Divider() }
                        Button(L("Fix with Claude – opens a pull request", "Mit Claude beheben – öffnet einen Pull Request")) {
                            Task { await store.fixWithClaude(item) }
                        }
                        .disabled(store.autofixBusy(item))
                    }
                } label: {
                    Label("Claude", systemImage: "sparkles")
                }
                .fixedSize()
                .help(L("Ask Claude (masked text, your own key) or hand the failed build to your Autofix routine",
                        "Claude fragen (maskierter Text, eigener Schlüssel) oder den fehlgeschlagenen Build an deine Autofix-Routine geben"))
                .sheet(item: $asking) { a in
                    // "Fix with Claude" as in the row: the same caps, setup offer and toast.
                    ClaudeAnswerSheet(item: item, ask: a,
                                      onAutofix: store.canFixWithClaude(item) ? { Task { await store.fixWithClaude(item) } } : nil)
                }
            }
        }
        .alwaysThere()
        .task(id: enabled) { if enabled { hasKey = await ClaudeAI.hasKey() } }
        // A key saved in Settings, or set in Terminal while the app was in the background.
        .onReceive(NotificationCenter.default.publisher(for: ClaudeAI.keyChanged)) { _ in
            Task { if enabled { hasKey = await ClaudeAI.hasKey() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { if enabled && !hasKey { hasKey = await ClaudeAI.hasKey() } }
        }
    }
}

/// The clicks on "Ask again" / "Try again": each asks past the kept answers once, not every request after it
/// (a language switch would pay again for an answer already there).
struct AskAttempt {
    private(set) var count = 0
    private var fresh = false
    mutating func again() { count += 1; fresh = true }
    /// True for the one request the click asked for.
    mutating func takeFresh() -> Bool { defer { fresh = false }; return fresh }
}

struct ClaudeAnswerSheet: View {
    let item: Item
    @State var ask: ClaudeAI.Ask
    @Environment(\.dismiss) private var dismiss
    @State private var answer: ClaudeAnswer?
    @State private var error: String?
    @State private var attempt = AskAttempt()
    /// The text field for your own question; sent with Return or "Ask".
    @State private var draft = ""
    /// Hands this failed build to Autofix (`Store.fixWithClaude`); nil when Autofix cannot take it.
    let onAutofix: (() -> Void)?
    /// `answer` is given only by tests and screenshots.
    init(item: Item, ask: ClaudeAI.Ask, onAutofix: (() -> Void)? = nil, answer: ClaudeAnswer? = nil) {
        self.item = item; self.onAutofix = onAutofix; _ask = State(initialValue: ask)
        _answer = State(initialValue: answer); preset = answer != nil
    }
    private let preset: Bool

    private var typedQuestion: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !typedQuestion.isEmpty && typedQuestion.count <= ClaudeAI.Ask.maxQuestion }
    /// Waiting for the question to be typed: nothing is asked yet.
    private var awaitingQuestion: Bool { if case .question(let q) = ask { return q.isEmpty }; return false }
    private func send() { if canSend { ask = .question(typedQuestion); error = nil } }

    private var lang: String { if case .notes(let l) = ask { return l }; return "en" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.orange)
                Text(ask.title + " · " + Demo.mask(item.name)).font(.headline)
                Spacer()
                if case .notes = ask {
                    Picker("", selection: Binding(get: { lang }, set: { ask = .notes($0) })) {
                        Text("EN").tag("en"); Text("DE").tag("de")
                    }
                    .pickerStyle(.segmented).fixedSize().labelsHidden()
                    .accessibilityLabel(L("Language", "Sprache"))
                }
            }
            if case .notes = ask {
                Text(L("Each language is a question of its own and costs tokens; an answer is kept for 30 minutes.",
                       "Jede Sprache ist eine eigene Frage und kostet Tokens; eine Antwort bleibt 30 Minuten erhalten."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Group {
                if awaitingQuestion {
                    Text(L("Ask anything about this project, for example: Why was the build slower yesterday? Claude gets the same masked facts, commits and build log as for the fixed questions.",
                           "Frag etwas zu diesem Projekt, zum Beispiel: Warum war der Build gestern langsamer? Claude bekommt dieselben maskierten Fakten, Commits und Build-Logs wie bei den festen Fragen."))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if let answer {
                    // Markdown as it is meant (lists, bold, code); "Copy" still copies the raw text.
                    ScrollView {
                        MarkdownText(text: Demo.scrub(answer.text, items: [item])).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("AI answer: logs and commit texts are untrusted input, so check it before you act on it.",
                               "KI-Antwort: Logs und Commit-Texte sind unvertraute Eingaben, bitte prüfen, bevor du handelst."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if let error {
                    VStack(alignment: .leading, spacing: 8) {
                        ErrorText(Demo.scrub(error, items: [item]))
                        Button(L("Try again", "Nochmal versuchen")) { attempt.again() }
                    }
                } else {
                    VStack(spacing: 8) {
                        ProgressView(L("Asking Claude …", "Frage Claude …"))
                        // Closing the sheet ends the task and with it the call: no tokens are spent on an answer nobody reads.
                        Button(L("Cancel the question", "Frage abbrechen")) { dismiss() }.controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 120, maxHeight: .infinity, alignment: .topLeading)
            if case .question = ask {
                HStack {
                    TextField(L("Your question", "Deine Frage"), text: $draft)
                        .textFieldStyle(.roundedBorder).onSubmit { send() }
                        .accessibilityLabel(L("Your question about this project", "Deine Frage zu diesem Projekt"))
                    Button(L("Ask", "Fragen")) { send() }.disabled(!canSend)
                        .help(L("Asks Claude with your key and costs tokens", "Fragt Claude mit deinem Schlüssel und kostet Tokens"))
                }
                if typedQuestion.count > ClaudeAI.Ask.maxQuestion {
                    Text(L("The question is longer than \(ClaudeAI.Ask.maxQuestion) characters.", "Die Frage ist länger als \(ClaudeAI.Ask.maxQuestion) Zeichen."))
                        .font(.caption).foregroundStyle(.red)
                }
            }
            if let answer {
                Text(L("\(ClaudeAI.modelName(answer.model)) · \(uiInt(answer.tokens)) tokens · \(uiInt(answer.used)) of \(uiInt(answer.cap)) this month",
                       "\(ClaudeAI.modelName(answer.model)) · \(uiInt(answer.tokens)) Tokens · \(uiInt(answer.used)) von \(uiInt(answer.cap)) diesen Monat"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let answer {
                    CopyButton(title: L("Copy", "Kopieren")) { answer.text }
                    Button(L("Ask again", "Neu fragen")) { attempt.again() }
                        .help(L("Asks Claude anew and costs tokens; without it the kept answer is shown", "Fragt Claude neu und kostet Tokens; sonst bleibt die gemerkte Antwort"))
                    if case .notes = ask {
                        ShareLink(item: answer.text) { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }
                    }
                    if ask == .explain, let onAutofix {
                        Button(L("Fix with Claude", "Mit Claude beheben")) { onAutofix(); dismiss() }
                            .help(L("A Claude Code session fixes this build and opens a pull request", "Eine Claude-Code-Sitzung behebt diesen Build und öffnet einen Pull Request"))
                    }
                }
                Spacer()
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 260, idealHeight: 340)
        .task(id: "\(ask.id)|\(attempt.count)") {
            if preset { return }
            answer = nil; error = nil
            if awaitingQuestion { return }
            // The same question about the same build is answered from the cache (no tokens);
            // "Ask again" / "Try again" asks anew, once, and keeps the new answer; a later language change reads the kept ones.
            let fresh = attempt.takeFresh()
            do {
                if let version = ClaudeAI.cacheVersion(ask, item: item) {
                    answer = try await ClaudeAI.ask(ask, project: item.id, version: version, fresh: fresh)
                } else {
                    answer = try await ClaudeAI.ask(ask, project: item.id)
                }
            } catch { self.error = LogTools.maskSecrets(error.localizedDescription) }
        }
    }
}
