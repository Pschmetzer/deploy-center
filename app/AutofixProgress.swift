// Deploy Center — what an autofix hand-over has come to, in words a person can act on.
// The row chip only knew "Claude is fixing it": no time, no error, no result. These helpers read
// one fire (`deploys autofix status --json`) and say where it stands, including the endings the
// row no longer shows (live, green again), so the menu bar can report them.

import SwiftUI

extension AutofixReport.Fire {
    /// Where a hand-over stands, from the fire alone (the row's build state is not needed).
    enum Outcome: Equatable {
        case starting, rateLimited, startFailed, unsupported
        /// A session runs, no PR yet.
        case working
        /// Long after the hand-over and still no PR.
        case noPR
        /// The routine's newest sessions all ended without a PR: this one most likely does too.
        case routineBroken
        /// Claude on this Mac: still running (with its step), or ended without a PR (with why).
        case localWorking
        case localEnded
        case prOpen(Int)
        /// Closed without a merge, or skipped by the script: over to the person.
        case prClosed(Int?)
        case merged(Int?)
        case live
        /// Green again without a fix PR (another push fixed it, or the session pushed directly).
        case greenAgain
        /// The script stopped watching it (the build was not red for a moment), but it is red now.
        case endedStillRed
    }

    func outcome(now: Date = Date(), failedNow: Bool? = nil) -> Outcome {
        if redeployedSha != nil { return .live }
        if mergedSha != nil || prState == "merged" { return .merged(prNumber) }
        if prState == "open", let n = prNumber { return .prOpen(n) }
        if prState == "closed" { return .prClosed(prNumber) }
        // "done" only means the script saw the build not failed once; a red build now is not "green again".
        if done { return failedNow == true ? .endedStillRed : .greenAgain }
        switch status {
        case "pending": return .starting
        case "ratelimited": return .rateLimited
        case "failed": return .startFailed
        case "skipped": return .prClosed(nil)
        case "unsupported": return .unsupported
        default:
            if isLocal { return localEnded ? .localEnded : .localWorking }
            if routineBroken { return .routineBroken }
            return now.timeIntervalSince1970 - at > RowAutofix.quietAfter ? .noPR : .working
        }
    }

