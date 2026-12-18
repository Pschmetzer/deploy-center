// Deploy Center — the browser's ChatGPT parts: the session list (search, filter, several marked at once, a hint on
// sessions that look like something to build) and the sign-in state of chatgpt.com in the browser's own cookie store.
// Everything here only reads; a hand-over starts on a click and bundles the marked sessions into one brief.
// The sign-in state looks at the NAMES of the cookies only, never at a value.

import SwiftUI
import WebKit

enum ChatGPTCandidate {
    static let words = ["build", "implement", "fix", "bug", "refactor", "script", "code", "app", "api", "feature", "test",
                        "bauen", "baue", "umsetzen", "fehler", "skript", "funktion", "programm"]

    /// A hint only: the title names a task, or the session ran in a project folder (not home, not ~/.codex). Pure.
    static func isCandidate(title: String?, cwd: String?, home: String = NSHomeDirectory()) -> Bool {
        let t = (title ?? "").lowercased()
        if words.contains(where: { t.contains($0) }) { return true }
        guard let c = cwd, !c.isEmpty, c != home, c != "/", !c.contains("/.codex") else { return false }
        return true
    }

    /// For a conversation that was read: code blocks, or the person asking for something to be built. Pure.
    static func isCandidate(messages: [ChatGPTMessage]) -> Bool {
        messages.contains { $0.text.contains("```") }
            || messages.contains { m in m.role == "user" && words.contains(where: { w in m.text.lowercased().contains(w) }) }
    }

    /// The sessions the search text and the candidate filter keep. Pure.
    static func filter(_ list: [CodexThreads.Entry], query: String, onlyCandidates: Bool) -> [CodexThreads.Entry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return list.filter { e in
            let hay = ((e.title ?? "") + " " + (e.cwd ?? "")).lowercased()
            return (!onlyCandidates || isCandidate(title: e.title, cwd: e.cwd)) && words.allSatisfy { hay.contains($0) }
        }
    }
}

enum ChatGPTLogin {
    /// Signed in when a session-token cookie of chatgpt.com / openai.com is there. Only names are looked at. Pure.
    static func signedIn(cookieNames: [String]) -> Bool {
        cookieNames.contains { $0.lowercased().contains("session-token") }
    }
}

@MainActor final class ChatGPTStatus: ObservableObject {
    static let shared = ChatGPTStatus()
    /// nil: not looked at yet.
    @Published private(set) var signedIn: Bool?
    @Published private(set) var checkedAt: Date?
    /// Set by the search: the ChatGPT tab opens its session list with this text in the search field.
    @Published var openList: String?

    var text: String {
        switch signedIn {
        case .some(true): return L("ChatGPT: signed in", "ChatGPT: angemeldet")
        case .some(false): return L("ChatGPT: not signed in — open the ChatGPT tab and sign in yourself", "ChatGPT: nicht angemeldet — im ChatGPT-Tab selbst anmelden")
        case .none: return L("ChatGPT: not checked yet", "ChatGPT: noch nicht geprüft")
        }
    }

    func refresh() async {
        let store = WKWebsiteDataStore(forIdentifier: AppBrowser.storeID)
        let cookies = await store.httpCookieStore.allCookies()
        let names = cookies.filter { WebPolicy.under($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(), "chatgpt.com")
                                     || WebPolicy.under($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(), "openai.com") }
            .map(\.name)
        signedIn = ChatGPTLogin.signedIn(cookieNames: names)
        checkedAt = Date()
    }
}

extension AppBrowser {
    /// One brief for all marked sessions: each one under its own heading. Only on a click.
    func handOverMany(_ marked: [CodexThreads.Entry]) async {
        note = nil
        guard !marked.isEmpty else { return }
        var all: [ChatGPTMessage] = []
        var included: [CodexThreads.Entry] = [], skipped: [CodexThreads.Entry] = [], cut: [CodexThreads.Entry] = []
        for t in marked {
            let m = await CodexThreads.messages(t.id)
            guard !m.isEmpty else { skipped.append(t); continue }
            included.append(t)
            if await CodexThreads.truncated(t.id) { cut.append(t) }
            all.append(ChatGPTMessage(role: "──", text: L("Session: ", "Sitzung: ") + CodexThreads.shortTitle(t.title)))
            all += m
        }
        guard !all.isEmpty else {
            note = L("The marked sessions have no readable messages.", "Die markierten Sitzungen haben keine lesbaren Nachrichten."); return
        }
        let folders = Set(included.compactMap(\.cwd))
        let first = CodexThreads.shortTitle(included[0].title)
        let title = included.count == 1 ? first : L("\(included.count) sessions: \(first) …", "\(included.count) Sitzungen: \(first) …")
        var source = L("\(included.count) local sessions from ~/.codex", "\(included.count) lokale Sitzungen aus ~/.codex")
        var warnings: [String] = []
        if !skipped.isEmpty {
            let names = skipped.map { CodexThreads.shortTitle($0.title) }.joined(separator: ", ")
            warnings.append(L("Not readable and left out: \(names).", "Nicht lesbar und weggelassen: \(names)."))
        }
        if !cut.isEmpty {
            warnings.append(L("Long session(s): only the newest \(CodexThreads.messageLimit) messages each were taken over.",
                              "Lange Sitzung(en): nur die neuesten \(CodexThreads.messageLimit) Nachrichten je Sitzung wurden übernommen."))
        }
        if folders.count > 1 {
            warnings.append(L("The sessions come from different folders: treat each session's requests as its own goal, and act only on those that belong to the folder you build in.",
                              "Die Sitzungen stammen aus verschiedenen Ordnern: Die Wünsche jeder Sitzung sind ein eigenes Ziel; nur die zum Bauordner passenden umsetzen."))
        }
        if !warnings.isEmpty { source += "\n\n" + warnings.joined(separator: "\n") }
        await deliver(title: title, source: source, folder: folders.count == 1 ? folders.first : nil, messages: all)
        let shown = warnings.filter { $0 != warnings.last || folders.count <= 1 }
        if !shown.isEmpty { note = (note.map { $0 + " " } ?? "") + shown.joined(separator: " ") }
    }
}

