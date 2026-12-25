// Deploy Center — what `deploys doctor` says, per platform in one place (FEA-078), as a plain
// checklist with what to do (FEA-107, "why do I see nothing?"). Key expiry and the platforms'
// own rate limits are not in the doctor's answer (TokenAge counts days in use); GitHub's budget is (Store.githubBudget).

import SwiftUI

struct HealthCheck: Identifiable, Equatable {
    let id: String
    let group: String
    let ok: Bool
    let text: String
    /// What to do about it; nil when it is fine.
    let fix: String?
}

enum Health {
    /// The checklist, from what is known. `on` are the platforms switched on (`providers`).
    nonisolated static func checks(_ d: Doctor?, budget: Store.Budget?, on: Set<String>, now: Date = Date(), seen: [String: Double] = [:], spent: Int? = nil) -> [HealthCheck] {
        guard let d else {
            return [HealthCheck(id: "script", group: "deploys", ok: false,
                                text: L("The deploys script did not answer.", "Das deploys-Skript hat nicht geantwortet."),
                                fix: L("The error log (Help → Open the error log) says why; then check again.",
                                       "Das Fehlerprotokoll (Hilfe → Fehlerprotokoll öffnen) sagt, warum; dann erneut prüfen."))]
        }
        var out: [HealthCheck] = []
        func add(_ id: String, _ group: String, _ ok: Bool, _ good: String, _ bad: String, _ fix: String) {
            out.append(HealthCheck(id: id, group: group, ok: ok, text: ok ? good : bad, fix: ok ? nil : fix))
        }
        let tools = L("Tools", "Werkzeuge")
        add("jq", tools, d.jq, L("jq is installed.", "jq ist installiert."),
            L("jq is missing: no list can be read.", "jq fehlt: keine Liste ist lesbar."), "brew install jq")
        if let perl = d.perl {
            add("perl", tools, perl, L("perl is installed.", "perl ist installiert."),
                L("perl is missing: no log goes to Claude.", "perl fehlt: kein Log geht an Claude."),
                L("macOS ships perl in /usr/bin: check that your PATH includes it.", "macOS bringt perl in /usr/bin mit: Prüfe, ob dein PATH es enthält."))
        }
        if let curl = d.curl {
            add("curl", tools, curl, L("curl is installed.", "curl ist installiert."),
                L("curl is missing: no platform can be asked.", "curl fehlt: keine Plattform ist erreichbar."),
                L("macOS ships curl in /usr/bin: check that your PATH includes it.", "macOS bringt curl in /usr/bin mit: Prüfe, ob dein PATH es enthält."))
        }
        add("gh", "GitHub", d.githubCli, L("The GitHub CLI is installed.", "Die GitHub-CLI ist installiert."),
            L("The GitHub CLI is missing: waiting commits are not counted.", "Die GitHub-CLI fehlt: wartende Commits werden nicht gezählt."), "brew install gh")
        if d.githubCli, let logged = d.githubLoggedIn {
            add("ghlogin", "GitHub", logged, L("Logged in to GitHub.", "Bei GitHub angemeldet."),
                L("Not logged in to GitHub.", "Nicht bei GitHub angemeldet."), "gh auth login")
        }
        if let b = budget, b.limit > 0 {
            let low = Double(b.remaining) < Double(b.limit) * 0.1
            let reset = Date(timeIntervalSince1970: b.reset)
            let mins = max(0, Int(reset.timeIntervalSince(now) / 60))
            add("ghbudget", "GitHub", !low,
                L("GitHub requests left this hour: \(b.remaining) of \(b.limit).", "GitHub-Anfragen übrig diese Stunde: \(b.remaining) von \(b.limit).")
                    + (spent.map { L(" Used since the last reading: \($0).", " Verbraucht seit der letzten Abfrage: \($0).") } ?? ""),
                L("GitHub requests nearly spent: \(b.remaining) of \(b.limit), new ones in \(mins) min.",
                  "GitHub-Anfragen fast verbraucht: \(b.remaining) von \(b.limit), neue in \(mins) min."),
                L("The app asks less often until then.", "Die App fragt bis dahin seltener."))
        }
        if on.contains("vercel") {
            add("vercelcli", "Vercel", d.vercelCli, L("The Vercel CLI is installed.", "Die Vercel-CLI ist installiert."),
                L("The Vercel CLI is missing.", "Die Vercel-CLI fehlt."), d.npm == false ? "brew install node && npm i -g vercel" : "npm i -g vercel")
            add("vercellogin", "Vercel", d.vercelLoggedIn, L("Logged in to Vercel.", "Bei Vercel angemeldet."),
                L("Not logged in to Vercel: no projects show.", "Nicht bei Vercel angemeldet: keine Projekte erscheinen."), "vercel login")
            if d.vercelCli && d.vercelLoggedIn {
                add("vercelapi", "Vercel", d.vercelApi, L("Vercel's API answers.", "Die Vercel-API antwortet."),
                    L("Vercel's API does not answer with this login.", "Die Vercel-API antwortet mit dieser Anmeldung nicht."),
                    L("Log in again: vercel login", "Neu anmelden: vercel login"))
            }
        }
        if on.contains("render") {
            add("renderkey", "Render", d.renderKey, L("A Render API key is stored.", "Ein Render-API-Schlüssel ist gespeichert."),
                L("No Render API key: no services show.", "Kein Render-API-Schlüssel: keine Dienste erscheinen."), "deploys render set-key")
        }
        // A login in use for a long time: the app counts from the day it first saw it (see TokenAge).
        for (id, name, ok) in [("vercel", "Vercel", on.contains("vercel") && d.vercelLoggedIn), ("render", "Render", on.contains("render") && d.renderKey)] where ok {
            if let n = TokenAge.days(seen, id: id, now: now), n >= TokenAge.limitDays {
                add("age-" + id, name, false, "", L("The \(name) login has been in use for \(n) days.", "Die \(name)-Anmeldung ist seit \(n) Tagen in Gebrauch."),
                    L("Consider renewing the token or key; the age counts from when this app first saw it.",
                      "Token oder Schlüssel erneuern erwägen; das Alter zählt ab dem ersten Sehen durch diese App."))
            }
        }
        add("jobs", L("Scheduled jobs", "Geplante Aufgaben"), d.jobsMissing.isEmpty,
            L("Scheduled jobs find their tools.", "Geplante Aufgaben finden ihre Werkzeuge."),
            L("Scheduled jobs miss tools: \(d.jobsMissing.joined(separator: ", ")).", "Geplanten Aufgaben fehlen Werkzeuge: \(d.jobsMissing.joined(separator: ", "))."),
            L("Set them up again in \(SettingsTab.deploy.path).", "Unter \(SettingsTab.deploy.path) neu einrichten."))
        if d.readonly {
            out.append(HealthCheck(id: "readonly", group: "deploys", ok: false,
                                   text: L("Observer mode: the script refuses every deploy.", "Beobachtermodus: Das Skript lehnt jeden Deploy ab."),
                                   fix: L("Remove ~/.config/deploys/readonly or unset DEPLOYS_READONLY. If your organization set it, ask your IT.", "~/.config/deploys/readonly löschen oder DEPLOYS_READONLY entfernen. Hat es deine Organisation gesetzt, frag deine IT.")))
        }
        return out
    }

