// Deploy Center — Prepared questions for Claude about what the app knows. Claude shows them; you send them.

import Foundation

@MainActor
enum ClaudeQuestions {
    static func migration(repo: String, at: String, files: [String]) -> String {
        let list = files.prefix(8).joined(separator: ", ")
        return L("Repository \(repo) at \(at): read the database migrations \(list) and say in two sentences each what they do (dropped column, index, data copy) and what could go wrong on deploy. Change nothing.",
                 "Repository \(repo), Stand \(at): Lies die Datenbank-Migrationen \(list) und sag je in zwei Sätzen, was sie tun (Spalte weg, Index, Datenkopie) und was beim Deploy schiefgehen kann. Ändere nichts.")
    }

    /// One session for one cause that failed several projects (IDEEN-NACHTRAG 44): the cause, the known fix
    /// and the projects, so Claude fixes them in one go. Claude shows it; the person sends it.
    static func fixGroup(_ g: ErrorPatterns.Group) -> String {
        let names = g.projects.map { Demo.mask(FailureCauses.name(of: $0)) }.joined(separator: ", ")
        let cmd = g.pattern.command.map { "\n" + $0 } ?? ""
        return L("\(g.projects.count) projects fail to build for the same cause: \(g.pattern.title).\nKnown fix: \(g.pattern.hint)\(cmd)\nProjects: \(names).\nFix them one after another, one pull request each (do not deploy anything), and tell me which ones are done.",
                 "\(g.projects.count) Projekte schlagen aus demselben Grund beim Build fehl: \(g.pattern.title).\nBekannter Fix: \(g.pattern.hint)\(cmd)\nProjekte: \(names).\nBehebe sie nacheinander, je eine Pull Request (nichts deployen), und sag mir, welche fertig sind.")
    }

    /// The waiting and failed projects in short lines, for "why does X wait, what broke".
    static func state(_ items: [Item]) -> String {
        let all = items.filter { $0.hasNewCommits || $0.failed }
        var lines = all.prefix(25).map { i -> String in
            var parts = [Demo.mask(i.name), i.platform.rawValue]
            if i.hasNewCommits { parts.append(L("changes wait", "Änderungen warten")) }
            if i.failed { parts.append(L("last deploy failed", "letzter Deploy fehlgeschlagen")) }
            return "- " + parts.joined(separator: ", ")
        }
        if all.count > 25 { lines.append(L("- and \(all.count - 25) more", "- und \(all.count - 25) weitere")) }
        let list = lines.isEmpty ? L("- nothing waits and nothing failed", "- nichts wartet, nichts ist fehlgeschlagen") : lines.joined(separator: "\n")
        return L("Here is what Deploy Center shows:\n\(list)\nUse the read-only commands `deploys changed --why` and `deploys history <project>` (for each one) and tell me why each one waits and what broke. Deploy and change nothing.",
                 "Das zeigt Deploy Center:\n\(list)\nNutze die nur lesenden Befehle `deploys changed --why` und `deploys history <projekt>` (für jedes) und sag mir, warum jedes wartet und was kaputtging. Nichts deployen, nichts ändern.")
    }
}
