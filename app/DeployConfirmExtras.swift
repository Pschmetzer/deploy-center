// Deploy Center — What the deploy question shows below its message (folded): the pull requests each project takes
// live. "Tonight at 18:00" plans the deploy with `deploys deploy-at`. The "before deploying" list: DeployChecklist.swift.

import SwiftUI

/// The next run of "tonight": today while it is still before the hour, else tomorrow (as `deploy-at` reads HH:MM).
enum DeployLater {
    static let hour = 18
    static func next(now: Date = Date(), calendar: Calendar = .current) -> (time: String, tomorrow: Bool) {
        (String(format: "%02d:00", hour), calendar.component(.hour, from: now) >= hour)
    }
}

extension Store {
    /// One `deploy-at` per project; the script pins the commit it sees now and starts nothing before the time.
    func deployLater(_ list: [Item]) { planDeploy(list, time: DeployLater.next().time) }

    /// `time`: "18:00" or "2026-12-24 18:00". `done` runs after the script has answered for every project.
    func planDeploy(_ list: [Item], time: String, done: (() -> Void)? = nil) {
        let items = list.filter(\.deployable)
        guard !observer, !items.isEmpty else { return }
        Task {
            // The sheet is closing: a typed-name question must not be lost behind it.
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard confirmLater(items) else { return }
            // A planned deploy goes live by itself later: the owner check is now.
            guard await OwnerCheck.confirmLive(items.count, critical: items.contains(where: isCritical)) else { return }
            var planned: [String] = [], failed: [String] = []
            for (n, i) in items.enumerated() {
                if items.count > 1 { show(Toast(text: L("Planning \(n + 1) of \(items.count) …", "Plane \(n + 1) von \(items.count) …"), ok: true)) }
                guard Self.safeArg(i.name) else { failed.append(Demo.mask(i.name)); continue }
                do { _ = try await Tool.run(["deploy-at", "\(i.platform.cli):\(i.name)", time, "--yes"], timeout: 120); planned.append(Demo.mask(i.name)) }
                catch { failed.append(Demo.mask(i.name) + ": " + Tool.shorten(error.localizedDescription)) }
            }
            if failed.isEmpty {
                show(Toast(text: L("Planned for \(time): \(planned.joined(separator: ", "))", "Geplant für \(time): \(planned.joined(separator: ", "))"), ok: true))
            } else {
                show(Toast(text: L("Not planned: \(failed.joined(separator: "; "))", "Nicht geplant: \(failed.joined(separator: "; "))"), ok: false))
            }
            done?()
        }
    }
}

/// `deploys autofix main status --json`: what the preview builds of main say.
struct MainWatch: Decodable {
    struct Project: Decodable { var redSince: String?; var green: String?; var since: Double? }
    let on: Bool
    let projects: [String: Project]
}

/// Under the deploy question: main of a project is red. Says since when and offers the last commit that built;
/// it never deploys by itself and "Go live" stays as it is.
struct MainRedNote: View {
    let items: [Item]
    var onLastGreen: ((Item, String) -> Void)? = nil
    @State private var watched: [String: MainWatch.Project] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items.filter { $0.platform == .vercel && watched[$0.name]?.redSince != nil }, id: \.id) { i in
                if let p = watched[i.name] { row(i, p) }
            }
        }
        .task {
            guard let w = try? await Tool.json(["autofix", "main", "status", "--json"], as: MainWatch.self, timeout: 20), w.on else { return }
            watched = w.projects
        }
    }

    @ViewBuilder private func row(_ i: Item, _ p: MainWatch.Project) -> some View {
        let when = p.since.map { uiDate(Date(timeIntervalSince1970: $0), date: .abbreviated, time: .shortened) } ?? String((p.redSince ?? "").prefix(7))
        Label(L("\(Demo.mask(i.name)): main red since \(when)", "\(Demo.mask(i.name)): main ist rot seit \(when)"), systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red).font(.callout)
        if let green = p.green, let onLastGreen {
            let short = String(green.prefix(7))
            if let live = i.lastSha, !live.isEmpty, green.hasPrefix(live) || live.hasPrefix(green) {
                Text(L("The last green commit \(short) is already live.", "Der letzte grüne Commit \(short) ist schon live."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button(L("Go live with the last green \(short) instead", "Stattdessen den letzten grünen Stand \(short) live schalten")) { onLastGreen(i, green) }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }
}

struct ConfirmExtras: View {
    let items: [Item]
    let atHead: Bool
    @State private var showPRs = false

    private var withPRs: [Item] { atHead ? items.filter { !($0.pendingList ?? []).isEmpty } : [] }
    private func title(_ s: String) -> String { Demo.on ? Demo.scrub(s, items: items) : s }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !withPRs.isEmpty {
                DisclosureGroup(L("Pull requests", "Pull Requests"), isExpanded: $showPRs) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(withPRs, id: \.id) { i in
                                Text(Demo.mask(i.name)).font(.caption.weight(.semibold))
                                ForEach(i.pendingList ?? []) { p in Text(GitHost.prLabel(i.repo, p.n) + " " + title(p.title)).font(.caption).lineLimit(1) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                }
            }
        }
        .font(.callout)
    }
}
