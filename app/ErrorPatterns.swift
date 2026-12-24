// Deploy Center — known build failures: a pattern in a log, what it means and the command that
// usually fixes it, with a copy button. Failed builds with the same cause across projects are grouped.
// Pure rules first (tested in tests/app/insights.swift), the views after.

import SwiftUI

struct ErrorPattern: Equatable {
    let id: String
    /// Lowercase phrases; one of them in the log is enough.
    let needles: [String]
    let title: String
    let hint: String
    /// A command to copy; nil when the fix is a setting, not a command.
    let command: String?
}

enum ErrorPatterns {
    /// The most specific first: the first pattern with a match in the text wins.
    static let all: [ErrorPattern] = [
        // Render
        ErrorPattern(id: "render-port",
                     needles: ["no open ports detected", "port scan timeout"],
                     title: L("Render found no open port", "Render findet keinen offenen Port"),
                     hint: L("A web service has to listen on 0.0.0.0 and on the port in the PORT variable. Start the server with that port and host, then deploy again.",
                             "Ein Web-Service muss auf 0.0.0.0 und dem Port aus der Variable PORT lauschen. Den Server mit diesem Port und Host starten, dann neu deployen."),
                     command: nil),
        ErrorPattern(id: "render-health",
                     needles: ["health check failed", "health check timed out", "failed health check"],
                     title: L("The health check failed", "Der Health-Check ist fehlgeschlagen"),
                     hint: L("The new version did not answer on the health check path in time. Check that the path exists and returns 200, and look at the start of the log for an error.",
                             "Die neue Version hat auf dem Health-Check-Pfad nicht rechtzeitig geantwortet. Prüfen, ob der Pfad existiert und 200 liefert, und am Anfang des Logs nach einem Fehler schauen."),
                     command: nil),
        ErrorPattern(id: "missing-script",
                     needles: ["missing script: \"build\"", "missing script: build", "missing script: \"start\"", "missing script: start"],
                     title: L("package.json has no such script", "package.json hat dieses Skript nicht"),
                     hint: L("The build or start command calls an npm script that does not exist. Add it under scripts in package.json, or change the command at the host.",
                             "Der Build- oder Startbefehl ruft ein npm-Skript auf, das es nicht gibt. Unter scripts in package.json ergänzen oder den Befehl beim Host ändern."),
                     command: nil),
        ErrorPattern(id: "lockfile",
                     needles: ["err_pnpm_outdated_lockfile", "lockfile is not up to date", "frozen-lockfile", "npm ci can only install", "package-lock.json and package.json are not in sync", "yarn.lock needs to be updated"],
                     title: L("The lockfile is out of date", "Die Lock-Datei ist veraltet"),
                     hint: L("package.json and the lockfile disagree. Install locally, commit the lockfile and build again.",
                             "package.json und die Lock-Datei passen nicht zusammen. Lokal installieren, die Lock-Datei committen, dann neu bauen."),
                     command: "npm install   # or: pnpm install / yarn install"),
        ErrorPattern(id: "peer-deps",
                     needles: ["eresolve unable to resolve dependency tree", "eresolve could not resolve"],
                     title: L("npm cannot resolve the dependencies", "npm kann die Abhängigkeiten nicht auflösen"),
                     hint: L("Two packages want versions of the same dependency that do not fit. Update the one that lags behind, or accept the conflict with legacy peer dependencies.",
                             "Zwei Pakete wollen Versionen derselben Abhängigkeit, die nicht zusammenpassen. Das hinterherhinkende aktualisieren oder den Konflikt mit Legacy-Peer-Dependencies hinnehmen."),
                     command: "npm install --legacy-peer-deps"),
        ErrorPattern(id: "memory",
                     needles: ["heap out of memory", "javascript heap", "killed: 9", "exit code 137", "exited with status 137", "exit status 137", "out of memory", "oom"],
                     title: L("The build ran out of memory", "Dem Build ging der Speicher aus"),
                     hint: L("Raise Node's memory for the build, or split the build into smaller steps.",
                             "Den Speicher von Node für den Build erhöhen oder den Build in kleinere Schritte teilen."),
                     command: "NODE_OPTIONS=--max-old-space-size=4096"),
        ErrorPattern(id: "node",
                     needles: ["the engine \"node\" is incompatible", "unsupported engine", "requires node", "incompatible node version", "wrong node version", "node version is not supported", "unsupported node"],
                     title: L("The Node version does not fit", "Die Node-Version passt nicht"),
                     hint: L("Set the Node version the project needs: the engines field in package.json or the host's Node setting.",
                             "Die Node-Version setzen, die das Projekt braucht: das Feld engines in package.json oder die Node-Einstellung beim Host."),
                     command: "npm pkg set engines.node=\">=20\""),
        ErrorPattern(id: "env",
                     needles: ["missing environment variable", "environment variable is not set", "env var", "is not defined in the environment", "undefined environment variable", "missing required env"],
                     title: L("An environment variable is missing", "Eine Umgebungsvariable fehlt"),
                     hint: L("Add the variable named in the log to the project's settings at the host, then build again.",
                             "Die im Log genannte Variable in den Projekteinstellungen beim Host ergänzen, dann neu bauen."),
                     command: nil),
        ErrorPattern(id: "auth",
                     needles: ["401 unauthorized", "403 forbidden", "http 401", "http 403", "status code 401", "status code 403", "permission denied (publickey)", "authentication failed", "e401", "e403"],
                     title: L("A token or key was refused (401/403)", "Ein Token oder Schlüssel wurde abgelehnt (401/403)"),
                     hint: L("A private package or API refused the build's token. Renew the token and update it at the host.",
                             "Ein privates Paket oder eine API hat das Token des Builds abgelehnt. Token erneuern und beim Host eintragen."),
                     command: nil),
        ErrorPattern(id: "module",
                     needles: ["cannot find module", "module not found", "can't resolve '", "err_module_not_found", "modulenotfounderror"],
                     title: L("A module cannot be found", "Ein Modul wird nicht gefunden"),
                     hint: L("An import points to a package or file that is not there. Check the name and its upper and lower case (macOS ignores it, the build machine does not), and that the package is in package.json.",
                             "Ein Import zeigt auf ein Paket oder eine Datei, die fehlt. Namen und Groß-/Kleinschreibung prüfen (macOS ignoriert sie, die Build-Maschine nicht) und ob das Paket in package.json steht."),
                     command: "npm install"),
        ErrorPattern(id: "typescript",
                     needles: ["error ts2", "error ts1", "error ts5", "error ts6", "error ts7", "type error:", "typescript error"],
                     title: L("A TypeScript error stops the build", "Ein TypeScript-Fehler stoppt den Build"),
                     hint: L("The type check fails. Run it locally, fix the lines it names and commit.",
                             "Die Typprüfung schlägt fehl. Sie lokal ausführen, die genannten Zeilen beheben und committen."),
                     command: "npx tsc --noEmit"),
        ErrorPattern(id: "disk",
                     needles: ["enospc", "no space left on device"],
                     title: L("The build machine is out of disk space", "Auf der Build-Maschine ist kein Platz mehr"),
                     hint: L("The build wrote more than the disk holds. Clear the build cache at the host and build again; reduce what the build downloads or writes.",
                             "Der Build hat mehr geschrieben, als auf die Platte passt. Den Build-Cache beim Host leeren und neu bauen; weniger laden oder schreiben."),
                     command: nil),
        ErrorPattern(id: "timeout",
                     needles: ["build timed out", "maximum build time", "build exceeded the", "exceeded the build time"],
                     title: L("The build took too long", "Der Build hat zu lange gedauert"),
                     hint: L("The host ended the build at its time limit. Look for a step that hangs (a download, a test that waits) and for a missing cache.",
                             "Der Host hat den Build am Zeitlimit beendet. Nach einem hängenden Schritt suchen (ein Download, ein wartender Test) und nach einem fehlenden Cache."),
                     command: nil),
        ErrorPattern(id: "prisma",
                     needles: ["prisma generate", "@prisma/client did not initialize", "prisma client could not"],
                     title: L("The Prisma client was not generated", "Der Prisma-Client wurde nicht erzeugt"),
                     hint: L("Run prisma generate as part of the build (a postinstall or build script).",
                             "prisma generate als Teil des Builds ausführen (postinstall- oder Build-Skript)."),
                     command: "npx prisma generate"),
        ErrorPattern(id: "python",
                     needles: ["resolutionimpossible", "no matching distribution found", "could not find a version that satisfies"],
                     title: L("Python packages do not fit together", "Python-Pakete passen nicht zusammen"),
                     hint: L("pip cannot find a set of versions that satisfies every requirement. Loosen a pin or set the Python version the packages support.",
                             "pip findet keine Versionen, die alle Anforderungen erfüllen. Eine Festlegung lockern oder die Python-Version setzen, die die Pakete unterstützen."),
                     command: nil),
        ErrorPattern(id: "ratelimit",
                     needles: ["429 too many requests", "status code 429", "http 429", "rate limit exceeded", "err_pnpm_fetch_429"],
                     title: L("A service answered \"too many requests\" (429)", "Ein Dienst antwortete „zu viele Anfragen“ (429)"),
                     hint: L("The registry or API limits requests. Build again in a few minutes, or use a token so the limit is yours.",
                             "Die Registry oder API begrenzt Anfragen. In ein paar Minuten neu bauen oder ein Token nutzen, damit das Limit dir gehört."),
                     command: nil),
        ErrorPattern(id: "dns",
                     needles: ["enotfound", "eai_again", "could not resolve host"],
                     title: L("A host name could not be resolved", "Ein Hostname ließ sich nicht auflösen"),
                     hint: L("The build could not reach a server by name: a typo in a URL, a private registry, or a short network failure. Check the name, then build again.",
                             "Der Build erreichte einen Server nicht per Name: ein Tippfehler in einer URL, eine private Registry oder ein kurzer Netzausfall. Den Namen prüfen, dann neu bauen."),
                     command: nil),
        ErrorPattern(id: "network-reset",
                     needles: ["econnreset", "etimedout", "esockettimedout", "socket hang up", "network timeout at", "err_socket_timeout"],
                     title: L("A download was cut off (connection reset or timed out)", "Ein Download wurde abgebrochen (Verbindung zurückgesetzt oder Zeitüberschreitung)"),
                     hint: L("The build lost its connection to a registry or server. This is usually short-lived: build again. If it keeps happening, check the registry's status or use a mirror.",
                             "Der Build hat die Verbindung zu einer Registry oder einem Server verloren. Meist ist das kurz: neu bauen. Passiert es immer wieder, den Status der Registry prüfen oder einen Mirror nutzen."),
                     command: nil),
        ErrorPattern(id: "permissions",
                     needles: ["eacces", "eperm", "operation not permitted", "permission denied, mkdir", "permission denied, open"],
                     title: L("A file or folder is not writable (EACCES/EPERM)", "Eine Datei oder ein Ordner ist nicht beschreibbar (EACCES/EPERM)"),
                     hint: L("The build may not write where it tries to. Do not install globally on the build machine; write into the project folder or a temp folder, and check that no earlier step ran as another user.",
                             "Der Build darf dort nicht schreiben, wo er es versucht. Nicht global installieren, sondern in den Projektordner oder einen Temp-Ordner schreiben, und prüfen, ob ein früherer Schritt als anderer Benutzer lief."),
                     command: nil),
        ErrorPattern(id: "node-gyp",
                     needles: ["gyp err!", "node-gyp rebuild", "gyp info it worked if it ends with ok"],
                     title: L("A native module could not be compiled (node-gyp)", "Ein natives Modul ließ sich nicht kompilieren (node-gyp)"),
                     hint: L("A package builds C/C++ code and the build machine lacks the tools or a matching Python/Node. Update the package to a version with prebuilt binaries, or match the Node version.",
                             "Ein Paket baut C/C++-Code und der Build-Maschine fehlen Werkzeuge oder ein passendes Python/Node. Das Paket auf eine Version mit vorgebauten Binärdateien aktualisieren oder die Node-Version angleichen."),
                     command: nil),
        ErrorPattern(id: "openssl-legacy",
                     needles: ["err_ossl_evp_unsupported", "digital envelope routines"],
                     title: L("An old build tool meets OpenSSL 3", "Ein altes Build-Werkzeug trifft auf OpenSSL 3"),
                     hint: L("Older webpack versions use a hash that Node 17+ no longer offers. Update webpack or the build tool; as a stopgap, set the legacy provider option for the build.",
                             "Ältere webpack-Versionen nutzen einen Hash, den Node 17+ nicht mehr anbietet. webpack oder das Build-Werkzeug aktualisieren; zur Not die Legacy-Option für den Build setzen."),
                     command: "NODE_OPTIONS=--openssl-legacy-provider"),
        ErrorPattern(id: "next-page-data",
                     needles: ["failed to collect page data", "dynamic server usage", "error occurred prerendering page", "export encountered errors"],
                     title: L("Next.js failed while preparing pages", "Next.js ist beim Vorbereiten der Seiten gescheitert"),
                     hint: L("A page failed while the build rendered it ahead of time: code that reads cookies, headers or a database at build time, or a missing variable. Mark the page as dynamic or fix what it reads; the log names the page.",
                             "Eine Seite ist beim Vorab-Rendern im Build gescheitert: Code, der beim Build Cookies, Header oder eine Datenbank liest, oder eine fehlende Variable. Die Seite als dynamisch markieren oder beheben, was sie liest; das Log nennt die Seite."),
                     command: nil),
        ErrorPattern(id: "docker-solve",
                     needles: ["failed to solve", "did not complete successfully"],
                     title: L("A Docker build step failed", "Ein Docker-Build-Schritt ist fehlgeschlagen"),
                     hint: L("One RUN, COPY or FROM line of the Dockerfile failed. The lines above \"failed to solve\" show the command and its output; reproduce it with docker build locally.",
                             "Eine RUN-, COPY- oder FROM-Zeile des Dockerfiles ist fehlgeschlagen. Die Zeilen über „failed to solve“ zeigen Befehl und Ausgabe; lokal mit docker build nachstellen."),
                     command: "docker build ."),
        ErrorPattern(id: "go-build",
                     needles: ["no required module provides package", "imported and not used", "declared and not used", "go: updates to go.mod needed", "missing go.sum entry"],
                     title: L("The Go build failed", "Der Go-Build ist fehlgeschlagen"),
                     hint: L("A package is missing from go.mod or code has an unused import or variable. Tidy the modules locally and commit go.mod and go.sum.",
                             "Ein Paket fehlt in go.mod oder der Code hat einen ungenutzten Import oder eine ungenutzte Variable. Die Module lokal aufräumen und go.mod sowie go.sum committen."),
                     command: "go mod tidy"),
        ErrorPattern(id: "rust-build",
                     needles: ["error[e0", "could not compile `", "error: could not compile"],
                     title: L("The Rust build failed", "Der Rust-Build ist fehlgeschlagen"),
                     hint: L("rustc reports an error in the code. The error code (E0…) names the cause: run cargo build locally with the same toolchain and fix the lines it shows.",
                             "rustc meldet einen Fehler im Code. Der Fehlercode (E0…) nennt die Ursache: cargo build lokal mit derselben Toolchain ausführen und die genannten Zeilen beheben."),
                     command: "cargo build --locked"),
        ErrorPattern(id: "jvm-build",
                     needles: ["could not resolve all files for configuration", "execution failed for task", "compilation failure", "failed to execute goal"],
                     title: L("The Gradle or Maven build failed", "Der Gradle- oder Maven-Build ist fehlgeschlagen"),
                     hint: L("A task or compile step failed. The first error under \"What went wrong\" (Gradle) or \"COMPILATION ERROR\" (Maven) is the cause; a failing dependency download points to a repository or credentials.",
                             "Ein Task oder Compile-Schritt ist gescheitert. Der erste Fehler unter „What went wrong“ (Gradle) oder „COMPILATION ERROR“ (Maven) ist die Ursache; ein scheiternder Abhängigkeits-Download deutet auf Repository oder Zugangsdaten."),
                     command: nil),
        ErrorPattern(id: "output-dir",
                     needles: ["no output directory named"],
                     title: L("The output folder is missing", "Der Ausgabeordner fehlt"),
                     hint: L("The build finished but did not write the folder the host expects. Set the Output Directory in the project's settings to where the build writes.",
                             "Der Build lief durch, hat aber den erwarteten Ordner nicht geschrieben. In den Projekteinstellungen das Output Directory auf den Ordner setzen, in den der Build schreibt."),
                     command: nil),
        ErrorPattern(id: "function-size",
                     needles: ["unzipped maximum size", "exceeds 250 mb"],
                     title: L("A function is too large", "Eine Funktion ist zu groß"),
                     hint: L("A serverless function with its files is over the host's size limit. Leave large files and packages out of it.",
                             "Eine Serverless-Funktion liegt mit ihren Dateien über der Größengrenze des Hosts. Große Dateien und Pakete herauslassen."),
                     command: nil),
        ErrorPattern(id: "bundle-budget",
                     needles: ["exceeded maximum budget", "exceeds the budget", "bundle budget", "bundle size limit", "size limit has exceeded", "exceeds the size limit of the bundle"],
                     title: L("The bundle is over its size budget", "Das Bundle ist größer als sein Budget"),
                     hint: L("The log names the size and the limit. Look at what grew since the last green build (a new package, an import of a whole library) and split or remove it.",
                             "Das Log nennt Größe und Grenze. Nachsehen, was seit dem letzten grünen Build gewachsen ist (neues Paket, Import einer ganzen Bibliothek), und aufteilen oder entfernen."),
                     command: nil),
        ErrorPattern(id: "command-not-found",
                     needles: ["command not found"],
                     title: L("A command is missing", "Ein Befehl fehlt"),
                     hint: L("The build calls a program that is not installed on the build machine. Add its package to package.json, or change the build or start command.",
                             "Der Build ruft ein Programm auf, das auf der Build-Maschine nicht installiert ist. Das Paket in package.json ergänzen oder den Build- bzw. Startbefehl ändern."),
                     command: nil),
        // Last: any more specific cause above wins over "the command failed".
        ErrorPattern(id: "render-exit",
                     needles: ["exited with status 1", "exited with status 127", "exit status 1"],
                     title: L("The start command exited", "Der Startbefehl hat sich beendet"),
                     hint: L("The app stopped right after it started. The lines above this message say why; often a missing environment variable or a failed import.",
                             "Die App hat sich gleich nach dem Start beendet. Die Zeilen darüber sagen warum; oft fehlt eine Umgebungsvariable oder ein Import schlägt fehl."),
                     command: nil),
        ErrorPattern(id: "build-exit",
                     needles: ["exited with 1"],
                     title: L("The build command failed", "Der Build-Befehl ist fehlgeschlagen"),
                     hint: L("The build command ended with an error. The lines above this message in the log say why.",
                             "Der Build-Befehl ist mit einem Fehler beendet worden. Die Zeilen darüber im Log sagen warum."),
                     command: nil),
    ]

