import SwiftUI

/// Speed mode priority (`deploys speed set priority`): these repos are merged first, in this order; with workers left
/// over, those go to the priority repos' conflicts. Shown in Speed Mode Live and in the speed settings.
enum SpeedPriority {
    static func list(_ s: SpeedStatus?) -> [String] { s?.priority ?? [] }
    static func has(_ s: SpeedStatus?, _ repo: String) -> Bool {
        list(s).contains { $0.caseInsensitiveCompare(repo) == .orderedSame }
    }
    /// The arguments for `deploys speed`: the new list, or `none` when it is empty.
    static func args(_ l: [String]) -> [String] { ["set", "priority", l.isEmpty ? "none" : l.joined(separator: ",")] }
    static func toggled(_ s: SpeedStatus?, _ repo: String) -> [String] {
        var l = list(s)
        if has(s, repo) { l.removeAll { $0.caseInsensitiveCompare(repo) == .orderedSame } } else { l.append(repo) }
        return l
    }
    static func moved(_ l: [String], _ i: Int, by d: Int) -> [String] {
        var l = l; let j = i + d
        guard l.indices.contains(i), l.indices.contains(j) else { return l }
        l.swapAt(i, j); return l
    }
    /// A repo as the row says and reads it: in demo mode the listed and offered repos are names to mask by themselves.
    static func shown(_ repo: String, among repos: [String], words: Set<String> = [], demo: Bool = Demo.on) -> String {
        Demo.text(repo, words: words.union(Demo.words(repos: repos)), demo: demo)
    }
    /// Repos to offer: the running jobs, the day's journal and the projects in the window, owner/name only, sorted.
    @MainActor static func candidates(_ s: SpeedStatus?, journal: [String] = []) -> [String] {
        let all = (s?.now?.jobs ?? []).map(\.repo) + journal + (Store.current?.allItems.compactMap(\.repo) ?? [])
        var seen = Set<String>(), out: [String] = []
        for r in all where r.split(separator: "/").count == 2 && !has(s, r) && seen.insert(r.lowercased()).inserted { out.append(r) }
        return out.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// One row: "First:" and the priority repos in order (move left/right, remove), plus a menu to add one.
struct SpeedPriorityRow: View {
    @ObservedObject var watch = SpeedWatch.shared
    var journal: [String] = []
    var words: Set<String> = []

    var body: some View {
        let s = watch.status
        let l = SpeedPriority.list(s)
        let c = SpeedPriority.candidates(s, journal: journal)
        let name = { (r: String) in SpeedPriority.shown(r, among: l + c, words: words) }
        HStack(spacing: 6) {
            Image(systemName: "star.fill").foregroundStyle(.yellow).frame(width: 16)
            Text(L("First:", "Zuerst:")).font(.callout.bold())
            if l.isEmpty {
                Text(L("no priority, oldest pull request first", "keine Priorität, ältester PR zuerst")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(l.enumerated()), id: \.element) { i, r in
                HStack(spacing: 2) {
                    Text("\(i + 1). \(name(r))").font(.caption.monospaced())
                    Button { move(l, i, by: -1) } label: { Image(systemName: "chevron.left") }
                        .disabled(i == 0).help(L("Earlier", "Früher")).accessibilityLabel(L("Move \(name(r)) up", "\(name(r)) nach vorn"))
                    Button { move(l, i, by: 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(i == l.count - 1).help(L("Later", "Später")).accessibilityLabel(L("Move \(name(r)) down", "\(name(r)) nach hinten"))
                    Button { set(l.filter { $0 != r }) } label: { Image(systemName: "xmark") }
                        .help(L("Remove from the priority", "Aus der Priorität nehmen")).accessibilityLabel(L("Remove \(name(r))", "\(name(r)) entfernen"))
                }
                .buttonStyle(.borderless).controlSize(.small)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.yellow.opacity(0.15)))
            }
            Menu {
                ForEach(c, id: \.self) { r in Button(name(r)) { set(l + [r]) } }
                if !l.isEmpty { Divider(); Button(L("Clear priority", "Priorität löschen")) { set([]) } }
            } label: { Label(L("Add repo", "Repo hinzufügen"), systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                .disabled(c.isEmpty && l.isEmpty)
            Spacer(minLength: 0)
        }
        .disabled(watch.busy || s == nil)
        .help(L("These repos are merged first, in this order. Workers left over after one per repo go to their conflicts. Everything else still runs.",
                "Diese Repos werden zuerst gemergt, in dieser Reihenfolge. Worker, die nach einem pro Repo übrig sind, gehen an ihre Konflikte. Alles andere läuft weiter."))
    }

    /// Moves one repo and says where it is now, since nothing on screen tells VoiceOver.
    private func move(_ l: [String], _ i: Int, by d: Int) {
        set(SpeedPriority.moved(l, i, by: d))
        let n = min(max(i + d, 0), l.count - 1) + 1
        AccessibilityNotification.Announcement(L("Now number \(n) of \(l.count)", "Jetzt Platz \(n) von \(l.count)")).post()
    }
    private func set(_ l: [String]) { Task { await watch.run(SpeedPriority.args(l)) } }
}
