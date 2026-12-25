// Deploy Center for iPhone — A hint at the likely cause of a failed build, from its error line. Pure logic (no UIKit).
// `topics` is the list of the Mac app's ErrorHelp (app/ErrorHelp.swift); ios/test.sh checks that both lists agree.

import Foundation

enum FailureHint {
    struct Hint: Equatable {
        let en: String, de: String
        /// The section of docs/TROUBLESHOOTING.md that explains it, when there is one.
        let anchor: String?
        /// Where the fix is made, when the app can lead there.
        var action: Action? = nil
        func text(german: Bool) -> String { german ? de : en }
    }

    /// The next step a hint points to: the project's variable names, or its page on the host.
    enum Action: String, Equatable { case envNames, dashboard }

    /// A phrase of the message (lowercase) and the anchor of its section on the troubleshooting page (both languages
    /// have it; scripts/check-site.py checks the built pages).
    static let topics: [(needle: String, anchor: String)] = [
        ("install the vercel cli", "connect-vercel--install-the-vercel-cli-then-log-in-once-in-terminal"),
        ("log in once in terminal", "connect-vercel--log-in-once-in-terminal-the-app-uses-that-login"),
        ("several vercel teams", "several-vercel-teams-choose-one-deploys-vercel-team-id"),
        ("ignored build step", "skipped-or-canceled-by-vercel-ignored-build-step"),
        ("github cli is not logged in", "github-cli-is-not-logged-in-so-the-waiting-commits-and-prs-cannot-be-counted-in-terminal-gh-auth-login"),
        ("hourly budget", "githubs-hourly-budget-is-nearly-spent-"),
        ("the render key is wrong", "---http-401-the-render-key-is-wrong-or-expired-deploys-render-set-key"),
        ("rate limit: try again", "---http-429-rate-limit-try-again-in-a-minute"),
        ("deploy window closed", "deploy-window-closed"),
        ("no anthropic api key", "no-anthropic-api-key-run-pbpaste--deploys-ai-set-key-or-set-anthropic_api_key"),
        ("is being started already", "project-is-being-started-already-wait-a-minute"),
        ("output directory", "no-output-directory"),
        ("module not found", "module-not-found"),
        ("cannot find module", "module-not-found"),
        ("out of memory", "out-of-memory"),
        ("enospc", "enospc-no-space-left-on-device"),
        ("no space left", "enospc-no-space-left-on-device"),
        ("rate limit exceeded", "rate-limit-exceeded"),
        ("http 401", "http-401--403"),
        ("http 403", "http-401--403")
    ]

