// Deploy Center for iPhone — Signs of a jailbroken device: files that only exist after a jailbreak, and whether the app
// can write outside its sandbox. Only a warning (or, with the MDM's jailbreakPolicy "block", a block through PolicyCheck
// DC-P005): a determined attacker hides these signs, so this is not protection, it only makes a risky phone visible.
// The probe takes its file checks as closures, so ios/Tests runs it with made-up answers on any machine.

import Foundation

enum DeviceIntegrity {
    enum Level: String, Equatable { case none, suspect }

    struct Finding: Equatable {
        /// "path" (a jailbreak file exists), "write" (a write outside the sandbox worked), "scheme" (a store app's URL scheme).
        var kind: String
        var detail: String
    }

    /// Files a stock iPhone does not have.
    static let paths = [
        "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app", "/var/jb", "/var/binpack",
        "/private/var/lib/apt", "/etc/apt", "/usr/libexec/cydia", "/usr/sbin/sshd", "/bin/bash",
        "/Library/MobileSubstrate/MobileSubstrate.dylib", "/usr/lib/TweakInject",
    ]
    /// Where a sandboxed app may never write.
    static let writeProbe = "/private/deploycenter-integrity-probe.txt"

    /// The findings. <simulator>: the Simulator runs on a Mac with /bin/bash and more, so nothing counts there.
    static func probe(exists: (String) -> Bool, canWriteOutsideSandbox: () -> Bool, simulator: Bool) -> [Finding] {
        guard !simulator else { return [] }
        var f = paths.filter(exists).map { Finding(kind: "path", detail: $0) }
        if canWriteOutsideSandbox() { f.append(Finding(kind: "write", detail: writeProbe)) }
        return f
    }

    /// The probe on this device: the file checks of FileManager, and a write that a sandbox refuses (removed at once).
    static func probeHere() -> [Finding] {
        #if targetEnvironment(simulator)
        let sim = true
        #else
        let sim = false
        #endif
        return probe(exists: { FileManager.default.fileExists(atPath: $0) }, canWriteOutsideSandbox: {
            do {
                try "x".write(toFile: writeProbe, atomically: false, encoding: .utf8)
                try? FileManager.default.removeItem(atPath: writeProbe)
                return true
            } catch { return false }
        }, simulator: sim)
    }

    /// One finding is enough for "suspect": a jailbreak rarely leaves only one trace, and a false alarm only warns.
    static func level(_ findings: [Finding]) -> Level { findings.isEmpty ? .none : .suspect }

    /// For the security check and the diagnostics: what was found, without paths of the person's own files.
    static func summary(_ findings: [Finding]) -> String {
        guard !findings.isEmpty else { return L("No signs of a jailbreak.", "Keine Anzeichen eines Jailbreaks.") }
        let files = findings.filter { $0.kind == "path" }.count
        let write = findings.contains { $0.kind == "write" }
        return L("Signs of a jailbreak: \(files) file(s) of jailbreak tools" + (write ? ", the app could write outside its sandbox." : "."),
                 "Anzeichen eines Jailbreaks: \(files) Datei(en) von Jailbreak-Werkzeugen" + (write ? ", die App konnte außerhalb ihrer Sandbox schreiben." : "."))
    }
}
