// Deploy Center — the speed mode (`deploys speed`, lib/x-speed.sh): parallel PR merges in rounds without a pause, then
// deploy and autofix. Off by default. The main window's header has its switch with the throughput (merges per minute,
// deploys, load) and why it is on; Settings > Deploy & guard has its options. The app only calls the script.

import SwiftUI
import AppKit

/// `deploys speed status --json`. Every field is optional, so an older or newer script still decodes.
struct SpeedStatus: Decodable, Equatable {
    struct Auto: Decodable, Equatable { let enabled: Bool?; let threshold: Int? }
    struct Load: Decodable, Equatable { let avg: Double?; let cpus: Int?; let percent: Int? }
    struct Round: Decodable, Equatable { let at: Double?; let seconds: Int?; let merged: Int?; let resolved: Int?; let failed: Int? }
    let on: Bool?
    let auto: Auto?
    let deploy: Bool?
    let autofix: Bool?
    let workers: Int?
    let active: Bool?
    let reason: String?
    let backlog: Int?
    let brake: String?
    let load: Load?
    let mergesPerMinute: Double?
    let mergedLastHour: Int?
    let deploysLastHour: Int?
    let deploying: Bool?
    let lastRound: Round?
}

/// Pure: the short line next to the switch, e.g. "1.4 merges/min · 3 deploys/h · load 62 %".
enum SpeedText {
    static func line(_ s: SpeedStatus) -> String {
        var parts: [String] = []
        let m = s.mergesPerMinute ?? 0
        parts.append(L("\(String(format: "%.1f", m)) merges/min", "\(String(format: "%.1f", m)) Merges/Min."))
        if s.deploying == true { parts.append(L("deploying", "deployt")) }
        else { parts.append(L("\(s.deploysLastHour ?? 0) deploys/h", "\(s.deploysLastHour ?? 0) Deploys/Std.")) }
        if let p = s.load?.percent { parts.append(L("load \(p) %", "Last \(p) %")) }
        return parts.joined(separator: " · ")
    }

    /// Why it is on (or waits), for the tooltip.
    static func why(_ s: SpeedStatus) -> String {
        var out = s.reason ?? ""
        if let b = s.backlog { out += L("\n\(b) pull requests to work on", "\n\(b) Pull Requests zu bearbeiten") }
        if let b = s.brake { out += L("\nWaiting: \(b)", "\nWartet: \(b)") }
        return out
    }
}

@MainActor final class SpeedWatch: ObservableObject {
    static let shared = SpeedWatch()
    @Published private(set) var status: SpeedStatus?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var timer: Timer?
    private var inFlight = false

    /// Every 30 seconds while the app runs; the script answers from two small files, no network.
    func start() {
        guard timer == nil else { return }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in
                guard !PollPace.screensAsleep else { return }
                await SpeedWatch.shared.refresh()
            }
        }
    }

    func refresh() async {
        guard !inFlight else { return }
        inFlight = true; defer { inFlight = false }
        if let s = try? await Tool.json(["speed", "status", "--json"], as: SpeedStatus.self, timeout: 20) { status = s }
    }

    /// Turning it (or its auto mode) on deploys and merges without asking from then on: the owner check and a question.
    private func confirmed(_ args: [String]) async -> Bool {
        let on = args == ["on"] || (args.first == "auto" && args.count >= 2 && args[1] == "on" && status?.auto?.enabled != true)
        guard on else { return true }
        guard await OwnerCheck.confirm(L("switch on the speed mode", "den Speed-Modus einschalten")) else { return false }
        let a = NSAlert()
        a.messageText = args == ["on"] ? L("Switch on the speed mode?", "Speed-Modus einschalten?")
                                       : L("Switch the speed mode on by itself at a backlog?", "Speed-Modus bei Rückstau selbst einschalten?")
        a.informativeText = L("Pull requests are merged in parallel rounds without a pause, as deploys prs allows (autoMerge, autoResolve), with no caps. ",
                              "Pull Requests werden in parallelen Runden ohne Pause gemergt, so weit deploys prs es erlaubt (autoMerge, autoResolve), ohne Grenzen. ")
            + ((status?.deploy ?? true) ? L("After each round everything changed is deployed to production. ", "Nach jeder Runde wird alles Geänderte in Produktion deployt. ") : "")
            + ((status?.autofix ?? true) ? L("Failed builds go to autofix without caps.", "Kaputte Builds gehen ohne Grenzen an Autofix.") : "")
        a.addButton(withTitle: L("Switch on", "Einschalten")); a.addButton(withTitle: L("Cancel", "Abbrechen"))
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    func run(_ args: [String]) async {
        guard await confirmed(args) else { return }
        busy = true; defer { busy = false }
        do {
            let out = try await Tool.run(["speed"] + args, timeout: 60)
            message = String(decoding: out, as: UTF8.self).split(separator: "\n").first.map(String.init)
        } catch { message = (error as? ToolError)?.message ?? error.localizedDescription }
        await refresh()
    }
}