    /// Phrases that count only as a whole word: "oom" is not inside "room", "status 1" not inside "status 137".
    static let wholeWords: Set<String> = ["oom", "env var", "e401", "e403", "enospc",
                                          "exited with status 1", "exited with status 127", "exit status 1", "exited with 1",
                                          "eacces", "eperm"]
    /// "The command failed": says nothing beside a more specific cause.
    private static let generic: Set<String> = ["render-exit", "build-exit"]
    /// Only for Render's logs.
    private static let renderOnly: Set<String> = ["render-port", "render-health", "render-exit"]

    /// The first known pattern in a log or error text; nil when none matches.
    static func match(_ text: String, platform: String? = nil) -> ErrorPattern? {
        matches(text, platform: platform, limit: 1).first
    }

    /// Up to `limit` causes in one text, the most specific first. `platform` ("vercel", "render"):
    /// leaves out what belongs to another host; nil checks every pattern.
    static func matches(_ text: String, platform: String? = nil, limit: Int = 2) -> [ErrorPattern] {
        let t = text.lowercased()
        var found: [ErrorPattern] = []
        guard !t.isEmpty else { return found }
        for p in custom() + all {
            if found.count >= limit { break }
            if let platform, platform != "render", renderOnly.contains(p.id) { continue }
            if !found.isEmpty, generic.contains(p.id) { continue }
            if p.needles.contains(where: { wholeWords.contains($0) ? wordMatch(t, $0) : t.contains($0) }) { found.append(p) }
        }
        return found
    }

