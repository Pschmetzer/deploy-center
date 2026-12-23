// Deploy Center for iPhone — What the page "Policy" shows (PolicyViews.swift): the rules in force for a project with
// where each comes from, and the answer to "what if I deploy it now?". Both use the same gate as a real deploy
// (DeployGate.swift); nothing here starts, asks or records anything. Pure logic: ios/Tests/policy-tests.swift checks it.

import Foundation

enum PolicyPreview {
    struct InForce: Equatable {
        /// One rule per line, each with its source in front ("· [MDM] …"), then the order of the checks.
        var lines: [String]
        /// Where this iPhone is stricter than deploy-center.json.
        var drift: [String]
        /// What is missing or wrong about the team file; nil: it was read without problems.
        var note: String?
    }

    /// <shown> is the name on screen (it may be a stand-in): the real one only matches the rules and is never put out.
    static func inForce(_ i: DeployGate.Input, shown: String) -> InForce {
        let read = DeployGate.rules(i)
        var rules = read.rules
        var note: String?
        switch i.team {
        case .found:
            let problems = (read.rules?.problems ?? []) + read.extras.problems
            if !problems.isEmpty {
                note = L("deploy-center.json has errors, so production deploys are refused: ", "deploy-center.json hat Fehler, deshalb werden Produktions-Deploys abgelehnt: ")
                    + problems.prefix(3).joined(separator: "; ")
            }
        case .none:
            // No file is no team rules; the gate's empty rules must not read as "approvals: 0" from a file.
            rules = nil
            note = L("There is no deploy-center.json; only your organization's rules count.", "Es gibt keine deploy-center.json; nur die Regeln deiner Organisation gelten.")
        case .unreadable(let why):
            note = L("deploy-center.json could not be read (\(why)), so the team's rules are missing here.",
                     "deploy-center.json ließ sich nicht lesen (\(why)), die Teamregeln fehlen hier deshalb.")
        }
        // The first line of describe is its title, which names the project; the page has its own.
        let all = Policy.describe(managed: i.managed, rules: rules, extras: read.extras, project: i.project).components(separatedBy: "\n")
        let drift = Policy.drift(managed: i.managed, rules: rules, extras: read.extras, project: i.project)
        return InForce(lines: all.dropFirst().map { masked($0, i.project, shown) },
                       drift: drift.map { masked($0, i.project, shown) },
                       note: note.map { masked($0, i.project, shown) })
    }

    struct Simulation: Equatable {
        var wouldDeploy: Bool { reasons.isEmpty }
        /// Why not, one line each.
        var reasons: [String]
        var need: Int
        var have: Int
    }

    /// <blockers>: what stops a deploy before the gate is asked (role, MDM violation, offline, a running build).
    static func simulation(blockers: [String], gate: DeployGate.Outcome, project: String, shown: String) -> Simulation {
        var seen = Set<String>()
        let reasons = (blockers + gate.lines).map { masked($0, project, shown) }.filter { seen.insert($0).inserted }
        return Simulation(reasons: reasons, need: gate.need, have: gate.have.count)
    }

    /// The text for the IT: the title, the note, the rules and the differences. No logins, no keys.
    static func shareText(_ f: InForce, shown: String) -> String {
        ([L("Policy for \(shown)", "Regeln für \(shown)")] + [f.note].compactMap { $0 } + f.lines
            + (f.drift.isEmpty ? [] : [L("Stricter than the team file:", "Strenger als die Teamdatei:")] + f.drift)).joined(separator: "\n")
    }

    private static func masked(_ s: String, _ name: String, _ shown: String) -> String {
        name == shown || name.isEmpty ? s : s.replacingOccurrences(of: name, with: shown)
    }
}
