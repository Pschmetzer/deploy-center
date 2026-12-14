// Deploy Center — keeps this Mac awake and unlocked for as long as the app runs.

import SwiftUI
import IOKit.pwr_mgt
import ServiceManagement

/// Two power assertions (no idle sleep, no display sleep) and a "somebody is here" every 30 seconds,
/// so neither the screen saver nor the lock that follows a dark screen starts. A lock by hand
/// (⌃⌘Q) stays a lock. Closing the lid is beyond any app: that needs `pmset disablesleep`, which
/// macOS only lets an administrator set.
@MainActor final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()
    private static let key = "keepAwake"
    private static let loginKey = "keepAwakeAskedForLogin"

    @Published var on = UserDefaults.standard.bool(forKey: KeepAwake.key) {
        didSet {
            UserDefaults.standard.set(on, forKey: Self.key)
            apply()
        }
    }
    /// What `pmset` says, not what was last clicked: the setting outlives the app.
    @Published private(set) var lidSleepOff = false
    @Published private(set) var error: String?

    private var held: [IOPMAssertionID] = []
    private var userActivity = IOPMAssertionID(0)
    private var tick: Timer?

    func start() {
        apply()
        readLid()
    }

    private func apply() {
        held.forEach { IOPMAssertionRelease($0) }
        held = []
        tick?.invalidate()
        tick = nil
        error = nil
        guard on else { return }
        for type in [kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionTypePreventUserIdleDisplaySleep] {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Deploy Center keeps this Mac awake" as CFString, &id)
            if result == kIOReturnSuccess { held.append(id) }
            else { error = L("macOS refused to keep the Mac awake.", "macOS hat das Wachhalten abgelehnt.") }
        }
        declareActivity()
        tick = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in KeepAwake.shared.declareActivity() }
        }
        // Once only: after that the switch "Open at login" is the user's.
        if !UserDefaults.standard.bool(forKey: Self.loginKey) {
            UserDefaults.standard.set(true, forKey: Self.loginKey)
            if SMAppService.mainApp.status == .notRegistered { try? SMAppService.mainApp.register() }
        }
    }

    private func declareActivity() {
        // A locked screen is left to go dark.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true else { return }
        IOPMAssertionDeclareUserActivity("Deploy Center keeps this Mac awake" as CFString, kIOPMUserActiveLocal, &userActivity)
    }

    // MARK: Lid closed

    private func readLid() {
        Task.detached {
            let off = Self.run("/usr/bin/pmset", ["-g"]).out
                .split(separator: "\n")
                .contains { $0.split(whereSeparator: \.isWhitespace) == ["SleepDisabled", "1"] }
            await MainActor.run { KeepAwake.shared.lidSleepOff = off }
        }
    }

    /// macOS shows its own password window; the app never sees the password.
    func setLidSleepOff(_ off: Bool) {
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(off ? 1 : 0)\" with administrator privileges"
        Task.detached {
            let r = Self.run("/usr/bin/osascript", ["-e", script])
            await MainActor.run {
                // -128: the password window was closed, which is not an error.
                KeepAwake.shared.error = r.ok || r.err.contains("-128") ? nil : r.err
                KeepAwake.shared.readLid()
            }
        }
    }

    private nonisolated static func run(_ path: String, _ args: [String]) -> (ok: Bool, out: String, err: String) {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return (false, "", error.localizedDescription) }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }
}

/// The two switches, the same in Settings → General and in the menu bar.
struct KeepAwakeToggles: View {
    @ObservedObject private var awake = KeepAwake.shared

    var body: some View {
        Toggle(L("Keep this Mac awake and unlocked", "Mac wach und entsperrt halten"), isOn: $awake.on)
            .help(L("No sleep, no screen saver, no automatic lock while Deploy Center runs. Anyone at this Mac can use it. Also turns on “Open at login” once.",
                    "Kein Ruhezustand, kein Bildschirmschoner, keine automatische Sperre, solange Deploy Center läuft. Jeder am Mac kann ihn benutzen. Schaltet einmalig „Beim Anmelden öffnen“ ein."))
        Toggle(L("Stay awake with the lid closed (asks for your password)", "Auch zugeklappt wach bleiben (fragt nach dem Passwort)"),
               isOn: Binding(get: { awake.lidSleepOff }, set: { awake.setLidSleepOff($0) }))
            .help(L("Turns sleep off for the whole Mac until you switch this off again, even after quitting the app. A closed MacBook gets warm: not in a bag.",
                    "Schaltet den Ruhezustand des ganzen Macs ab, bis du es wieder ausschaltest, auch nach Beenden der App. Ein zugeklapptes MacBook wird warm: nicht in die Tasche."))
        if let error = awake.error { Text(error).font(.caption).foregroundStyle(.red) }
    }
}