    private static func wordMatch(_ text: String, _ word: String) -> Bool {
        var from = text.startIndex
        while let r = text.range(of: word, range: from..<text.endIndex) {
            let before = r.lowerBound == text.startIndex ? " " : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? " " : text[r.upperBound]
            if !before.isLetter && !before.isNumber && !after.isLetter && !after.isNumber { return true }
            from = r.upperBound
        }
        return false
    }

    // MARK: Patterns the person saved (kept on this Mac)

    static let customKey = "customErrorPatterns"
    struct Saved: Codable, Equatable { let needle: String; let title: String; let command: String }

    static func saved(_ d: UserDefaults = .standard) -> [Saved] {
        d.data(forKey: customKey).flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
    }
    static func custom(_ d: UserDefaults = .standard) -> [ErrorPattern] {
        saved(d).map { ErrorPattern(id: "custom-" + $0.needle, needles: [$0.needle], title: $0.title,
                                    hint: L("Your saved pattern.", "Dein gemerktes Muster."), command: $0.command.isEmpty ? nil : $0.command) }
    }
    /// A newer pattern with the same text replaces the older one. False when there is nothing to match or to show.
    @discardableResult
    static func remember(needle: String, title: String, command: String, _ d: UserDefaults = .standard) -> Bool {
        let n = needle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n.count >= 4, !t.isEmpty else { return false }
        let list = [Saved(needle: n, title: t, command: command.trimmingCharacters(in: .whitespacesAndNewlines))] + saved(d).filter { $0.needle != n }
        if let data = try? JSONEncoder().encode(Array(list.prefix(100))) { d.set(data, forKey: customKey) }
        return true
    }
    static func forget(_ id: String, _ d: UserDefaults = .standard) {
        let list = saved(d).filter { "custom-" + $0.needle != id }
        if let data = try? JSONEncoder().encode(list) { d.set(data, forKey: customKey) }
    }

