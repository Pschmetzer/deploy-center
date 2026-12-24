// Deploy Center — The iPhone simulator watch in Settings: does Xcode fit an installed iOS runtime, does the fixed device exist.
// The facts come from `deploys sim status --json` (lib/x-sim.sh). "Download the simulator" asks first (several GB);
// "Test iOS" runs the iOS checks on the fixed device and only when the Mac is green. Nothing here deploys a project.

import SwiftUI

struct SimStatus: Decodable, Equatable {
    struct Device: Decodable, Equatable { let udid: String; let state: String }
    let xcode: String
    let sdk: String
    let newestRuntime: String?
    let iphone: Device?
    let problem: String
    let ok: Bool
}

@MainActor
final class SimGuard: ObservableObject {
    static let shared = SimGuard()
    @Published var status: SimStatus?
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false
    /// Only a Mac with Xcode answers; without it the section stays hidden.
    @Published var hasXcode = true

    func refresh() async {
        do {
            let data = try await Tool.run(["sim", "status", "--json"], timeout: 60)
            status = try? JSONDecoder().decode(SimStatus.self, from: data)
            hasXcode = status != nil
        } catch { hasXcode = false }
    }

    func run(_ args: [String], timeout: Double) async {
        busy = true; defer { busy = false }
        do {
            let out = String(data: try await Tool.run(args, timeout: timeout), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            message = LogTools.maskSecrets(String(out.suffix(600))); failed = false
        } catch { message = LogTools.maskSecrets(error.localizedDescription); failed = true }
        await refresh()
    }

    /// One line for the state, in both languages.
    static func line(_ s: SimStatus) -> String {
        switch s.problem {
        case "none": return L("The simulator fits Xcode \(s.xcode).", "Der Simulator passt zu Xcode \(s.xcode).")
        case "no-runtime": return L("No iOS runtime fits Xcode \(s.xcode).", "Keine iOS-Runtime passt zu Xcode \(s.xcode).")
        case "runtime-old": return L("The newest iOS runtime (\(s.newestRuntime ?? "?")) is older than the SDK of Xcode \(s.xcode).",
                                     "Die neueste iOS-Runtime (\(s.newestRuntime ?? "?")) ist älter als das SDK von Xcode \(s.xcode).")
        case "device-old": return L("The fixed iPhone sits on an older runtime.", "Das feste iPhone liegt auf einer älteren Runtime.")
        default: return L("The fixed iPhone simulator does not exist yet.", "Der feste iPhone-Simulator existiert noch nicht.")
        }
    }
}

struct SimGuardSettings: View {
    @ObservedObject var g = SimGuard.shared
    @State private var askDownload = false

    var body: some View {
        Group {
            if g.hasXcode {
                // One row that is there before the answer: a task on an empty Group never runs, and this one asks.
                HStack(spacing: 8) {
                    if let s = g.status {
                        Circle().fill(s.ok ? Color.green : Color.orange).frame(width: 9, height: 9).accessibilityHidden(true)
                        Text(SimGuard.line(s)).font(.callout)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L("Checking the iOS simulator …", "iOS-Simulator wird geprüft …")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .task { await g.refresh() }
                .confirmationDialog(L("Download an iOS runtime?", "iOS-Runtime laden?"), isPresented: $askDownload) {
                    Button(L("Download (several GB)", "Laden (mehrere GB)")) { Task { await g.run(["sim", "ensure", "--yes"], timeout: 7200) } }
                    Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                } message: {
                    Text(L("Xcode downloads the runtime that fits (several GB) and the fixed iPhone simulator is created on it.",
                           "Xcode lädt die passende Runtime (mehrere GB), danach wird darauf der feste iPhone-Simulator angelegt."))
                }
                if let s = g.status {
                    HStack {
                        if !s.ok {
                            Button(L("Download the simulator …", "Simulator nachladen …")) { askDownload = true }.disabled(g.busy)
                        }
                        Button(L("Test iOS", "iOS testen")) { Task { await g.run(["sim", "test"], timeout: 1800) } }.disabled(g.busy || !s.ok)
                        if g.busy { ProgressView().controlSize(.small) }
                    }
                    if let m = g.message, !m.isEmpty {
                        if g.failed { ErrorText(m) } else { Text(m).font(.caption).foregroundStyle(.secondary).lineLimit(8) }
                    }
                }
            }
        }
    }
}