    /// "12 min", "3 h", "2 d": how long ago the build was handed over.
    func age(now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince1970 - at)
        if s < 3600 { return L("\(max(1, Int(s / 60))) min", "\(max(1, Int(s / 60))) Min") }
        if s < 48 * 3600 { return L("\(Int(s / 3600)) h", "\(Int(s / 3600)) Std") }
        return L("\(Int(s / 86400)) d", "\(Int(s / 86400)) Tg")
    }

    /// One short line: what happened and what is next.
    func progressText(now: Date = Date(), failedNow: Bool? = nil, autoMerge: Bool = false) -> String {
        let a = age(now: now)
        switch outcome(now: now, failedNow: failedNow) {
        case .starting: return L("Handing over to Claude …", "Übergabe an Claude …")
        case .rateLimited: return L("Waiting for the rate limit", "Wartet auf das Rate-Limit")
        case .startFailed: return L("Claude could not start", "Claude konnte nicht starten")
        case .unsupported: return error.map { L("Needs you · \(Self.clipped($0, 120))", "Braucht dich · \(Self.clipped($0, 120))") } ?? L("Autofix: GitHub repos only", "Autofix: nur GitHub-Repos")
        case .working: return L("Claude is working on it for \(a) · no PR yet", "Claude arbeitet seit \(a) · noch kein PR")
        case .noPR: return L("No PR after \(a) · see the session", "Nach \(a) kein PR · Sitzung ansehen")
        case .prOpen(let n): return autoMerge ? L("Fix PR #\(n) open · merged in the next run", "Fix-PR #\(n) offen · wird beim nächsten Lauf gemergt")
                                         : L("Fix PR #\(n) open · waiting for your merge", "Fix-PR #\(n) offen · wartet auf deinen Merge")
        case .localWorking:
            let s: String = {
                switch step {
                case "clone": return L("getting the code", "holt den Code")
                case "pr": return L("opening the PR", "öffnet den PR")
                case "start": return L("starting", "startet")
                default: return L("fixing and building", "behebt und baut")
                }
            }()
            return L("Claude on this Mac for \(a) · \(s)", "Claude auf dem Mac seit \(a) · \(s)")
        case .localEnded:
            return (error.map { L("Ended without a PR · \(Self.clipped($0, 90))", "Beendet ohne PR · \(Self.clipped($0, 90))") }
                    ?? L("Ended without a PR", "Beendet ohne PR"))
        case .routineBroken:
            let since = routineLastPRAt.map { uiDate(Date(timeIntervalSince1970: $0), date: .abbreviated, time: .omitted) }
            return since.map { L("Autofix has opened no PR since \($0) · check the routine", "Autofix öffnet seit \($0) keine PRs · Routine prüfen") }
                ?? L("Autofix sessions open no PRs · check the routine", "Autofix-Sitzungen öffnen keine PRs · Routine prüfen")
        case .prClosed(let n): return n.map { L("PR #\($0) closed without merge · over to you", "PR #\($0) ohne Merge geschlossen · an dich") }
                                     ?? L("Fix failed · over to you", "Fix fehlgeschlagen · an dich")
        case .merged(let n): return (n.map { L("PR #\($0) merged", "PR #\($0) gemergt") } ?? L("Fix merged", "Fix gemergt"))
                                    + L(" · deploy it", " · jetzt deployen")
        case .live: return L("Fix is live ✓", "Fix ist live ✓")
        case .greenAgain: return L("Build green again ✓ (no fix PR)", "Build wieder grün ✓ (ohne Fix-PR)")
        case .endedStillRed: return L("Ended without a PR · build still red", "Beendet ohne PR · Build weiter rot")
        }
    }

    /// One line of at most `limit` characters, cut between words and marked with "…": a reason
    /// that stops mid-word reads like the whole of it.
    static func clipped(_ s: String, _ limit: Int) -> String {
        let line = s.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard line.count > limit else { return line }
        let cut = line.prefix(limit)
        let end = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return end.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The four steps, ticked as far as they got, then the error and the commit: the tooltip and the detail view.
    func detailLines(now: Date = Date(), failedNow: Bool? = nil, autoMerge: Bool = false) -> [String] {
        let o = outcome(now: now, failedNow: failedNow)
        let hasPR: Bool, merged: Bool, live: Bool
        switch o {
        case .prOpen, .prClosed(.some): hasPR = true; merged = false; live = false
        case .merged: hasPR = true; merged = true; live = false
        case .live: hasPR = true; merged = true; live = true
        default: hasPR = false; merged = false; live = false
        }
        let started = !(o == .starting || o == .rateLimited || o == .startFailed || o == .unsupported)
        func mark(_ on: Bool) -> String { on ? "✓" : "○" }
        var lines = [
            "\(mark(started)) " + L("1. Handed to Claude \(age(now: now)) ago", "1. Vor \(age(now: now)) an Claude übergeben"),
            "\(mark(hasPR)) " + (prNumber.map { L("2. Fix PR #\($0)", "2. Fix-PR #\($0)") } ?? L("2. Fix PR (none yet)", "2. Fix-PR (noch keiner)")),
            "\(mark(merged)) " + L("3. Merged", "3. Gemergt"),
            "\(mark(live || o == .greenAgain)) " + L("4. Live / green again", "4. Live / wieder grün"),
            "→ " + progressText(now: now, failedNow: failedNow, autoMerge: autoMerge),
        ]
        if let e = error, !e.isEmpty { lines.append(L("Build log: ", "Build-Log: ") + Self.clipped(e, 600)) }
        if let s = sha, !s.isEmpty { lines.append(L("Commit: ", "Commit: ") + String(s.prefix(7))) }
        return lines
    }

    /// The page to open: the PR when there is one, else the session. None in demo mode.
    var link: URL? {
        if Demo.on { return nil }
        return (prUrl ?? session).flatMap(URL.init(string:))
    }

    /// Ended well (live, green again): shown, but not as something to do.
    func isSettled(now: Date = Date()) -> Bool {
        switch outcome(now: now) { case .live, .greenAgain: return true; default: return false }
    }
}