    // MARK: Grouping

    struct Group: Equatable {
        let pattern: ErrorPattern
        let projects: [String]
    }

    /// Failed builds by cause: only causes that hit at least `minimum` projects, the biggest group first.
    static func group(_ causes: [(project: String, cause: String)], minimum: Int = 2) -> [Group] {
        var byCause: [String: [String]] = [:]
        for c in causes where !(byCause[c.cause]?.contains(c.project) ?? false) { byCause[c.cause, default: []].append(c.project) }
        let known = custom() + all   // once, not once per cause: custom() decodes the saved patterns
        return byCause.compactMap { id, names in
            guard names.count >= minimum, let p = known.first(where: { $0.id == id }) else { return nil }
            return Group(pattern: p, projects: names.sorted())
        }.sorted { $0.projects.count != $1.projects.count ? $0.projects.count > $1.projects.count : $0.pattern.id < $1.pattern.id }
    }

    /// The text for "Copy": the fix and the projects it concerns.
    static func summary(_ g: Group) -> String {
        var out = g.pattern.title + "\n" + g.pattern.hint
        if let c = g.pattern.command { out += "\n" + c }
        return out + "\n" + g.projects.joined(separator: ", ")
    }
}

/// The causes of failed builds seen in logs on this Mac, so failures can be grouped across projects.
/// Kept 14 days. `forget` drops a project sooner; the app does not call it yet.
enum FailureCauses {
    static let key = "failureCauses"
    static let keepDays = 14.0
    struct Entry: Codable, Equatable { let cause: String; let at: Double }
    /// "vercel/shop": a frontend on one host and a service of the same name on another are two projects.
    static func key(platform: String, name: String) -> String { platform + "/" + name }
    /// The name part of a key, for the screen.
    static func name(of key: String) -> String { key.split(separator: "/", maxSplits: 1).last.map(String.init) ?? key }

