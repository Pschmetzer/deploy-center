// Deploy Center — what a session's folder and transcript say: branch and worktree, the context of its last request, and
// its changes as a read-only diff. Git only reads here (no optional locks, so it never gets in the session's way) and
// runs off the main thread; long lists and diffs are cut, and the sheet says so.

import SwiftUI

/// Branch, worktree and context of one session, as far as they can be read.
struct SessionFacts: Equatable {
    var branch: String?
    var worktree: String?
    var startBranch: String?
    var contextTokens: Int?
}

struct SessionChange: Identifiable, Equatable {
    let path: String
    /// nil: a binary file, or a new one git does not track yet.
    let added: Int?
    let removed: Int?
    let untracked: Bool
    var id: String { path }
}

struct SessionChanges: Equatable {
    let top: String
    /// The commit compared with, and the branch it was taken from; nil: only what is not committed.
    let base: String
    let baseName: String?
    let files: [SessionChange]
    /// Files left out of `files`.
    let more: Int
}

struct SessionDiff: Equatable {
    let lines: [String]
    let cut: Bool
}

enum SessionGit {
    static let maxFiles = 500, maxLines = 2000, maxLineLength = 500
    private static let headBytes = 256 * 1024, tailBytes = 1024 * 1024

    // MARK: reading what git and the transcript printed

    /// The answer of `rev-parse --show-toplevel --git-dir --git-common-dir --abbrev-ref HEAD`; a linked worktree has its
    /// own git dir beside the common one.
    static func parseHead(_ out: String) -> (top: String, worktree: String?, branch: String)? {
        let l = out.split(separator: "\n").map(String.init)
        guard l.count == 4 else { return nil }
        return (l[0], l[1] == l[2] ? nil : URL(fileURLWithPath: l[0]).lastPathComponent, l[3])
    }

    private static func objects(_ data: Data, containing words: [String]) -> [[String: Any]] {
        String(decoding: data, as: UTF8.self).split(separator: "\n")
            .filter { line in words.contains { line.contains($0) } }
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    /// The branch the transcript began on.
    static func startBranch(head: Data) -> String? {
        objects(head, containing: ["\"gitBranch\""])
            .first { $0["isSidechain"] as? Bool != true && ($0["gitBranch"] as? String)?.isEmpty == false }?["gitBranch"] as? String
    }

    /// Input plus both cache figures of the last answer in the main conversation: what that request held. nil right after
    /// a compaction (the old figure no longer holds). The window's size is not in the transcript, so there is no percent.
    static func contextTokens(tail: Data) -> Int? {
        for o in objects(tail, containing: ["\"usage\"", "compact_boundary"]).reversed() {
            if o["subtype"] as? String == "compact_boundary" { return nil }
            guard o["type"] as? String == "assistant", o["isSidechain"] as? Bool != true,
                  let u = (o["message"] as? [String: Any])?["usage"] as? [String: Any] else { continue }
            let n = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].reduce(0) { $0 + (u[$1] as? Int ?? 0) }
            if n > 0 { return n }
        }
        return nil
    }

    static func contextText(_ n: Int) -> String {
        let t = n < 1000 ? "\(n)" : "\(n / 1000)k"
        return L("context \(t) tokens", "Kontext \(t) Token")
    }

    static func branchText(_ branch: String) -> String { branch == "HEAD" ? L("detached HEAD", "losgelöster HEAD") : branch }

    /// "was main" when the session is no longer on the branch it began on.
    static func changedText(_ f: SessionFacts, demo: Bool) -> String? {
        guard let now = f.branch, let was = f.startBranch, now != was else { return nil }
        let name = demo ? Demo.mask(was) : branchText(was)
        return L("branch changed, was \(name)", "Branch gewechselt, war \(name)")
    }

    /// `diff --numstat -z --no-renames`, then the new files of `ls-files -z`; a nested repository ("dir/") is left out.
    static func parseChanges(numstat: Data, untracked: Data) -> (files: [SessionChange], more: Int) {
        func parts(_ d: Data) -> [String] { d.split(separator: 0).map { String(decoding: $0, as: UTF8.self) } }
        var all: [SessionChange] = parts(numstat).compactMap { rec in
            let f = rec.split(separator: "\t", maxSplits: 2).map(String.init)
            return f.count == 3 ? SessionChange(path: f[2], added: Int(f[0]), removed: Int(f[1]), untracked: false) : nil
        }
        all += parts(untracked).filter { !$0.hasSuffix("/") }.map { SessionChange(path: $0, added: nil, removed: nil, untracked: true) }
        return (Array(all.prefix(maxFiles)), max(0, all.count - maxFiles))
    }

    /// The diff as shown: secrets masked, at most `maxLines` lines of `maxLineLength` characters.
    static func clip(_ data: Data, capped: Bool = false) -> SessionDiff {
        let room = maxLines * maxLineLength
        var cut = capped || data.count > room
        var lines = LogTools.maskSecrets(String(decoding: data.prefix(room), as: UTF8.self))
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        if lines.count > maxLines { lines = Array(lines.prefix(maxLines)); cut = true }
        lines = lines.map { l in
            if l.count <= maxLineLength { return l }
            cut = true
            return String(l.prefix(maxLineLength)) + " …"
        }
        return SessionDiff(lines: lines, cut: cut)
    }

    // MARK: running git and reading the file, off the main thread

