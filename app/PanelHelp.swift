// Deploy Center — a "?" in each window's toolbar: what the panel is for in two lines, and a link to the docs page
// that explains it (the German page where one exists). Attached with .panelHelp(.topic) where the window is made.

import SwiftUI
import AppKit

enum HelpTopic: String, CaseIterable, Identifiable {
    case projects, report, cloudSessions, localSessions, disk, repos, setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projects: return L("Projects", "Projekte")
        case .report: return L("Report", "Bericht")
        case .cloudSessions: return L("Cloud Sessions", "Cloud-Sitzungen")
        case .localSessions: return L("Claude Code Sessions", "Claude-Code-Sitzungen")
        case .disk: return L("Free Disk Space", "Speicher freigeben")
        case .repos: return L("Repo Upkeep", "Repo-Pflege")
        case .setup: return L("Connect a platform", "Plattform verbinden")
        }
    }

    /// Two lines: what the panel shows, and what to do with it.
    var lines: String {
        switch self {
        case .projects:
            return L("With auto-deploy off, a push no longer builds by itself: a project \"waits\" when its newest commit is not live yet.\nTick the ones you want and deploy them with one build each, when it suits you.",
                     "Mit Auto-Deploy aus baut ein Push nicht mehr von selbst: ein Projekt „wartet“, wenn sein neuester Commit noch nicht live ist.\nHake die gewünschten an und deploye sie mit je einem Build, wenn es passt.")
        case .report:
            return L("The week or the month from this Mac's journal: deploys, failures, build minutes, the slowest builds and what auto-deploy off saved.\nExport it as CSV or PDF; `deploys report` prints the same in the terminal.",
                     "Die Woche oder der Monat aus dem Journal dieses Macs: Deploys, Fehler, Build-Minuten, die langsamsten Builds und was Auto-Deploy aus gespart hat.\nAls CSV oder PDF exportieren; `deploys report` zeigt dasselbe im Terminal.")
        case .cloudSessions:
            return L("Claude Code sessions in the cloud, found by their branches and pull requests in the repos you watch: done, waiting or stuck.\nAdd a repo below (owner/name); nothing is deployed from here.",
                     "Claude-Code-Sitzungen in der Cloud, gefunden über ihre Branches und Pull Requests in den beobachteten Repos: fertig, wartend oder hängend.\nUnten ein Repo hinzufügen (owner/name); von hier wird nichts deployt.")
        case .localSessions:
            return L("Claude Code sessions running on this Mac: which wait for you, which hang, and how long each has run.\nSend a message, stop one, or end a hung test; each only after a click.",
                     "Claude-Code-Sitzungen auf diesem Mac: welche auf dich warten, welche hängen und wie lange jede läuft.\nNachricht senden, eine stoppen oder einen hängenden Test beenden; alles erst nach einem Klick.")
        case .disk:
            return L("Where the disk space goes: caches, old worktrees and build output that come back by themselves.\nNothing is deleted before you click and confirm; code with changes is never touched.",
                     "Wohin der Speicher geht: Caches, alte Worktrees und Build-Reste, die von selbst wiederkommen.\nNichts wird gelöscht, bevor du klickst und bestätigst; Code mit Änderungen bleibt immer.")
        case .setup:
            return L("Vercel needs one login in Terminal (`vercel login`), Render an API key from its dashboard. The key stays in your macOS keychain.\nDeploy Center only reads until you click and confirm; sample projects let you try it without any account.",
                     "Vercel braucht eine Anmeldung im Terminal (`vercel login`), Render einen API-Key aus seinem Dashboard. Der Key bleibt im macOS-Schlüsselbund.\nDeploy Center liest nur, bis du klickst und bestätigst; mit den Beispielprojekten probierst du es ohne Konto aus.")
        case .repos:
            return L("Keeps your local checkouts on top of origin/main: a clean main is fast-forwarded, a merged branch goes back to main.\nChanges, conflicts and branches with work of their own are left to you.",
                     "Hält deine lokalen Checkouts auf dem Stand von origin/main: ein sauberer main wird vorgespult, ein gemergter Branch geht zurück auf main.\nÄnderungen, Konflikte und Branches mit eigener Arbeit bleiben dir überlassen.")
        }
    }

    /// The docs page (a slug of scripts/build-docs.py) and whether it has a German twin (docs/<NAME>.de.md).
    var page: (slug: String, german: Bool) {
        switch self {
        case .projects: return ("auto-deploy", true)
        case .report: return ("journal", true)
        case .cloudSessions: return ("local-sessions", true)
        case .localSessions: return ("local-sessions", true)
        case .disk: return ("perf", true)
        case .repos: return ("repos", true)
        case .setup: return ("first-start", true)
        }
    }

    static let site = "https://deploycenter.app"

    func url(german: Bool = isGerman) -> URL {
        let p = page
        return URL(string: "\(Self.site)/\(german && p.german ? "de/" : "")docs/\(p.slug)/")!
    }
}