/// The switch in the main window's header: a bolt, orange while active, with the throughput next to it.
struct SpeedBadge: View {
    @ObservedObject var watch = SpeedWatch.shared

    var body: some View {
        let s = watch.status
        let active = s?.active == true
        Button {
            Task { await watch.run([s?.on == true ? "off" : "on"]) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: active ? "bolt.fill" : "bolt").accessibilityHidden(true)
                Text(L("Speed", "Speed")).font(.caption.weight(.semibold))
                if active, let s { Text(SpeedText.line(s)).font(.caption.monospacedDigit()) }
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(active ? Color.white : Color.secondary)
            .background(Capsule().fill(active ? Color.orange : Color.clear))
            .overlay(Capsule().stroke(active ? Color.clear : Color.secondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .disabled(watch.busy)
        .help(active ? SpeedText.why(s ?? SpeedStatus.off) + L("\nClick: speed mode off", "\nKlick: Speed-Modus aus")
                     : L("Speed mode is off. Click: merge in parallel without a pause, then deploy (asks first).",
                         "Speed-Modus ist aus. Klick: parallel ohne Pause mergen, dann deployen (fragt vorher)."))
        .accessibilityLabel(L("Speed mode", "Speed-Modus"))
        .accessibilityValue(active ? (s.map(SpeedText.line) ?? "") : L("off", "aus"))
        .task { watch.start() }
    }
}

extension SpeedStatus {
    static let off = SpeedStatus(on: false, auto: nil, deploy: nil, autofix: nil, workers: nil, active: false, reason: nil, backlog: nil,
                                 brake: nil, load: nil, mergesPerMinute: nil, mergedLastHour: nil, deploysLastHour: nil, deploying: nil, lastRound: nil)
}

struct SpeedMenuSection: View {
    @ObservedObject var watch = SpeedWatch.shared
    var body: some View {
        if let s = watch.status, s.active == true {
            Text(L("Speed mode: ", "Speed-Modus: ") + SpeedText.line(s))
            Button(L("Speed mode off", "Speed-Modus aus")) { Task { await watch.run(["off"]) } }.disabled(watch.busy || s.on != true)
        }
    }
}

struct SpeedSettings: View {
    @ObservedObject var watch = SpeedWatch.shared

    var body: some View {
        let s = watch.status
        Section {
            Text(L("Off by default. For a backlog of pull requests: merged in parallel rounds without a pause (one worker per CPU core, a lock per repo), then everything changed goes live and failed builds go to autofix. It waits while memory or swap is tight or the load is above 90 %.",
                   "Standardmäßig aus. Für einen Rückstau an Pull Requests: in parallelen Runden ohne Pause gemergt (ein Worker pro CPU-Kern, eine Sperre pro Repo), danach geht alles Geänderte live und kaputte Builds gehen an Autofix. Er wartet, solange RAM oder Swap knapp sind oder die Last über 90 % liegt."))
                .font(.caption).foregroundStyle(.secondary)
            Toggle(L("Speed mode", "Speed-Modus"), isOn: Binding(get: { s?.on ?? false }, set: { on in Task { await watch.run([on ? "on" : "off"]) } }))
            Toggle(L("Switch on by itself at a backlog", "Bei Rückstau selbst einschalten"), isOn: Binding(
                get: { s?.auto?.enabled ?? false },
                set: { on in Task { await watch.run(on ? ["auto", "on"] : ["auto", "off"]) } }))
                .help(L("On at that many pull requests to merge or bring up to date, off again below half of it.",
                        "Ein ab so vielen Pull Requests zum Mergen oder Aktualisieren, wieder aus unter der Hälfte."))
            CapRow(title: L("Backlog threshold (pull requests)", "Rückstau-Schwelle (Pull Requests)"), value: s?.auto?.threshold, busy: watch.busy) { n in
                Task { await watch.run(["set", "threshold", String(max(n, 1))]) }
            }
            Toggle(L("Deploy after each round", "Nach jeder Runde deployen"), isOn: Binding(
                get: { s?.deploy ?? true }, set: { on in Task { await watch.run(["set", "deploy", on ? "on" : "off"]) } }))
                .help(L("deploy-changed --yes --skip-failed after a round that merged something.",
                        "deploy-changed --yes --skip-failed nach einer Runde, die etwas gemergt hat."))
            Toggle(L("Autofix without caps after each round", "Autofix ohne Grenzen nach jeder Runde"), isOn: Binding(
                get: { s?.autofix ?? true }, set: { on in Task { await watch.run(["set", "autofix", on ? "on" : "off"]) } }))
            CapRow(title: L("Workers (0 = one per CPU core)", "Worker (0 = einer pro CPU-Kern)"), value: s?.workers, busy: watch.busy) { n in
                Task { await watch.run(["set", "workers", String(n)]) }
            }
            if let s, s.active == true {
                Text(SpeedText.why(s)).font(.caption).foregroundStyle(.secondary)
                Text(SpeedText.line(s)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let m = watch.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text(L("Speed mode", "Speed-Modus"))
        }
        .disabled(watch.busy)
        .task { watch.start(); await watch.refresh() }
    }
}