    /// Typical causes in a build log: phrases (lowercase) and the hint. The first matching entry wins, so the narrow ones come first.
    static let causes: [(needles: [String], en: String, de: String)] = [
        (["heap out of memory", "out of memory", "oomkilled", "exit code 137", "exited with 137"],
         "The build ran out of memory. Try a bigger build machine, or fewer tasks at the same time. On Vercel, set NODE_OPTIONS=--max-old-space-size=4096.",
         "Dem Build ging der Speicher aus. Eine größere Build-Maschine oder weniger parallele Aufgaben helfen. Bei Vercel NODE_OPTIONS=--max-old-space-size=4096 setzen."),
        (["enospc", "no space left"],
         "The build machine ran out of disk space. Redeploy without cache in the dashboard.",
         "Auf der Build-Maschine ist kein Platz mehr. Im Dashboard ohne Cache neu deployen."),
        (["saml_required", "saml required", "saml enforcement", "sso_required"],
         "The Vercel team requires single sign-on (SAML). Sign in with SSO, then create a new token: tokens made before do not count for the team.",
         "Das Vercel-Team verlangt Single Sign-on (SAML). Mit SSO anmelden, dann ein neues Token erstellen: vorher erstellte Tokens gelten für das Team nicht."),
        (["single sign-on is required", "sso is required", "sso required"],
         "The workspace requires single sign-on. Sign in with SSO on the host, then create a new API key for this device.",
         "Der Workspace verlangt Single Sign-on. Beim Host mit SSO anmelden, dann einen neuen API-Schlüssel für dieses Gerät erstellen."),
        (["password authentication failed", "access denied for user"],
         "The database refused the login during the build. Check the database address and password among the project's variables.",
         "Die Datenbank hat die Anmeldung beim Build abgelehnt. Datenbank-Adresse und Passwort in den Variablen des Projekts prüfen."),
        (["could not read from remote repository", "authentication failed"],
         "The platform could not read the repository. Check its Git connection.",
         "Die Plattform konnte das Repository nicht lesen. Git-Verbindung prüfen."),
        (["frozen-lockfile", "lockfile needs to be updated", "npm ci can only install"],
         "The lockfile does not match package.json. Update it and push.",
         "Die Lock-Datei passt nicht zu package.json. Aktualisieren und pushen."),
        (["unsupported engine", "requires node", "engine \"node\" is incompatible"],
         "The build uses a Node version the project does not support. Set it in package.json (engines) or the platform settings.",
         "Der Build nutzt eine Node-Version, die das Projekt nicht unterstützt. In package.json (engines) oder den Plattform-Einstellungen festlegen."),
        (["eresolve", "unable to resolve dependency tree"],
         "Two packages ask for versions that do not fit together. Check the versions in package.json.",
         "Zwei Pakete verlangen Versionen, die nicht zusammenpassen. Versionen in package.json prüfen."),
        (["npm err! code e404", "err_pnpm_fetch_404", "404 not found - get https://registry"],
         "A package was not found in the registry. Check its name and whether it is private.",
         "Ein Paket wurde in der Registry nicht gefunden. Name prüfen und ob es privat ist."),
        (["cannot find module", "module not found", "can't resolve", "err_module_not_found"],
         "A package or file is missing. Check that it is listed in package.json and that the file name matches in upper and lower case.",
         "Ein Paket oder eine Datei fehlt. Prüfen, ob es in package.json steht und ob Groß- und Kleinschreibung des Dateinamens stimmt."),
        (["window is not defined", "document is not defined", "localstorage is not defined"],
         "The code uses something only a browser has (window, document, localStorage) while it runs on the server. Use it in the browser only, for example in useEffect.",
         "Der Code nutzt auf dem Server etwas, das es nur im Browser gibt (window, document, localStorage). Nur im Browser verwenden, zum Beispiel in useEffect."),
        (["environment variable", "env var", "missing required env"],
         "A setting (environment variable) seems to be missing for the build. Check the project's settings on the platform.",
         "Für den Build fehlt wohl eine Einstellung (Umgebungsvariable). Die Projekteinstellungen bei der Plattform prüfen."),
        (["command not found", "exit code 127", "exited with 127"],
         "A command in the build is not installed on the build machine. Check the build command.",
         "Ein Befehl im Build ist auf der Build-Maschine nicht installiert. Build-Befehl prüfen."),
        (["permission denied", "eacces"],
         "A file or folder could not be used (permission). Check file modes and the build command.",
         "Eine Datei oder ein Ordner ließ sich nicht verwenden (Berechtigung). Dateirechte und Build-Befehl prüfen."),
        (["type error", #"error ts\d"#, "typescript error"],
         "The code has a type error. It fails on the platform because the build checks types; fix it, or run “tsc --noEmit” on your machine first.",
         "Im Code steckt ein Typfehler. Der Build prüft Typen und scheitert deshalb; beheben oder erst lokal „tsc --noEmit“ laufen lassen."),
        (["lint failed", "linting failed", "failed to lint", "eslint found", "@typescript-eslint/", "prettier --check", "code style issues found"],
         "The lint step failed. Run the linter on your machine and fix the findings.",
         "Der Lint-Schritt ist fehlgeschlagen. Linter lokal laufen lassen und Funde beheben."),
        (["no open ports detected"],
         "The service did not listen on a port. Bind to 0.0.0.0 and the PORT variable.",
         "Der Dienst hört auf keinem Port. An 0.0.0.0 und die Variable PORT binden."),
        (["health check fail", "failed health check", "health checks fail", "timed out waiting for"],
         "The service started but did not answer its health check. Check the path and the start time.",
         "Der Dienst startete, beantwortete aber den Health-Check nicht. Pfad und Startzeit prüfen."),
        (["etimedout", "timed out", "build timeout", "exceeded the maximum"],
         "Something took too long (the build or a download). Try again; if it repeats, look for the slow step.",
         "Etwas dauerte zu lange (der Build oder ein Download). Erneut versuchen; wiederholt es sich, den langsamen Schritt suchen."),
    ]

    /// A needle with a backslash is a regular expression ("error ts\d": a TypeScript code, not "error tsconfig").
    static func matches(_ text: String, _ needle: String) -> Bool {
        needle.contains("\\") ? text.range(of: needle, options: .regularExpression) != nil : text.contains(needle)
    }

    /// "API_URL is not defined" or "process.env.x is not defined" is a missing setting; any other ReferenceError is not.
    static func undefinedSetting(_ text: String) -> Bool {
        text.range(of: #"(\b[A-Z][A-Z0-9]*_[A-Z0-9_]+|process\.env\S*)['"’”`]? is not defined"#, options: .regularExpression) != nil
    }

    /// The step a cause points to, by the cause's first phrase.
    static let actions: [String: Action] = [
        "environment variable": .envNames, "password authentication failed": .envNames,"heap out of memory": .dashboard, "enospc": .dashboard,
        "could not read from remote repository": .dashboard, "unsupported engine": .dashboard,
        "no open ports detected": .dashboard, "health check fail": .dashboard,
    ]

    /// One sentence per documented topic, by its phrase, so the hint says something before the guide is opened.
    static let topicTexts: [String: (en: String, de: String)] = [
        "install the vercel cli": ("The Vercel CLI is missing on your Mac: install it, then log in once.", "Auf dem Mac fehlt die Vercel CLI: installieren, dann einmal anmelden."),
        "log in once in terminal": ("Log in to Vercel once in Terminal on your Mac.", "Einmal im Terminal am Mac bei Vercel anmelden."),
        "output directory": ("The build ended without the folder the host serves: check the output directory in the project's settings.", "Der Build endete ohne den Ordner, den der Anbieter ausliefert: Ausgabeordner in den Projekteinstellungen prüfen."),
        "rate limit exceeded": ("The host's limit for requests is used up: try again later.", "Das Anfrage-Limit des Anbieters ist aufgebraucht: später noch einmal versuchen."),
        "http 401": ("The key was refused: it is wrong or expired.", "Der Schlüssel wurde abgelehnt: Er ist falsch oder abgelaufen."),
        "http 403": ("The key may not do this: it lacks a right.", "Der Schlüssel darf das nicht: Ihm fehlt ein Recht."),
        "several vercel teams": ("Several Vercel teams: choose one.", "Mehrere Vercel-Teams: eines auswählen."),
        "ignored build step": ("Vercel's ignored build step skipped or canceled this build.", "Vercels „Ignored Build Step“ hat diesen Build übersprungen oder abgebrochen."),
        "github cli is not logged in": ("The GitHub CLI on your Mac is not logged in: run “gh auth login”.", "Die GitHub CLI am Mac ist nicht angemeldet: „gh auth login“ ausführen."),
        "hourly budget": ("GitHub's hourly budget is nearly spent: wait for the next hour.", "GitHubs Kontingent für diese Stunde ist fast aufgebraucht: bis zur nächsten Stunde warten."),
        "the render key is wrong": ("The Render key is wrong or expired: save a new one.", "Der Render-Schlüssel ist falsch oder abgelaufen: einen neuen speichern."),
        "rate limit: try again": ("Too many requests: try again in a minute.", "Zu viele Anfragen: in einer Minute erneut versuchen."),
        "deploy window closed": ("Deploys are outside the allowed time window right now.", "Deploys liegen gerade außerhalb des erlaubten Zeitfensters."),
        "no anthropic api key": ("No Anthropic API key is saved on the Mac.", "Auf dem Mac ist kein Anthropic-API-Schlüssel gespeichert."),
        "is being started already": ("The project is being started already: wait a minute.", "Das Projekt wird schon gestartet: eine Minute warten."),
    ]

    /// The troubleshooting page on the website: easier to read on a phone than the Markdown on GitHub.
    static let base = "https://deploycenter.app/"

    /// The hint for one text (an error line or a message): a documented topic with its own sentence first, then a typical cause,
    /// with the topic's section when there is one. nil when nothing matches.
    static func hint(for text: String) -> Hint? {
        let m = text.lowercased()
        guard !m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let topic = topics.first(where: { m.contains($0.needle) })
        if let t = topic, let s = topicTexts[t.needle] {
            return Hint(en: s.en + " More in the troubleshooting guide.", de: s.de + " Mehr dazu in der Fehlerhilfe.", anchor: t.anchor)
        }
        let setting = undefinedSetting(text)
        if let cause = causes.first(where: { c in
            c.needles.contains(where: { n in matches(m, n) }) || (setting && c.needles.first == "environment variable")
        }) {
            return Hint(en: cause.en, de: cause.de, anchor: topic?.anchor, action: cause.needles.first.flatMap { actions[$0] })
        }
        return nil
    }

    /// The help for an error message of the app (a read or an action that failed): only what the troubleshooting page
    /// documents. The build causes are about build logs and would mislead here ("permission denied" is no file mode).
    static func forMessage(_ text: String) -> Hint? {
        hint(for: text).flatMap { $0.anchor == nil ? nil : $0 }
    }

    /// The hint for a build log: the error line first, then the lines in order (the excerpt starts shortly before the first error).
    static func hint(lines: [String], errorAt: Int?) -> Hint? {
        if let i = errorAt, lines.indices.contains(i), let h = hint(for: lines[i]) { return h }
        for l in lines { if let h = hint(for: l) { return h } }
        return nil
    }

    /// What "Share the error" sends: the project, when and which commit, the likely cause and the lines around the
    /// first error, in a code block so Slack and GitHub keep them as they are. `lines` are the log's masked lines.
    static func shareText(project: String, platform: String, lines: [String], errorAt: Int?, german: Bool,
                          at: Date? = nil, sha: String? = nil, timeZone: TimeZone = .current) -> String {
        var head = [project + " (" + platform + ")"]
        if let at {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            head.append(String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0))
        }
        if let sha, !sha.isEmpty { head.append(String(sha.prefix(7))) }
        var out = [head.joined(separator: " · ")]
        if let h = hint(lines: lines, errorAt: errorAt) { out.append((german ? "Mögliche Ursache: " : "Likely cause: ") + h.text(german: german)) }
        let i = errorAt.flatMap { lines.indices.contains($0) ? $0 : nil }
        let excerpt = i.map { lines[max(0, $0 - 3)..<min(lines.count, $0 + 12)] } ?? lines.suffix(15)
        out.append("")
        out.append("```")
        out.append(contentsOf: excerpt)
        out.append("```")
        return out.joined(separator: "\n")
    }

    /// The troubleshooting page, at the hint's section when it has one.
    static func url(for hint: Hint, german: Bool) -> URL? {
        guard let a = hint.anchor else { return nil }
        return URL(string: base + (german ? "de/docs/troubleshooting/" : "docs/troubleshooting/") + "#" + a)
    }
}