extension AutofixReport {
    /// The newest hand-over per project from the last `within` seconds, newest first: the menu's list.
    func recent(within: TimeInterval = 24 * 3600, now: Date = Date(), limit: Int = 8) -> [Fire] {
        var seen = Set<String>(), out: [Fire] = []
        for f in fires.sorted(by: { $0.at > $1.at }) where now.timeIntervalSince1970 - f.at <= within {
            let key = "\(f.platform ?? "")/\(f.project)"
            if seen.insert(key).inserted { out.append(f) }
            if out.count == limit { break }
        }
        return out
    }
}

/// The menu bar: every recent hand-over with where it stands, each one opens its PR or session.
struct AutofixMenuSection: View {
    @ObservedObject var store: Store
    var body: some View {
        if let r = store.autofix {
            let recent = r.recent()
            if !recent.isEmpty {
                Menu("Autofix: " + Self.headline(recent) { Self.failedNow($0, store) }) {   // "Autofix" in both languages; headline is L()
                    ForEach(recent) { f in
                        let red = Self.failedNow(f, store)
                        let line = Demo.mask(f.project) + " — " + f.progressText(failedNow: red, autoMerge: Self.autoMergeOn)
                        if let u = f.link {
                            Button(line) { SafeLink.open(u) }.help(f.detailLines(failedNow: red, autoMerge: Self.autoMergeOn).joined(separator: "\n"))
                        } else {
                            Text(line)
                        }
                    }
                    if let s = r.summary {
                        Divider()
                        Text(L("All time: \(s.handedOver) handed over · \(s.opened) PRs · \(s.merged) merged",
                               "Insgesamt: \(s.handedOver) übergeben · \(s.opened) PRs · \(s.merged) gemergt"))
                    }
                }
            }
        }
    }

    /// The setting that decides what "PR open" means next: merged by itself, or waiting for you.
    static var autoMergeOn: Bool { PRsWatch.shared.report?.settings?.autoMerge == true }

    /// Is the fire's project red right now? nil when the row is not known.
    static func failedNow(_ f: AutofixReport.Fire, _ store: Store) -> Bool? {
        store.allItems.first { $0.name == f.project && $0.platform.cli == (f.platform?.lowercased() ?? $0.platform.cli) }?.lastFailed
    }

    /// "1 working · 1 PR open · 2 done" for the menu's title.
    static func headline(_ fires: [AutofixReport.Fire], now: Date = Date(), failedNow: (AutofixReport.Fire) -> Bool? = { _ in nil }) -> String {
        var working = 0, open = 0, merged = 0, settled = 0, stuck = 0, waiting = 0
        for f in fires {
            switch f.outcome(now: now, failedNow: failedNow(f)) {
            case .starting, .working, .localWorking: working += 1
            case .rateLimited: waiting += 1
            case .prOpen: open += 1
            case .merged: merged += 1
            case .live, .greenAgain: settled += 1
            default: stuck += 1
            }
        }
        var parts: [String] = []
        if working > 0 { parts.append(L("\(working) working", "\(working) in Arbeit")) }
        if open > 0 { parts.append(L("\(open) PR open", "\(open) PR offen")) }
        if merged > 0 { parts.append(L("\(merged) to deploy", "\(merged) zu deployen")) }
        if waiting > 0 { parts.append(L("\(waiting) waiting", waiting == 1 ? "1 wartet" : "\(waiting) warten")) }
        if stuck > 0 { parts.append(L("\(stuck) need you", "\(stuck) brauchen dich")) }
        if settled > 0 { parts.append(L("\(settled) done", "\(settled) erledigt")) }
        return parts.joined(separator: " · ")
    }
}

extension Store {
    /// How the stop reaches the script; the tests put their own here, so they start no process.
    static var stopSender: ([String]) -> Void = { args in Task { _ = try? await Tool.run(args, timeout: 30) } }
    /// "Dismiss" is also the hand stop: the script hands nothing over again until the build is green.
    func stopAutofix(_ i: Item) {
        guard !observer else { return }
        Store.stopSender(["autofix", "dismiss", i.platform.cli, i.name])
    }
}