struct ChatGPTThreadList: View {
    let close: () -> Void
    @ObservedObject var browser = AppBrowser.shared
    @ObservedObject var status = ChatGPTStatus.shared
    @State private var search = ""
    @State private var onlyCandidates = false
    @State private var marked: Set<String> = []

    /// The marked sessions that are still in the list (an archived one drops out).
    private var available: [CodexThreads.Entry] { browser.threads.filter { marked.contains($0.id) } }
    private var shown: [CodexThreads.Entry] { ChatGPTCandidate.filter(browser.threads, query: search, onlyCandidates: onlyCandidates) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Sessions of the ChatGPT app and Codex on this Mac", "Sitzungen der ChatGPT-App und von Codex auf diesem Mac")).font(.headline)
            Text(status.text).font(.caption).foregroundStyle(status.signedIn == true ? Color.green : Color.secondary)
            if !browser.threads.isEmpty {
                HStack {
                    TextField(L("Search title or folder", "Titel oder Ordner suchen"), text: $search).textFieldStyle(.roundedBorder)
                    Toggle(L("Candidates only", "Nur Kandidaten"), isOn: $onlyCandidates).toggleStyle(.checkbox)
                }
            }
            if browser.threads.isEmpty {
                Text(browser.threadsLoaded ? L("None found under ~/.codex.", "Unter ~/.codex keine gefunden.") : L("Loading …", "Lädt …"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(shown) { t in row(t) }
                    }
                }
                .frame(height: min(CGFloat(max(shown.count, 1)) * 40, 360))   // a popover gives a scroll view no height
                HStack {
                    Button(L("Hand all marked to Claude (\(available.count))", "Alle markierten an Claude übergeben (\(available.count))")) {
                        let picked = available
                        close(); Task { await browser.handOverMany(picked) }
                    }
                    .disabled(available.isEmpty).buttonStyle(.borderedProminent)
                    Button(L("Mark shown", "Angezeigte markieren")) { marked.formUnion(shown.map(\.id)) }
                    Button(L("Clear", "Leeren")) { marked = [] }.disabled(available.isEmpty)
                }
                if browser.threads.count >= browser.threadLimit {
                    HStack {
                        Text(L("Only the newest \(browser.threads.count) sessions are listed.", "Nur die neuesten \(browser.threads.count) Sitzungen sind gelistet."))
                            .font(.caption).foregroundStyle(.secondary)
                        Button(L("Load older", "Ältere laden")) { Task { await browser.loadOlderThreads() } }
                            .buttonStyle(.link).font(.caption)
                    }
                }
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 560, alignment: .leading)
        .task {
            await status.refresh()
            if let q = status.openList { search = q; status.openList = nil }
        }
    }

    private func row(_ t: CodexThreads.Entry) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { marked.contains(t.id) }, set: { if $0 { marked.insert(t.id) } else { marked.remove(t.id) } })) { EmptyView() }
                .toggleStyle(.checkbox).labelsHidden().accessibilityLabel(L("Mark", "Markieren"))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(Demo.mask(CodexThreads.shortTitle(t.title))).lineLimit(1)
                    if ChatGPTCandidate.isCandidate(title: t.title, cwd: t.cwd) {
                        Text(L("Handover candidate", "Übergabe-Kandidat")).font(.caption2)
                            .padding(.horizontal, 4).background(Color.accentColor.opacity(0.18), in: Capsule())
                            .help(L("Looks like code or a task. Only a hint: nothing is handed over without your click.",
                                    "Sieht nach Code oder einer Aufgabe aus. Nur ein Hinweis: ohne deinen Klick wird nichts übergeben."))
                    }
                }
                Text(detail(t)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(L("Hand to Claude", "An Claude übergeben")) { close(); Task { await browser.handOver(t) } }
            Button { Task { await browser.archive(t) } } label: { Image(systemName: "archivebox") }
                .help(L("Archive in Codex (codex archive)", "In Codex archivieren (codex archive)"))
                .accessibilityLabel(L("Archive", "Archivieren"))
        }
    }

    private func detail(_ t: CodexThreads.Entry) -> String {
        let when = t.updated.map { uiDate(Date(timeIntervalSince1970: TimeInterval($0)), date: .abbreviated, time: .shortened) } ?? ""
        let folder = Demo.mask((t.cwd ?? "").split(separator: "/").last.map(String.init) ?? "")
        return [when, folder].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