    static func load(_ d: UserDefaults = .standard) -> [String: Entry] {
        guard let data = d.data(forKey: key), let m = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return m
    }
    static func record(project: String, cause: String, now: Date = Date(), _ d: UserDefaults = .standard) {
        var m = load(d)
        m[project] = Entry(cause: cause, at: now.timeIntervalSince1970)
        save(prune(m, now: now), d)
    }
    static func forget(project: String, _ d: UserDefaults = .standard) {
        var m = load(d)
        guard m.removeValue(forKey: project) != nil else { return }
        save(m, d)
    }
    static func prune(_ m: [String: Entry], now: Date) -> [String: Entry] {
        let limit = now.timeIntervalSince1970 - keepDays * 86400
        return m.filter { $0.value.at >= limit }
    }
    private static func save(_ m: [String: Entry], _ d: UserDefaults) {
        if let data = try? JSONEncoder().encode(m) { d.set(data, forKey: key) }
    }
    /// The causes of the projects that fail right now.
    static func current(failed: [String], _ d: UserDefaults = .standard, now: Date = Date()) -> [(project: String, cause: String)] {
        let m = prune(load(d), now: now)
        return failed.compactMap { n in m[n].map { (n, $0.cause) } }
    }
}

/// Under a failed build's log: what the known patterns mean, the fix and a copy button.
struct ErrorHintCard: View {
    let log: String
    let project: String
    /// The last log looked at: `body` runs often, and a log can be megabytes.
    @MainActor private static var seen: (project: String, log: String, hits: [ErrorPattern])?
    @State private var saving = false
    @State private var needle = ""
    @State private var title = ""
    @State private var command = ""
    /// When this error was first seen on this Mac, if that was a day ago or more.
    @State private var firstSeen: Date?
    /// The log's first error line, secrets masked: it goes to `deploys recurring` on a command line.
    @State private var errorLine = ""