    private static func git(_ dir: String, _ args: [String]) async -> (status: Int32?, out: Data) {
        await Tool.exec("/usr/bin/env", ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotepath=off", "-C", dir] + args)
    }

    private static func line(_ r: (status: Int32?, out: Data)) -> String? {
        let s = String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return r.status == 0 && !s.isEmpty ? s : nil
    }

    private static func read(_ path: String, bytes: Int, fromEnd: Bool) -> Data {
        guard let h = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? h.close() }
        if fromEnd, let size = try? h.seekToEnd() { try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0) }
        return (try? h.read(upToCount: bytes)) ?? Data()
    }

    static func facts(cwd: String, transcript: String?, knownStart: String?) async -> SessionFacts {
        var f = SessionFacts()
        let r = await git(cwd, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir", "--abbrev-ref", "HEAD"])
        if r.status == 0, let h = parseHead(String(decoding: r.out, as: UTF8.self)) { f.branch = h.branch; f.worktree = h.worktree }
        f.startBranch = knownStart
        if let t = transcript, !t.isEmpty {
            if f.startBranch == nil { f.startBranch = startBranch(head: read(t, bytes: headBytes, fromEnd: false)) }
            f.contextTokens = contextTokens(tail: read(t, bytes: tailBytes, fromEnd: true))
        }
        f.startBranch = f.startBranch ?? f.branch
        return f
    }

    /// Everything since the session's branch left the default branch (commits and uncommitted work); without a remote
    /// default branch only what is not committed. nil: no repository, or none with a commit.
    static func changes(cwd: String) async -> SessionChanges? {
        guard let top = line(await git(cwd, ["rev-parse", "--show-toplevel"])) else { return nil }
        var name = line(await git(top, ["symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD"]))
        var base: String?
        if let n = name { base = line(await git(top, ["merge-base", "HEAD", n])) }
        if base == nil { name = nil; base = line(await git(top, ["rev-parse", "-q", "--verify", "HEAD"])) }
        guard let base else { return nil }
        let tracked = await git(top, ["diff", "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", base, "--"])
        let new = await git(top, ["ls-files", "--others", "--exclude-standard", "-z"])
        guard tracked.status == 0, new.status == 0 else { return nil }
        let p = parseChanges(numstat: tracked.out, untracked: new.out)
        return SessionChanges(top: top, base: base, baseName: name, files: p.files, more: p.more)
    }

    static func diff(_ c: SessionChanges, _ file: SessionChange) async -> SessionDiff? {
        let opts = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames"]
        // `--no-index` answers 1 when the files differ.
        let r = await git(c.top, file.untracked ? opts + ["--no-index", "--", "/dev/null", file.path]
                                                : opts + [c.base, "--", ":(literal)" + file.path])
        let capped = r.out.count >= Tool.maxOutput
        guard capped || r.status == 0 || (file.untracked && r.status == 1) else { return nil }
        return clip(r.out, capped: capped)
    }
}

/// A session's changed files and the diff of the chosen one. Only shown.
struct SessionChangesView: View {
    let folder: String
    let cwd: String
    @Environment(\.dismiss) private var dismiss
    @State private var loaded = false
    @State private var changes: SessionChanges?
    @State private var selected: String?
    @State private var diff: SessionDiff?
    @State private var diffFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Changes of \(folder)", "Änderungen von \(folder)")).font(.headline)
            if let c = changes {
                Text(c.baseName.map { L("Since \($0), with what is not committed", "Seit \($0), mit dem noch nicht Committeten") }
                     ?? L("Not committed", "Noch nicht committet"))
                    .font(.caption).foregroundStyle(.secondary)
                if c.files.isEmpty {
                    Text(L("No changes.", "Keine Änderungen.")).foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        List(c.files, selection: $selected) { f in
                            HStack {
                                Text(f.path).lineLimit(1).truncationMode(.head).help(f.path)
                                Spacer(minLength: 6)
                                if let a = f.added, let r = f.removed {
                                    Text("+\(a)").foregroundStyle(.green)
                                    Text("−\(r)").foregroundStyle(.red)
                                } else {
                                    Text(f.untracked ? L("new", "neu") : L("binary", "binär")).foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption.monospacedDigit())
                        }
                        .frame(width: 280)
                        diffPane
                    }
                    if c.more > 0 {
                        Text(L("\(c.more) more files are not listed.", "\(c.more) weitere Dateien fehlen in der Liste.")).font(.caption).foregroundStyle(.orange)
                    }
                }
            } else if loaded {
                Text(L("Git cannot read changes here (no repository or no commit yet).", "Git kann hier keine Änderungen lesen (kein Repository oder noch kein Commit)."))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16).frame(width: 900, height: 560)
        .task {
            changes = await SessionGit.changes(cwd: cwd)
            selected = changes?.files.first?.path
            loaded = true
        }
        .task(id: selected) {
            diff = nil; diffFailed = false
            guard let c = changes, let f = c.files.first(where: { $0.path == selected }) else { return }
            let d = await SessionGit.diff(c, f)
            // Another file was chosen meanwhile.
            guard !Task.isCancelled else { return }
            diff = d; diffFailed = d == nil
        }
    }

    @ViewBuilder private var diffPane: some View {
        VStack(alignment: .leading, spacing: 4) {
            if diff?.cut == true {
                Label(L("Cut: only the beginning of this diff is shown.", "Gekürzt: nur der Anfang dieses Diffs wird gezeigt."), systemImage: "scissors")
                    .font(.caption).foregroundStyle(.orange)
            }
            if diffFailed {
                Text(L("This diff could not be read.", "Dieser Diff war nicht lesbar.")).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array((diff?.lines ?? []).enumerated()), id: \.offset) { _, l in
                        Text(l.isEmpty ? " " : l).font(.system(.caption, design: .monospaced)).foregroundStyle(color(l))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func color(_ l: String) -> Color {
        if l.hasPrefix("+++") || l.hasPrefix("---") { return .secondary }
        return l.hasPrefix("+") ? .green : l.hasPrefix("-") ? .red : l.hasPrefix("@@") ? .blue : .primary
    }
}
