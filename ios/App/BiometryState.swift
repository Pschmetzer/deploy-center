// Deploy Center for iPhone — A new face or finger in Face ID / Touch ID: LAContext.evaluatedPolicyDomainState changes when
// the enrolled biometrics change. The app keeps only a SHA-256 of it (not the state) and, when it differs, stops the
// next deploy once and says so: the owner learns that someone added a face, and the action needs a second, deliberate
// try. Pure logic; PhoneStore.authenticate hands in the state.

import Foundation

enum BiometryState {
    static let key = "biometryStateHash"

    enum Verdict: Equatable {
        /// No hash kept yet: keep this one.
        case first
        case same
        /// Enrolled faces or fingers changed: the action stops once; the new hash is kept.
        case changed
        /// No biometrics now (turned off or none enrolled): the passcode decides, nothing to compare.
        case unavailable
    }

    static func fingerprint(_ state: Data?) -> String? {
        guard let state, !state.isEmpty else { return nil }
        return SHA256.hex(state)
    }

    static func compare(stored: String?, current: String?) -> Verdict {
        guard let current else { return .unavailable }
        guard let stored else { return .first }
        return stored == current ? .same : .changed
    }

    static func text(_ v: Verdict) -> String? {
        guard v == .changed else { return nil }
        return L("Face ID or Touch ID changed on this iPhone since the last confirmation. Nothing was started. If you added the face or finger yourself, try again.",
                 "Face ID oder Touch ID wurde auf diesem iPhone seit der letzten Bestätigung geändert. Es wurde nichts gestartet. Hast du das Gesicht oder den Finger selbst hinzugefügt, versuch es noch einmal.")
    }
}