    private func lookUp() {
        let lines = log.components(separatedBy: "\n").map { LogTools.clean($0) }
        guard let i = LogTools.firstErrorLine(lines) else { firstSeen = nil; errorLine = ""; return }
        errorLine = LogTools.maskSecrets(lines[i])
        let signature = LogGroups.signature(lines[i])
        let at = LogFirstSeen.record([signature])[signature]
        firstSeen = at.flatMap { Date().timeIntervalSince($0) >= 86400 ? $0 : nil }
    }

    @MainActor private var hits: [ErrorPattern] {
        if let s = Self.seen, s.project == project, s.log == log { return s.hits }
        let platform = project.contains("/") ? project.split(separator: "/").first.map(String.init) : nil
        let hits = ErrorPatterns.matches(log, platform: platform)
        Self.seen = (project, log, hits)
        return hits
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let at = firstSeen {
                let days = Int(Date().timeIntervalSince(at) / 86400)
                Text(days == 1 ? L("Same error as 1 day ago (\(uiDate(at)))", "Gleicher Fehler wie vor 1 Tag (\(uiDate(at)))")
                               : L("Same error as \(days) days ago (\(uiDate(at)))", "Gleicher Fehler wie vor \(days) Tagen (\(uiDate(at)))"))
                    .font(.caption).foregroundStyle(Color.warningText).padding(.horizontal, 12).padding(.top, 4)
            }
            EarlierFixLine(project: project, line: errorLine)
            card
        }
        .task(id: project + "|" + String(log.hashValue)) { lookUp() }
    }

    @ViewBuilder private var card: some View {
        let found = hits
        if let first = found.first {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(found, id: \.id) { p in hint(p) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .onAppear { FailureCauses.record(project: project, cause: first.id) }
        } else {
            Button(L("Remember as pattern …", "Als Muster merken …")) {
                // No cut per line: the suggestion must stand in the log as it is, so it can be found again.
                let lines = log.components(separatedBy: "\n").map { LogTools.clean($0, max: .max) }
                needle = LogTools.firstErrorLine(lines).map { LogTools.suggestion(lines[$0]) } ?? ""
                title = ""; command = ""; saving = true
            }
            .buttonStyle(.link).font(.caption).padding(.horizontal, 12).padding(.vertical, 4)
            .popover(isPresented: $saving) { form }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("When a log contains this text:", "Wenn ein Log diesen Text enthält:")).font(.caption)
            TextField(L("Text from the log", "Text aus dem Log"), text: $needle)
            TextField(L("What it means", "Was es bedeutet"), text: $title)
            TextField(L("Command that fixes it (optional)", "Befehl, der es behebt (optional)"), text: $command)
            HStack {
                Spacer()
                if !LogTools.occurs(needle, in: log) {
                    Text(L("This text is not in the log, so it will not match.", "Dieser Text steht nicht im Log, er wird also nichts finden."))
                        .font(.caption).foregroundStyle(Color.warningText)
                }
                Button(L("Save", "Speichern")) {
                    if ErrorPatterns.remember(needle: needle, title: title, command: command) { Self.seen = nil; saving = false }
                }
                .disabled(needle.trimmingCharacters(in: .whitespaces).count < 4 || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder).padding(12).frame(width: 380)
    }

    private func hint(_ p: ErrorPattern) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill").foregroundStyle(Color.warningText).accessibilityHidden(true)
                Text(p.title).font(.callout.weight(.semibold))
                if p.id.hasPrefix("custom-") {
                    Spacer()
                    Button(L("Forget", "Vergessen")) { ErrorPatterns.forget(p.id); Self.seen = nil }.buttonStyle(.link).font(.caption)
                }
            }
            Text(p.hint).font(.callout).foregroundStyle(.secondary)
            if let c = p.command {
                HStack {
                    Text(c).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                    Spacer()
                    CopyButton(title: L("Copy", "Kopieren")) { c }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "3 projects fail for the same reason", in Settings → Platforms.
struct FailureGroupsCard: View {
    @ObservedObject var store: Store
    var body: some View {
        let failed = store.items.values.flatMap { $0 }.filter(\.failed).map { FailureCauses.key(platform: $0.platform.cli, name: $0.name) }
        let groups = ErrorPatterns.group(FailureCauses.current(failed: failed))
        if !groups.isEmpty {
            Section(L("Failed builds with the same cause", "Fehlgeschlagene Builds mit gleicher Ursache")) {
                ForEach(groups, id: \.pattern.id) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("\(g.projects.count) projects: ", "\(g.projects.count) Projekte: ") + g.pattern.title).font(.callout.weight(.semibold))
                        Text(g.projects.map { Demo.mask(FailureCauses.name(of: $0)) }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        Text(g.pattern.hint).font(.caption)
                        HStack {
                            if let c = g.pattern.command { Text(c).font(.caption.monospaced()).textSelection(.enabled) }
                            Spacer()
                            Button(L("One fix session …", "Eine Fix-Sitzung …")) { ClaudeOpen.open(prompt: ClaudeQuestions.fixGroup(g)) }
                                .buttonStyle(.borderless)
                                .help(L("Opens Claude with one prepared prompt for all these projects. Nothing is sent until you send it.", "Öffnet Claude mit einem vorbereiteten Auftrag für alle diese Projekte. Gesendet wird erst, wenn du es abschickst."))
                            CopyButton(title: L("Copy fix", "Fix kopieren")) { ErrorPatterns.summary(g) }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
