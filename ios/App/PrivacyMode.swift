// Deploy Center for iPhone — the privacy switches as one (IDEEN-74 J770–J771, J791–J792, J796): "private mode" for a
// presentation is the sum of the switches that hide names, authors and commit texts; numbers per person only from a
// group of five; and the switches as one line of the diagnosis. Pure: ios/Tests checks it.

import Foundation

struct PrivacyMode: Equatable {
    var maskNames = false        // project names as "Project 1" (Settings, MDM)
    var hideAuthors = false      // authors as initials (Pseudonym.initials)
    var hideCommitTexts = false  // no commit message on screen or in the cache
    var maskIPs = false          // IP addresses masked in shared logs (LogMask.maskIPs)
    var noSpotlight = false      // nothing in the system search

    /// Private mode: every switch that hides something on the screen at once (the Control Center toggle, J791).
    static let presentation = PrivacyMode(maskNames: true, hideAuthors: true, hideCommitTexts: true, maskIPs: true, noSpotlight: true)

    /// The person's switches with the company's on top: a company switch can turn one on, never off.
    func merged(managed: PrivacyMode) -> PrivacyMode {
        PrivacyMode(maskNames: maskNames || managed.maskNames, hideAuthors: hideAuthors || managed.hideAuthors,
                    hideCommitTexts: hideCommitTexts || managed.hideCommitTexts, maskIPs: maskIPs || managed.maskIPs,
                    noSpotlight: noSpotlight || managed.noSpotlight)
    }
    /// With private mode on, all of them; off, the switches as they are.
    func effective(privateMode: Bool) -> PrivacyMode { privateMode ? .presentation : self }

    /// The author as shown: the name, or its initials when authors are hidden.
    func author(_ name: String) -> String { hideAuthors ? Pseudonym.initials(name) : name }
    /// "Show authors as initials" in Settings (J744).
    static let hideAuthorsKey = "hideAuthors"
    /// The author as the screen shows it now, by the setting.
    static func shownAuthor(_ name: String, defaults: UserDefaults = .standard) -> String {
        // "Hide names" hides people too.
        PrivacyMode(hideAuthors: defaults.bool(forKey: hideAuthorsKey) || NameMask.on).author(name)
    }
    /// A commit title as shown: nil while "Hide names" is on, as titles often name customers and projects.
    static func shownTitle(_ title: String?, masked: Bool = NameMask.on) -> String? { masked ? nil : title }
    /// The commit text as shown: nil when commit texts are hidden.
    func commitText(_ text: String?) -> String? { hideCommitTexts ? nil : text }

    /// One line for the diagnosis (J796): which switches are on, by name, no content.
    var diagnosisLine: String {
        let on = [("names", maskNames), ("authors", hideAuthors), ("commit texts", hideCommitTexts), ("IPs", maskIPs), ("Spotlight", noSpotlight)]
            .filter(\.1).map(\.0)
        return "Privacy: " + (on.isEmpty ? "no switch on" : "hidden " + on.joined(separator: ", "))
    }
}

/// Numbers per person only from a group of k people (k-anonymity, J770–J771; `deploys digest --by-owner --min-group`).
enum KAnon {
    static let defaultK = 5
    /// The counts per person when at least <k> people are in them, else nil (show the team's sum instead).
    static func perPerson(_ counts: [String: Int], k: Int = defaultK) -> [String: Int]? {
        counts.filter { $0.value > 0 }.count >= max(k, 1) ? counts : nil
    }
    /// The team's sum, for when the counts per person are not shown.
    static func total(_ counts: [String: Int]) -> Int { counts.values.reduce(0, +) }
}