/// A small "?" beside a word of the trade: one sentence about it (shared/Glossary.swift).
struct TermHelp: View {
    let terms: [GlossaryTerm]
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "questionmark.circle") }
            .buttonStyle(.borderless)
            .help(L("What does this word mean?", "Was bedeutet dieses Wort?"))
            .accessibilityLabel(L("Explain: ", "Erklären: ") + terms.map { $0.title(german: isGerman) }.joined(separator: ", "))
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(terms) { t in
                        Text(t.title(german: isGerman)).font(.headline)
                        Text(t.text(german: isGerman)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14).frame(width: 300)
            }
    }
}

/// The "?" button and its popover.
struct HelpButton: View {
    let topic: HelpTopic
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "questionmark.circle") }
            .help(L("What is this panel for?", "Wofür ist dieses Fenster?"))
            .accessibilityLabel(L("Help: \(topic.title)", "Hilfe: \(topic.title)"))
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(topic.title).font(.headline)
                    Text(topic.lines).fixedSize(horizontal: false, vertical: true)
                    Link(L("Read more in the docs", "Mehr in der Anleitung"), destination: topic.url())
                }
                .padding(14).frame(width: 340)
            }
    }
}

extension View {
    /// A "?" with the panel's help in the window's toolbar.
    func panelHelp(_ topic: HelpTopic) -> some View {
        toolbar { ToolbarItem(placement: .automatic) { HelpButton(topic: topic) } }
    }
}

/// A "?" next to the search field: the words it understands, with examples to click.
struct SearchHelpButton: View {
    @State private var shown = false
    static var lines: [(String, String)] {
        [("is:failed", L("failed projects", "fehlgeschlagene Projekte")),
         ("is:waiting", L("projects with changes waiting", "Projekte mit wartenden Änderungen")),
         ("is:running", L("deploys that are running", "laufende Deploys")),
         ("host:render", L("one platform (also platform:vercel)", "eine Plattform (auch platform:vercel)")),
         ("group:name", L("your own group (project menu → Group)", "deine eigene Gruppe (Projektmenü → Gruppe)")),
         ("repo:name", L("part of the repo name", "Teil des Repo-Namens")),
         ("\"my app\"", L("a phrase with spaces", "eine Wortgruppe mit Leerzeichen"))]
    }
    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "questionmark.circle") }
            .buttonStyle(.borderless)
            .help(L("What can I search for?", "Wonach kann ich suchen?"))
            .accessibilityLabel(L("Search help", "Suchhilfe"))
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Search words", "Suchwörter")).font(.headline)
                    ForEach(Self.lines, id: \.0) { l in
                        HStack(alignment: .firstTextBaseline) {
                            Text(l.0).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Text(l.1).foregroundStyle(.secondary)
                        }
                    }
                    Text(L("Combine them: is:failed host:render api. Plain words search names, notes, commits and branches.",
                           "Kombinierbar: is:failed host:render api. Gewöhnliche Wörter suchen in Namen, Notizen, Commits und Branches."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Link(L("More in the docs", "Mehr in der Anleitung"), destination: URL(string: "https://deploycenter.app/\(isGerman ? "de/" : "")docs/search/")!)
                }
                .padding(14).frame(width: 360)
            }
    }
}
