// Deploy Center — Small views around the list: the "i" look at a row, everything that goes live next, the trend of
// waiting pull requests, how far one branch's project is ahead of another's, the migration file link and
// "Save as deploy group". None of them starts a deploy.

import SwiftUI
import AppKit

struct PeekSheet: View {
    let item: Item
    /// Why "Nothing waits" is not known (Store.uncounted); nil when it is.
    var uncounted: String? = nil
    @Environment(\.dismiss) private var dismiss
    private func title(_ s: String) -> String { Demo.on ? Demo.scrub(s, items: [item]) : s }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Demo.mask(item.name)).font(.headline).accessibilityAddTraits(.isHeader)
            Text(item.hasNewCommits ? Row.waitingText(item) : uncounted ?? L("Nothing waits", "Nichts wartet")).font(.callout)
            if item.hasNewCommits, let r = item.risk {
                ForEach(Array(r.reasons.enumerated()), id: \.offset) { _, x in
                    Label(r.text(x), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(x.level == "red" ? Color.dangerText : Color.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if let l = item.pendingList, !l.isEmpty {
                        ForEach(l) { p in Text(GitHost.prLabel(item.repo, p.n) + " " + title(p.title)).font(.caption).lineLimit(2).help(title(p.title)) }
                    } else if let m = item.headMsg, item.hasNewCommits {
                        Text(title(m)).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            HStack { Spacer(); Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(16).frame(width: 420)
    }
}

/// Every waiting pull request of every project, grouped by repo.
struct NextUpButton: View {
    let items: [Item]
    @State private var open = false

    static func groups(_ items: [Item]) -> [(repo: String, prs: [ShippedPR])] {
        var order: [String] = [], map: [String: [ShippedPR]] = [:]
        for i in items where i.hasNewCommits {
            guard let l = i.pendingList, !l.isEmpty else { continue }
            let k = i.repo ?? i.name
            if map[k] == nil { order.append(k) }
            for p in l where !(map[k]?.contains { $0.n == p.n } ?? false) { map[k, default: []].append(p) }
        }
        return order.map { (repo: $0, prs: map[$0] ?? []) }
    }

    var body: some View {
        let g = Self.groups(items)
        if !g.isEmpty {
            Button { open = true } label: { Image(systemName: "list.bullet.rectangle") }
                .buttonStyle(.borderless)
                .help(L("What goes live next", "Was als Nächstes live geht"))
                .accessibilityLabel(L("What goes live next", "Was als Nächstes live geht"))
                .popover(isPresented: $open) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("What goes live next", "Was als Nächstes live geht")).font(.headline)
                            ForEach(g, id: \.repo) { group in
                                Text(Demo.mask(group.repo)).font(.caption.weight(.semibold)).padding(.top, 4)
                                ForEach(group.prs) { p in
                                    let t = Demo.on ? Demo.scrub(p.title, items: items) : p.title
                                    Text(GitHost.prLabel(group.repo, p.n) + " " + t).font(.caption).lineLimit(2).help(t)
                                }
                            }
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(width: 380, height: 360)
                }
        }
    }
}

/// The waiting pull requests of the last 14 days, as a small line.
struct WaitingTrend: View {
    let history: [String: Int]
    static func values(_ history: [String: Int]) -> [Double] { history.keys.sorted().suffix(14).map { Double(history[$0] ?? 0) } }
    var body: some View {
        let v = Self.values(history)
        if v.count >= 2, v.contains(where: { $0 > 0 }) {
            Sparkline(values: v)
                .help(L("Waiting pull requests over the last \(v.count) days", "Wartende Pull Requests der letzten \(v.count) Tage"))
        }
    }
}

/// Another project of the same repo on another branch (staging and production): how many commits this branch
/// has that the other one does not serve yet (`deploys details <repo> <their live commit> <this branch>`).
struct TwinAhead: View {
    let item: Item
    let all: [Item]
    @State private var line: String?

    static func twin(_ item: Item, _ all: [Item]) -> Item? {
        guard let repo = item.repo, item.ref != nil else { return nil }
        return all.first { o in
            (o.platform != item.platform || o.id != item.id) && o.repo.map(RepoGroup.key) == RepoGroup.key(repo)
                && RepoGroup.branch(o.ref) != RepoGroup.branch(item.ref) && !(o.lastSha ?? "").isEmpty
        }
    }

    var body: some View {
        Group {
            if let line { Label(line, systemImage: "arrow.left.arrow.right").font(.caption).foregroundStyle(.secondary) }
        }
        .alwaysThere()
        .task(id: item.id) {
            line = nil
            guard let o = Self.twin(item, all), let repo = item.repo, let base = o.lastSha, let branch = item.ref else { return }
            guard let d = try? await Tool.json(["details", repo, base, branch], as: Details.self, timeout: 60), !d.commits.isEmpty else { return }
            let name = Demo.mask(o.name), b = RepoGroup.branch(item.ref), n = d.commits.count
            line = L("\(b) is \(plural(n, "commit", "commits")) ahead of what \(name) serves", "\(b) ist \(plural(n, "Commit", "Commits")) vor dem, was \(name) ausliefert")
        }
    }
}

/// The file of a migration, at the commit that waits.
enum MigrationFile {
    @MainActor static func url(repo: String, at ref: String, file: String) -> URL? {
        let blob = GitHost(repo: repo) == .github ? "/blob/" : "/-/blob/"
        guard let path = (ref + "/" + file).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?"))) else { return nil }
        return URL(string: GitHost.web(repo) + blob + path)
    }
}

/// "Save as deploy group": `deploys group add <name> <projects>`, backends (Render) first as the queue orders them.
enum DeployGroupSave {
    static func members(_ items: [Item]) -> [String] {
        items.filter(\.deployable).sorted { ($0.platform == .vercel ? 1 : 0) < ($1.platform == .vercel ? 1 : 0) }.map { "\($0.platform.cli):\($0.name)" }
    }
    /// A group name is letters, digits, . _ - only.
    static func clean(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "-" }) }

    @MainActor static func ask(repo: String, items: [Item], store: Store) {
        let list = members(items)
        guard list.count >= 2 else {
            store.show(Store.Toast(text: L("A group needs two projects that can be deployed", "Eine Gruppe braucht zwei deploybare Projekte"), ok: false)); return
        }
        let a = NSAlert()
        a.messageText = L("Save as deploy group", "Als Deploy-Gruppe speichern")
        a.informativeText = L("Order: ", "Reihenfolge: ") + list.map { Demo.mask(String($0.split(separator: ":", maxSplits: 1).last ?? "")) }.joined(separator: " → ")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = Demo.on ? "" : clean(String(repo.split(separator: "/").last ?? ""))
        a.accessoryView = field
        a.addButton(withTitle: L("Save", "Speichern")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = clean(field.stringValue.trimmingCharacters(in: .whitespaces))
        guard !name.isEmpty else { return }
        Task {
            // `group add` replaces a group of the same name without asking: ask here, with the old order.
            let old = (try? await Tool.json(["group", "list", "--json"], as: [String: [String]].self, timeout: 30))?[name]
            if let old {
                let r = NSAlert()
                r.messageText = L("Replace group \(name)?", "Gruppe \(name) ersetzen?")
                r.informativeText = L("Old order: ", "Bisherige Reihenfolge: ") + old.map { Demo.mask(String($0.split(separator: ":", maxSplits: 1).last ?? "")) }.joined(separator: " → ")
                r.addButton(withTitle: L("Replace", "Ersetzen")); r.addButton(withTitle: L("Cancel", "Abbrechen"))
                guard r.runModal() == .alertFirstButtonReturn else { return }
            }
            do {
                _ = try await Tool.run(["group", "add", name] + list, timeout: 60)
                store.show(Store.Toast(text: L("Group \(name) saved", "Gruppe \(name) gespeichert"), ok: true))
            } catch { store.show(Store.Toast(text: Tool.shorten(error.localizedDescription), ok: false)) }
        }
    }
}

/// The commit each project's branch stood at when the app was last left: a dot marks what moved since.
enum SeenHeads {
    static let key = "seenHeads"
    static func all(_ d: UserDefaults = .standard) -> [String: String] { (d.dictionary(forKey: key) as? [String: String]) ?? [:] }
    static func isNew(_ i: Item, _ d: UserDefaults = .standard) -> Bool {
        guard i.hasNewCommits, let head = i.headSha, let seen = all(d)["\(i.platform.cli)/\(i.id)"] else { return false }
        return seen != head
    }
    static func mark(_ items: [Item], _ d: UserDefaults = .standard) {
        var m = all(d)
        for i in items { if let h = i.headSha { m["\(i.platform.cli)/\(i.id)"] = h } }
        d.set(m, forKey: key)
        revision += 1
    }
    /// Counts up with every mark, for caches of "unread".
    nonisolated(unsafe) static var revision = 0
}

/// The person's own symbol per project, kept on this Mac.
enum ProjectSymbol {
    static let key = "projectSymbols"
    static let choices = ["🚀", "🛒", "🌐", "📦", "🔧", "📱", "💳", "📊", "✉️", "🧪", "⭐️", "🐳"]
    static func of(_ i: Item, _ d: UserDefaults = .standard) -> String? { (d.dictionary(forKey: key) as? [String: String])?["\(i.platform.cli)/\(i.id)"] }
    static func set(_ i: Item, _ symbol: String, _ d: UserDefaults = .standard) {
        var m = (d.dictionary(forKey: key) as? [String: String]) ?? [:]
        m["\(i.platform.cli)/\(i.id)"] = symbol.isEmpty ? nil : symbol
        d.set(m, forKey: key)
    }
}