    /// Plain text of the problems, for "Copy": no names, no keys.
    nonisolated static func summary(_ checks: [HealthCheck]) -> String {
        let bad = checks.filter { !$0.ok }
        guard !bad.isEmpty else { return L("All checks passed.", "Alle Prüfungen bestanden.") }
        return bad.map { "– " + $0.text + ($0.fix.map { " → " + $0 } ?? "") }.joined(separator: "\n")
    }
}

/// The card in Settings → Platforms.
struct HealthCard: View {
    @ObservedObject var store: Store
    @State private var checking = false
    /// "Renew now" was clicked for Vercel: "Done" is offered to start the age count again.
    @State private var vercelAsked = false
    /// Bumped after a reset so the rows read the stored dates again.
    @State private var ageTick = 0
    /// What `doctor` does not answer (HealthExtras.swift).
    @State private var facts = HealthFacts()

    var body: some View {
        let _ = ageTick
        let checks = Health.checks(store.doctor, budget: store.githubBudget, on: Set(store.enabledProviders.map(\.id)), seen: TokenAge.load(), spent: GitHubUse.sinceReload)
            + Health.extraChecks(facts)
        Section(L("Health", "Zustand")) {
            ForEach(checks) { c in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: c.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(c.ok ? Color.good : Color.warningText)
                        // The group is said first, with the state; the word at the far right is for the eyes.
                        .accessibilityLabel(c.group + ", " + (c.ok ? L("fine", "in Ordnung") : L("problem", "Problem")))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.text)
                        if let f = c.fix { Text(f).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                    Spacer()
                    if c.id == "age-vercel" {
                        Button(L("Renew now", "Jetzt erneuern")) { TerminalRun.open("vercel login"); vercelAsked = true }.controlSize(.small)
                        if vercelAsked {
                            Button(L("Done", "Erledigt")) {
                                TokenAge.save(TokenAge.reset(TokenAge.load(), id: "vercel"))
                                vercelAsked = false; ageTick += 1
                            }.controlSize(.small)
                                .help(L("Start the count of days in use again after the new login.", "Die Zählung der Tage in Gebrauch nach der neuen Anmeldung neu beginnen."))
                        }
                    } else if c.id == "age-render" {
                        Button(L("Renew now", "Jetzt erneuern")) { store.openSettings(.platforms) }.controlSize(.small)
                            .help(L("\(SettingsTab.platforms.path): enter a new Render API key.", "\(SettingsTab.platforms.path): neuen Render-API-Schlüssel eingeben."))
                    } else if let f = c.fix, TerminalRun.allowed.contains(f) {
                        CopyButton(title: L("Copy command", "Befehl kopieren")) { f }.controlSize(.small)
                        Button(L("Run in Terminal", "Im Terminal ausführen")) { TerminalRun.open(f) }.controlSize(.small)
                    }
                    Text(c.group).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                // One VoiceOver element per row: the state, the text, the fix and the group together.
                .accessibilityElement(children: .combine)
            }
            HStack {
                Button(checking ? L("Checking …", "Prüfe …") : L("Check again", "Erneut prüfen")) {
                    checking = true
                    Task {
                        Tool.forgetSearchPath()   // a CLI installed just now may sit in a new folder
                        do { store.doctor = try await Tool.json(["doctor"], as: Doctor.self, timeout: 60); store.doctorError = nil }
                        catch { store.doctorError = error.localizedDescription }
                        facts = await HealthFacts.gather()
                        checking = false
                        // A failed check is announced by its ErrorText.
                        if store.doctorError == nil {
                            let all = Health.checks(store.doctor, budget: store.githubBudget, on: Set(store.enabledProviders.map(\.id)), seen: TokenAge.load())
                                + Health.extraChecks(facts)
                            let bad = all.filter { !$0.ok }.count
                            AccessibilityNotification.Announcement(bad == 0 ? L("All checks passed.", "Alle Prüfungen bestanden.")
                                : L(plural(bad, "problem", "problems") + " found.", plural(bad, "Problem", "Probleme") + " gefunden.")).post()
                        }
                    }
                }.disabled(checking)
                CopyButton(title: L("Copy problems", "Probleme kopieren")) { Health.summary(checks) }
            }
            if let e = store.doctorError { ErrorText(e) }
            Color.clear.frame(height: 0).task { facts = await HealthFacts.gather() }
            // Either login: a Render key added later is counted too.
            Color.clear.frame(height: 0).task(id: "\(store.doctor?.vercelLoggedIn == true)/\(store.doctor?.renderKey == true)") {
                guard let d = store.doctor else { return }
                let seen = TokenAge.update(TokenAge.load(), signedIn: ["vercel": d.vercelLoggedIn, "render": d.renderKey])
                // The keychain knows how old the Render key really is.
                TokenAge.save(KeychainAge.seeded(seen, render: PhoneLinkModel.renderServices.compactMap(KeychainAge.saved).first))
            }
            Text(L("When a key expires and the platforms' own request limits are not known here; after \(TokenAge.limitDays) days in use a login is suggested for renewal.",
                   "Wann ein Schlüssel abläuft und die Anfragegrenzen der Plattformen sind hier nicht bekannt; nach \(TokenAge.limitDays) Tagen Gebrauch wird eine Anmeldung zum Erneuern vorgeschlagen."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
