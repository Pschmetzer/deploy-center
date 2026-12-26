import Charts
import SwiftUI

/// `deploys disk --json`: where the disk space goes, per category.
struct DiskReport: Decodable {
    struct Category: Decodable, Identifiable {
        let id: String
        let kb: Int
        let action: String
        let timedOut: Bool?
        let stale: Bool?
        let freeableKB: Int?
        struct Part: Decodable { let name: String }
        let parts: [Part]?
    }
    let freeKB: Int
    let diskKB: Int
    let usedKB: Int
    let autoKB: Int?
    let unassignedKB: Int?
    let cached: Bool?
    let ageSec: Int?
    let categories: [Category]
}

/// `deploys disk history --json`: the free space once an hour (lib/diskhistory.sh), GB/day over the last 7 days and the
/// days until full at that rate (nil while the free space grows or with too little data).
struct DiskHistory: Decodable {
    struct Point: Decodable, Identifiable {
        let time: Int
        let freeKB: Int
        var id: Int { time }
        var date: Date { Date(timeIntervalSince1970: Double(time)) }
        var gb: Double { DiskText.gigabytes(freeKB) }
    }
    let points: [Point]
    let freeKB: Int?
    let gbPerDay: Double?
    let daysUntilFull: Int?
}

/// `deploys disk free --json`: the plan (without --yes) or the result (with --yes).
struct DiskFreeResult: Decodable {
    struct Step: Decodable, Identifiable { let id: String; let kb: Int?; let what: String?; let status: String?; var sizeUnknown: Bool? = nil }
    let deleted: Bool
    let freeKB: Int?
    let estimateKB: Int?
    let freedKB: Int?
    let failed: Int?
    let steps: [Step]
    /// KB moved to the Trash (installers, app leftovers, archives, backups): free only once the Trash is emptied.
    let trashedKB: Int?
}

/// Pure rules around the disk: warning levels, plan age, log text, trash and Docker volume choices.
enum DiskRules {
    /// What a recalculated plan says differently from the old one ("Estimate: 4.1 GB before, 3.2 GB now. New: Logs."), or nil when it is the same.
    static func planChange(old: DiskFreeResult?, new: DiskFreeResult?) -> String? {
        guard let old, let new else { return nil }
        var parts: [String] = []
        let a = old.estimateKB ?? 0, b = new.estimateKB ?? 0
        if a != b { parts.append(L("Estimate: \(DiskText.gb(a)) before, \(DiskText.gb(b)) now.", "Schätzung: vorher \(DiskText.gb(a)), jetzt \(DiskText.gb(b)).")) }
        let was = Set(old.steps.map(\.id)), now = Set(new.steps.map(\.id))
        let added = new.steps.map(\.id).filter { !was.contains($0) }, gone = old.steps.map(\.id).filter { !now.contains($0) }
        if !added.isEmpty { parts.append(L("New: ", "Neu: ") + added.map { DiskText.name($0) }.joined(separator: ", ") + ".") }
        if !gone.isEmpty { parts.append(L("No longer in it: ", "Nicht mehr dabei: ") + gone.map { DiskText.name($0) }.joined(separator: ", ") + ".") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    enum Level { case ok, low, critical }

    /// Critical: under 15 GB or 5 % of the disk (whichever is more), or full within 3 days. Low: under 40 GB or 12 %,
    /// or full within 14 days. A big disk is not "low" at 41 GB, a small one is not "ok" at 30 GB.
    static func level(freeGB: Double, totalGB: Double, daysUntilFull: Int?) -> Level {
        let crit = max(15, totalGB * 0.05), low = max(40, totalGB * 0.12)
        if freeGB < crit || (daysUntilFull.map { $0 <= 3 } ?? false) { return .critical }
        if freeGB < low || (daysUntilFull.map { $0 <= 14 } ?? false) { return .low }
        return .ok
    }

    /// A plan older than this is calculated again before it is carried out (files come and go).
    static let planMaxAge: TimeInterval = 120
    static func planStale(_ at: Date?, now: Date = Date()) -> Bool { at.map { now.timeIntervalSince($0) > planMaxAge } ?? true }

    /// "Docker is not reachable" instead of a silent gap: the line shown for a check that failed.
    static func checkError(_ id: String, _ error: String) -> String {
        let low = error.lowercased()
        if id == "docker-volumes" || id == "docker", low.contains("docker") || low.contains("daemon") || low.contains("socket") || low.contains("connect") {
            return L("Docker is not reachable (is it running?)", "Docker nicht erreichbar (läuft es?)")
        }
        let first = error.split(separator: "\n").first.map(String.init) ?? error
        return String(first.prefix(120))
    }

    /// The result as text for the clipboard: one line per step with its status.
    static func logText(_ r: DiskFreeResult, at: Date = Date()) -> String {
        var lines = ["Deploy Center disk run \(ISO8601DateFormatter().string(from: at))"]
        for s in r.steps {
            lines.append("\(s.id)\t\(s.status ?? "-")\t\(DiskText.gb(s.kb ?? 0))\t\(s.what ?? "")")
        }
        lines.append("freed \(DiskText.gb(r.freedKB ?? 0)), failed \(r.failed ?? 0), free now \(DiskText.gb(r.freeKB ?? 0))")
        return lines.joined(separator: "\n")
    }

    /// `du -sk a b c`: "<kb>\t<path>" per line.
    static func duSizes(_ out: String) -> [String: Int] {
        var d: [String: Int] = [:]
        for line in out.split(separator: "\n") {
            let f = line.split(separator: "\t", maxSplits: 1)
            if f.count == 2, let kb = Int(f[0].trimmingCharacters(in: .whitespaces)) { d[String(f[1])] = kb }
        }
        return d
    }

    /// `kb` is nil when `du` gave no size (it ran out of time, or could not read the item).
    struct TrashItem: Equatable { let name: String; let kb: Int?; let modified: Date }

    /// The five biggest, and everything younger than 7 days (it may still be wanted).
    static func trashView(_ items: [TrashItem], now: Date = Date()) -> (biggest: [TrashItem], recent: [TrashItem]) {
        // Unmeasured ones come first: any of them may be the biggest.
        (Array(items.sorted { ($0.kb ?? .max) > ($1.kb ?? .max) }.prefix(5)),
         items.filter { now.timeIntervalSince($0.modified) < 7 * 86400 }.sorted { $0.modified > $1.modified })
    }

    /// Typing the volume's name (or "DELETE" for all) is the confirmation for data that cannot come back.
    static func typedConfirmOK(_ typed: String, expected: String) -> Bool {
        !expected.isEmpty && typed.trimmingCharacters(in: .whitespaces) == expected
    }
}

enum DiskText {
    /// A number with a fixed count of decimals, written as the app's language writes it ("1,234.5" / "1.234,5").
    static func number(_ v: Double, decimals: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(decimals)).locale(uiLocale))
    }
    /// Sizes count like the Finder: 1 GB is 1,000,000,000 bytes. The CLI counts in KiB.
    static func gigabytes(_ kb: Int) -> Double { Double(kb) * 1024 / 1e9 }
    static func gb(_ kb: Int) -> String { number(gigabytes(kb)) + " GB" }
    static func gb(bytes: Int64, decimals: Int = 1) -> String { number(Double(bytes) / 1e9, decimals: decimals) + " GB" }
    /// Megabytes under `gbFrom` GB (decimal), else gigabytes.
    static func size(_ kb: Int, gbFrom: Double = 1) -> String {
        gigabytes(kb) < gbFrom ? number(Double(kb) * 1024 / 1e6, decimals: 0) + " MB" : gb(kb)
    }

    /// A size `du` could not measure in time (the CLI's `sizeUnknown`): never shown as 0.
    static var unknown: String { L("unknown", "unbekannt") }

    /// The size of a category row; a number from a measurement that ran out of time says so in words.
    static func measured(_ kb: Int, timedOut: Bool, stale: Bool) -> String {
        guard timedOut else { return gb(kb) }
        if kb == 0 && !stale { return unknown }
        return stale ? gb(kb) + L(" (old)", " (alt)") : L("at least \(gb(kb))", "mind. \(gb(kb))")
    }

    static func name(_ id: String) -> String {
        switch id {
        case "worktrees": return L("Build folders in old worktrees", "Build-Ordner alter Worktrees")
        case "docker": return L("Docker", "Docker")
        case "npm": return L("npm cache", "npm-Cache")
        case "pnpm": return L("pnpm store", "pnpm-Speicher")
        case "yarn": return L("Yarn cache", "Yarn-Cache")
        case "brew": return L("Homebrew cache", "Homebrew-Cache")
        case "bun": return L("bun cache", "bun-Cache")
        case "pip": return L("pip cache", "pip-Cache")
        case "xcode": return L("Xcode DerivedData", "Xcode DerivedData")
        case "simulators": return L("iOS simulators", "iOS-Simulatoren")
        case "caches": return L("Other app caches", "Andere App-Caches")
        case "trash": return L("Trash", "Papierkorb")
        case "claude-projects": return L("Claude Code transcripts", "Claude-Code-Verläufe")
        case "claude-app": return L("Claude app folders", "Ordner der Claude-App")
        case "huggingface": return L("Downloaded models", "Heruntergeladene Modelle")
        case "tmp": return L("Temporary files", "Temporäre Dateien")
        case "dotcache": return L("Other tool caches (.cache)", "Andere Tool-Caches (.cache)")
        case "applications": return L("Apps", "Programme")
        case "library": return L("System library", "System-Library")
        case "snapshots": return L("Local snapshots", "Lokale Snapshots")
        case "clean": return L("Old worktrees and Docker build cache", "Alte Worktrees und Docker-Build-Cache")
        case "worktrees-done": return L("Finished Claude worktrees", "Fertige Claude-Worktrees")
        case "worktrees-old": return L("Unused Claude worktrees", "Ungenutzte Claude-Worktrees")
        case "wt-deps": return L("node_modules of Claude worktrees as clones", "node_modules von Claude-Worktrees als Klone")
        case "own-temp": return L("Deploy Center's leftover temp folders", "Liegen gebliebene Temp-Ordner von Deploy Center")
        case "node-cache": return L("Node compile cache", "Compile-Cache von Node")
        case "scan-mirrors": return L("Old scan copies of repositories", "Alte Scan-Kopien von Repos")
        case "worktrees-merged": return L("Merged project folders (worktrees)", "Gemergte Projektordner (Worktrees)")
        case "git-repack": return L("Git history packed several times", "Mehrfach gepackte Git-Historie")
        case "sim-runtimes": return L("Older simulator runtimes", "Ältere Simulator-Runtimes")
        case "docker-volumes": return L("Unused Docker volumes", "Ungenutzte Docker-Volumes")
        case "hf-old": return L("Old model revisions (Hugging Face)", "Alte Modell-Revisionen (Hugging Face)")
        case "installers": return L("Old installers (.dmg, .pkg)", "Alte Installer (.dmg, .pkg)")
        case "app-leftovers": return L("Leftovers of removed apps", "Reste gelöschter Apps")
        case "mail-downloads": return L("Opened Mail attachments", "Geöffnete Mail-Anhänge")
        case "ios-leftovers": return L("iOS device support and updates", "iOS-Gerätesupport und -Updates")
        case "xcode-archives": return L("Old Xcode archives", "Alte Xcode-Archive")
        case "ios-backups": return L("iPhone and iPad backups", "iPhone- und iPad-Backups")
        case "logs": return L("Old logs and crash reports", "Alte Logs und Absturzberichte")
        case "ai-models": return L("Local AI models", "Lokale KI-Modelle")
        case "media-caches": return L("Render files and previews (Final Cut Pro, Lightroom)", "Render-Dateien und Vorschauen (Final Cut Pro, Lightroom)")
        case "dev-caches": return L("Developer caches (Gradle, Cargo, Go, Swift, Xcode)", "Entwickler-Caches (Gradle, Cargo, Go, Swift, Xcode)")
        case "android-avds": return L("Android virtual devices", "Virtuelle Android-Geräte")
        case "derived-data": return L("Xcode DerivedData by project", "Xcode DerivedData je Projekt")
        case "dedupe": return L("Identical files in node_modules and worktrees", "Gleiche Dateien in node_modules und Worktrees")
        case "compress": return L("Projects untouched for 30 days (compress)", "Seit 30 Tagen unberührte Projekte (komprimieren)")
        case "archive-projects": return L("Projects untouched for 60 days, all pushed (archive)", "Seit 60 Tagen unberührte, ganz gepushte Projekte (archivieren)")
        case "worktrees-idle": return L("Unused project folders (worktrees)", "Ungenutzte Projektordner (Worktrees)")
        case "repo-copies": return L("Extra clones of a repository", "Zusätzliche Klone eines Repos")
        case "app-copies": return L("Folders of old app copies", "Ordner mit alten App-Kopien")
        case "deps": return L("node_modules of idle projects", "node_modules ruhender Projekte")
        case "scratch-dirs": return L("Your old scratch folders", "Deine alten Arbeitsordner (Cache)")
        case "transcripts": return L("Old Claude Code transcripts", "Alte Claude-Code-Verläufe")
        default: return id
        }
    }

    /// What a step of `disk free` takes, for the question before it, in the app's language. The script's `what` is
    /// English: only its numbers are taken over; a step the app does not know shows it as it is.
    static func stepWhat(_ id: String, _ what: String?) -> String {
        let text = what ?? ""
        func number(_ unit: String) -> String? { text.range(of: "[0-9]+(?= \(unit))", options: .regularExpression).map { String(text[$0]) } }
        /// " (12 folders)", or nothing when the script names no number.
        func count(_ unit: String, _ en: String, _ de: String) -> String { number(unit).map { L(" (\($0) \(en))", " (\($0) \(de))") } ?? "" }
        let days = number("days")
        let older = days.map { L("\($0) days", "\($0) Tagen") } ?? L("the set days", "den eingestellten Tagen")
        switch id {
        case "clean": return L("Build folders of old worktrees, merged worktrees without changes (branches stay), Docker's build cache older than 3 days and dangling images.",
                               "Build-Ordner alter Worktrees, gemergte Worktrees ohne Änderungen (Branches bleiben), Dockers Build-Cache älter als 3 Tage und hängende Images.")
        case "npm": return L("npm's download cache. Packages are downloaded again when needed.", "Der Download-Cache von npm. Pakete werden bei Bedarf neu geladen.")
        case "pnpm": return L("Packages in the pnpm store that no project uses any more (up to the size shown).", "Pakete im pnpm-Speicher, die kein Projekt mehr nutzt (höchstens die angezeigte Größe).")
        case "yarn": return L("Yarn's global download cache. A project's own cache stays.", "Der globale Download-Cache von Yarn. Der eigene Cache eines Projekts bleibt.")
        case "brew": return L("Old Homebrew downloads and versions (brew cleanup -s).", "Alte Downloads und Versionen von Homebrew (brew cleanup -s).")
        case "xcode": return L("Xcode DerivedData older than 7 days; the next build makes it again.", "Xcode DerivedData älter als 7 Tage; der nächste Build legt sie neu an.") + count("folders", "folders", "Ordner")
        case "tmp":
            if text.contains("lsof failed") { return L("Temporary files stay: which ones are in use could not be checked.", "Temporäre Dateien bleiben: Welche in Benutzung sind, ließ sich nicht prüfen.") }
            return L("Temporary files older than 3 days that no program uses.", "Temporäre Dateien älter als 3 Tage, die kein Programm nutzt.") + count("entries", "entries", "Einträge")
        case "own-temp": return L("Temporary folders Deploy Center left behind.", "Temporäre Ordner, die Deploy Center liegen gelassen hat.")
        case "node-cache": return L("Entries of Node's compile cache unused for a day.", "Einträge im Compile-Cache von Node, die einen Tag nicht benutzt wurden.")
        case "scan-mirrors": return L("Scan copies of repositories not fetched for 14 days; cloned again when needed.", "Scan-Kopien von Repos, die 14 Tage nicht geholt wurden; sie werden bei Bedarf neu geklont.")
        case "scratch-dirs": return L("Your scratch folders (scratchDirs) unused for \(older).", "Deine Arbeitsordner (scratchDirs), seit \(older) unbenutzt.") + count("folders", "folders", "Ordner")
        case "deps": return L("node_modules and build output of projects unchanged for \(older). npm install or the next build brings them back.",
                              "node_modules und Build-Ausgaben von Projekten, seit \(older) unverändert. npm install oder der nächste Build bringt sie zurück.") + count("folders", "folders", "Ordner")
        case "worktrees-old": return L("Claude worktrees unused for \(older) and held by no open session. Changes are backed up first; branches stay.",
                                       "Claude-Worktrees, seit \(older) unbenutzt und von keiner offenen Session gehalten. Änderungen werden vorher gesichert; Branches bleiben.")
        case "worktrees-done": return L("Finished Claude worktrees: PR merged on GitHub, no changes, not in use. Branches stay.",
                                        "Fertige Claude-Worktrees: PR auf GitHub gemergt, keine Änderungen, nicht in Benutzung. Branches bleiben.") + count("folders", "folders", "Ordner")
        case "transcripts": return L("Claude Code transcripts older than \(older). Kept packed for 7 days, then those sessions can no longer be resumed.",
                                     "Claude-Code-Verläufe, älter als \(older). Sie bleiben 7 Tage gepackt erhalten, danach lassen sich diese Sessions nicht mehr fortsetzen.") + count("sessions", "sessions", "Sessions")
        case "simulators": return L("Unavailable iOS simulators and Xcode's test devices (not while Xcode runs).", "Nicht verfügbare iOS-Simulatoren und Xcodes Testgeräte (nicht, solange Xcode läuft).")
        case "wt-deps":
            if text.contains("moved aside") { return L("node_modules that a stopped run had moved aside go back into their worktrees.", "node_modules, die ein abgebrochener Lauf beiseitegelegt hat, kommen in ihre Worktrees zurück.") }
            return L("node_modules of Claude worktrees become APFS clones of the main checkout's (same lockfile); every file stays.",
                     "node_modules von Claude-Worktrees werden APFS-Klone derer im Haupt-Checkout (gleiche Lockdatei); jede Datei bleibt.") + count("worktrees", "worktrees", "Worktrees")
        default: return text
        }
    }

    /// ", 1 step failed: npm cache": how many and which, empty when all went.
    static func failedSteps(_ r: DiskFreeResult) -> String {
        let n = r.failed ?? 0
        guard n > 0 else { return "" }
        let names = r.steps.filter { $0.status == "failed" }.map { name($0.id) }.joined(separator: ", ")
        return (n == 1 ? L(", 1 step failed", ", 1 Schritt fehlgeschlagen") : L(", \(n) steps failed", ", \(n) Schritte fehlgeschlagen"))
            + (names.isEmpty ? "" : ": " + names)
    }

    /// Categories with their own delete button (`deploys disk clear <id>`).
    static let clearable: Set<String> = ["docker", "caches", "pip", "bun", "trash", "worktrees-merged", "worktrees-idle", "git-repack", "sim-runtimes", "docker-volumes", "dedupe", "compress", "archive-projects", "hf-old", "installers", "app-leftovers", "mail-downloads", "ios-leftovers", "xcode-archives", "logs", "media-caches", "repo-copies", "app-copies", "dev-caches"]
    /// Ids that are only listed (`deploys disk clear <id> --json`): a "Show …" button opens the list (DiskListSheet).
    static let listed: Set<String> = ["ios-backups", "ai-models", "android-avds", "derived-data"]
    /// Ids that move to the Trash instead of deleting.
    static let toTrash: Set<String> = ["installers", "app-leftovers", "xcode-archives", "ios-backups"]
    /// Clear ids that change no file a program sees (they share or compress blocks): their button does not say "Delete".
    static let keepsFiles: Set<String> = ["dedupe", "compress", "git-repack"]
    static func clearButton(_ id: String) -> String {
        if id == "git-repack" { return L("Compact …", "Verdichten …") }
        if id == "docker" { return L("Delete all unused …", "Alles Ungenutzte …") }
        if id == "compress" { return L("Compress …", "Komprimieren …") }
        if id == "archive-projects" { return L("Archive …", "Archivieren …") }
        if toTrash.contains(id) { return L("To the Trash …", "In den Papierkorb …") }
        return keepsFiles.contains(id) ? L("Share copies …", "Kopien teilen …") : L("Delete …", "Löschen …")
    }
    static func clearTitle(_ id: String) -> String {
        if id == "git-repack" { return L("Compact git packs?", "Git-Packs verdichten?") }
        if id == "compress" { return L("Compress projects untouched for 30 days?", "Seit 30 Tagen unberührte Projekte komprimieren?") }
        if id == "archive-projects" { return L("Archive projects untouched for 60 days?", "Seit 60 Tagen unberührte Projekte archivieren?") }
        return keepsFiles.contains(id) ? L("\(name(id)): share the copies?", "\(name(id)): Kopien teilen?") : L("Delete \(name(id))?", "\(name(id)) löschen?")
    }
    static func clearConfirm(_ id: String, _ kb: Int) -> String {
        if id == "git-repack" { return L("Compact git packs (about \(gb(kb)))", "Git-Packs verdichten (etwa \(gb(kb)))") }
        if toTrash.contains(id) { return L("Move about \(gb(kb)) to the Trash", "Etwa \(gb(kb)) in den Papierkorb") }
        return keepsFiles.contains(id) ? L("Save about \(gb(kb))", "Etwa \(gb(kb)) sparen") : L("Delete about \(gb(kb))", "Etwa \(gb(kb)) löschen")
    }
    static func clearWhat(_ id: String) -> String {
        switch id {
        case "docker": return L("Every unused Docker image and the whole build cache. Containers and volumes stay; images come back with the next pull or build.", "Alle ungenutzten Docker-Images und der ganze Build-Cache. Container und Volumes bleiben; Images kommen beim nächsten Pull oder Build wieder.")
        case "caches": return L("App caches in ~/Library/Caches, except those of running apps, Apple's, JetBrains and Google. Apps rebuild them; the first start may be slower.", "App-Caches in ~/Library/Caches, außer denen laufender Apps, Apples, JetBrains und Google. Apps legen sie neu an; der erste Start kann langsamer sein.")
        case "pip": return L("pip's download cache. Packages are downloaded again when needed.", "Der Download-Cache von pip. Pakete werden bei Bedarf neu geladen.")
        case "bun": return L("bun's download cache. Packages are downloaded again when needed.", "Der Download-Cache von bun. Pakete werden bei Bedarf neu geladen.")
        case "trash": return L("Everything in the Trash, for good. This cannot be undone.", "Alles im Papierkorb, endgültig. Das lässt sich nicht rückgängig machen.")
        case "worktrees-idle": return L("Worktree folders next to your projects that nobody used for the set days and that no open Claude session holds. Uncommitted changes are kept in the repository (refs/deploy-center/backup/…), .env and other ignored files in Deploy Center's backup folder. Branches stay.", "Worktree-Ordner neben deinen Projekten, die die eingestellten Tage niemand benutzt hat und die keine offene Claude-Session hält. Offene Änderungen bleiben im Repo erhalten (refs/deploy-center/backup/…), .env und andere ignorierte Dateien im Sicherungsordner von Deploy Center. Branches bleiben.")
        case "git-repack": return L("Repositories whose packs hold the same objects many times are packed again, each object once (git repack -a -d). History, branches and your code stay; it can take several minutes. Copies that APFS shares count fully in the size, so the real gain can be smaller.", "Repos, deren Packs dieselben Objekte mehrfach enthalten, werden neu gepackt, jedes Objekt nur einmal (git repack -a -d). Historie, Branches und dein Code bleiben; das kann einige Minuten dauern. Kopien, die sich APFS teilt, zählen voll mit, der echte Gewinn kann kleiner sein.")
        case "docker-volumes": return L("Docker volumes that no container uses (docker volume prune -f), WITH THE DATA IN THEM: a database or uploads of a project whose containers were removed are gone for good. This cannot be undone. Volumes of existing containers, also stopped ones, stay. Recent Docker versions remove only anonymous volumes; named ones stay.", "Docker-Volumes, die kein Container nutzt (docker volume prune -f), MIT DEN DATEN DARIN: eine Datenbank oder Uploads eines Projekts, dessen Container entfernt wurden, sind endgültig weg. Das lässt sich nicht rückgängig machen. Volumes vorhandener Container, auch gestoppter, bleiben. Neuere Docker-Versionen entfernen nur anonyme Volumes; benannte bleiben.")
        case "dedupe": return L("Files that are byte for byte the same in several node_modules folders and Claude worktrees become APFS clones of one copy. Every file stays where it is, with its content, mode and date; programs notice nothing. Only the disk blocks are shared, until a copy is changed. Files under 64 KB, hard links and files that share blocks already are left alone. Can take several minutes.", "Dateien, die in mehreren node_modules-Ordnern und Claude-Worktrees Byte für Byte gleich sind, werden APFS-Klone einer Kopie. Jede Datei bleibt, wo sie ist, mit Inhalt, Rechten und Datum; Programme merken nichts. Nur die Blöcke auf der Platte werden geteilt, bis eine Kopie geändert wird. Dateien unter 64 KB, Hardlinks und Dateien, die schon Blöcke teilen, bleiben, wie sie sind. Kann einige Minuten dauern.")
        case "media-caches": return L("Render files and proxy media in Final Cut Pro libraries, and the previews and smart previews next to Lightroom catalogs, of libraries and catalogs nobody changed for 30 days (by default; DEPLOYS_MEDIA_DAYS sets other days). Not while the app they belong to runs. Your footage, photos, edits and catalogs stay. The app makes these files again when you open the library or catalog, which can take a while (rendering, building previews). Proxies and smart previews can only be made again while the original media is there: if it sits on a disk that is not connected, keep them.", "Render-Dateien und Proxy-Medien in Final-Cut-Pro-Mediatheken sowie die Vorschauen und Smart-Vorschauen neben Lightroom-Katalogen, von Mediatheken und Katalogen, die 30 Tage niemand geändert hat (Standard; DEPLOYS_MEDIA_DAYS setzt andere Tage). Nicht, solange die App läuft, zu der sie gehören. Dein Material, deine Fotos, Schnitte und Kataloge bleiben. Die App erzeugt diese Dateien neu, wenn du die Mediathek oder den Katalog öffnest, das kann dauern (Rendern, Vorschauen aufbauen). Proxys und Smart-Vorschauen lassen sich nur neu erzeugen, solange die Originalmedien da sind: liegen sie auf einer Platte, die nicht angeschlossen ist, behalte sie.")
        case "dev-caches": return L("Gradle caches, the Cargo registry, the Go module and build caches, the Swift package download cache, Xcode's documentation cache and the SwiftUI preview simulators. All are downloaded or made again, so the next build takes longer. A tool is skipped while it builds.", "Gradle-Caches, die Cargo-Registry, der Go-Modul- und Build-Cache, der Download-Cache der Swift-Pakete, Xcodes Dokumentations-Cache und die SwiftUI-Vorschau-Simulatoren. Alles wird neu geladen oder erzeugt, der nächste Build dauert also länger. Ein Tool wird übersprungen, solange es baut.")
        case "hf-old": return L("Revisions of Hugging Face models and datasets in ~/.cache/huggingface/hub that no ref points to any more, with the files only they use. The current revision of each model stays, so a model in use keeps working; an older one is downloaded again if a program asks for it by its commit.", "Revisionen von Hugging-Face-Modellen und -Datensätzen in ~/.cache/huggingface/hub, auf die kein Ref mehr zeigt, mit den Dateien, die nur sie nutzen. Die aktuelle Revision jedes Modells bleibt, ein genutztes Modell funktioniert also weiter; eine ältere wird neu geladen, wenn ein Programm sie über ihren Commit anfordert.")
        case "archive-projects": return L("Project folders under your project folders that nobody touched for 60 days are deleted, but only when every commit of every branch and tag is on the remote and there is no stash, no worktree, no submodule and no uncommitted change; the remote is fetched and all of that checked again first. .env, local databases and other ignored files outside build output are copied to Deploy Center's backup folder, the remote address goes into archived.json. `deploys disk restore <name>` clones a project back and puts those files back. node_modules and build output come back with the next install or build.", "Projektordner in deinen Projektordnern, die 60 Tage niemand angefasst hat, werden gelöscht, aber nur, wenn jeder Commit jedes Branches und Tags auf dem Remote liegt und es keinen Stash, keinen Worktree, kein Submodul und keine offene Änderung gibt; vorher wird der Remote geholt und alles noch einmal geprüft. .env, lokale Datenbanken und andere ignorierte Dateien außerhalb der Build-Ausgabe werden in den Sicherungsordner von Deploy Center kopiert, die Remote-Adresse kommt in archived.json. `deploys disk restore <name>` klont ein Projekt zurück und legt diese Dateien wieder hinein. node_modules und Build-Ausgabe kommen mit der nächsten Installation oder dem nächsten Build wieder.")
        case "compress": return L("The files of projects under your project folders that nobody touched for 30 days get transparent APFS compression. They stay where they are and open as before; macOS unpacks them while reading. Left alone: git packs, media and archives that are compressed already, and files a program has open. The size shown is an estimate from a sample. Can take a long time.", "Die Dateien von Projekten in deinen Projektordnern, die 30 Tage niemand angefasst hat, werden transparent mit APFS komprimiert. Sie bleiben, wo sie sind, und öffnen sich wie vorher; macOS entpackt sie beim Lesen. Ausgelassen: Git-Packs, schon komprimierte Medien und Archive und Dateien, die ein Programm offen hat. Die angezeigte Größe ist aus einer Stichprobe geschätzt. Kann lange dauern.")
        case "sim-runtimes": return L("Simulator runtimes that are not the newest of their platform (iOS, watchOS …). The newest stays; Xcode downloads an older one again when a project needs it. Not while Xcode or xcodebuild runs.", "Simulator-Runtimes, die nicht die neueste ihrer Plattform sind (iOS, watchOS …). Die neueste bleibt; Xcode lädt eine ältere neu, wenn ein Projekt sie braucht. Nicht, solange Xcode oder xcodebuild läuft.")
        case "repo-copies": return L("A second clone of a repository you already have under your project folders, untouched for 14 days, without changes, stash or worktrees, and no program works in it. The copy touched last always stays. Commits that are on no remote branch go into a git bundle in Deploy Center's backup folder first (checked with git bundle verify), .env and other ignored files are copied there too. `deploys disk restore <name>` clones it back with those commits.", "Ein zweiter Klon eines Repos, das du in deinen Projektordnern schon hast, seit 14 Tagen unberührt, ohne Änderungen, Stash oder Worktrees, und kein Programm arbeitet darin. Die zuletzt benutzte Kopie bleibt immer. Commits, die auf keinem Remote-Branch liegen, kommen vorher in ein Git-Bundle im Sicherungsordner von Deploy Center (geprüft mit git bundle verify), .env und andere ignorierte Dateien werden ebenfalls dorthin kopiert. `deploys disk restore <name>` klont ihn mit diesen Commits zurück.")
        case "app-copies": return L("Folders under your project folders that hold nothing but .app bundles, such as old versions of an app kept as a backup, untouched for 14 days. Not while one of the apps runs, and never /Applications or ~/Applications. They go to the Trash; empty it to free the space.", "Ordner in deinen Projektordnern, in denen nur .app-Pakete liegen, etwa alte Versionen einer App als Sicherung, seit 14 Tagen unberührt. Nicht, solange eine der Apps läuft, und nie /Programme oder ~/Programme. Sie kommen in den Papierkorb; leere ihn, um den Platz freizugeben.")
        case "installers": return L("Disk images and installers (.dmg, .pkg, .xip, .ipsw) in Downloads, Desktop and Documents, up to three folders deep, that are older than 14 days and not mounted. They go to the Trash: the space comes back when you empty it, until then you can put one back.", "Disk-Images und Installer (.dmg, .pkg, .xip, .ipsw) in Downloads, Schreibtisch und Dokumente, bis drei Ordner tief, älter als 14 Tage und nicht eingebunden. Sie kommen in den Papierkorb: Der Platz wird frei, wenn du ihn leerst, bis dahin lässt sich eins zurücklegen.")
        case "app-leftovers": return L("Folders and settings in ~/Library (Application Support, Caches, Containers, Group Containers, Preferences, Saved Application State, HTTPStorages, WebKit) whose app is not installed any more: no app of the same maker is in the app folders or known to Spotlight. Only what nobody changed for 30 days and no program has open; Apple's never. An app on a disk that is not connected counts as removed. They go to the Trash, so you can put one back.", "Ordner und Einstellungen in ~/Library (Application Support, Caches, Containers, Group Containers, Preferences, Saved Application State, HTTPStorages, WebKit), deren App nicht mehr installiert ist: keine App desselben Herstellers in den Programmordnern oder in Spotlight. Nur, was 30 Tage niemand geändert hat und kein Programm offen hat; Apples nie. Eine App auf einer nicht angeschlossenen Platte zählt als gelöscht. Sie kommen in den Papierkorb, du kannst also eins zurücklegen.")
        case "mail-downloads": return L("Copies Mail makes when you open an attachment, older than 30 days. The attachments stay in the mails; Mail copies one again when you open it.", "Kopien, die Mail beim Öffnen eines Anhangs anlegt, älter als 30 Tage. Die Anhänge bleiben in den Mails; Mail kopiert einen neu, wenn du ihn öffnest.")
        case "ios-leftovers": return L("Xcode's device support folders except the newest of each platform (Xcode copies them again from a connected device; not while Xcode runs), and downloaded iOS updates (.ipsw) in ~/Library/iTunes, which Finder downloads again when needed.", "Gerätesupport-Ordner von Xcode außer dem neuesten je Plattform (Xcode kopiert sie von einem angeschlossenen Gerät neu; nicht, solange Xcode läuft), und geladene iOS-Updates (.ipsw) in ~/Library/iTunes, die der Finder bei Bedarf neu lädt.")
        case "xcode-archives": return L("Xcode archives older than 90 days. They hold the symbols to read crash reports of those builds: keep the ones of versions still in the App Store. They go to the Trash.", "Xcode-Archive älter als 90 Tage. Sie enthalten die Symbole, um Absturzberichte dieser Builds zu lesen: behalte die von Versionen, die noch im App Store sind. Sie kommen in den Papierkorb.")
        case "logs": return L("Log files and crash reports in ~/Library/Logs (DiagnosticReports too) older than 14 days. Programs write new ones; only the history goes.", "Logdateien und Absturzberichte in ~/Library/Logs (auch DiagnosticReports), älter als 14 Tage. Programme schreiben neue; nur der Verlauf geht.")
        case "worktrees-merged": return L("Worktree folders next to your projects whose PR is merged on GitHub with exactly this commit, without changes and not in use. Only the folder goes; branches and commits stay, .env and other ignored files are copied to the backup folder first.", "Worktree-Ordner neben deinen Projekten, deren PR auf GitHub mit genau diesem Stand gemergt ist, ohne Änderungen und nicht in Benutzung. Nur der Ordner geht; Branches und Commits bleiben, .env und andere ignorierte Dateien kommen vorher in den Sicherungsordner.")
        default: return ""
        }
    }

    static func rule(_ c: DiskReport.Category) -> String {
        switch c.id {
        case "trash": return L("Empty it in Finder", "Im Finder leeren")
        case "claude-projects": return L("Older than the days set above: the button; memory stays", "Älter als oben eingestellt: räumt der Knopf; Memory bleibt")
        case "worktrees-idle": return L("Unused for the set days, no open session; changes and .env backed up first", "Die eingestellten Tage unbenutzt, keine offene Session; Änderungen und .env werden vorher gesichert")
        case "git-repack": return L("The same objects in many packs; compacting keeps all history", "Dieselben Objekte in vielen Packs; Verdichten behält die ganze Historie")
        case "sim-runtimes": return L("All but the newest per platform", "Alle bis auf die neueste je Plattform")
        case "hf-old": return L("Revisions no ref points to; the current one stays", "Revisionen, auf die kein Ref zeigt; die aktuelle bleibt")
        case "installers": return L("Older than 14 days, not mounted; to the Trash", "Älter als 14 Tage, nicht eingebunden; in den Papierkorb")
        case "app-leftovers": return L("App not installed, untouched 30 days; to the Trash", "App nicht installiert, 30 Tage unberührt; in den Papierkorb")
        case "mail-downloads": return L("Older than 30 days; the mails keep the attachments", "Älter als 30 Tage; die Mails behalten die Anhänge")
        case "ios-leftovers": return L("All but the newest per platform; updates download again", "Alle bis auf die neueste je Plattform; Updates kommen neu")
        case "xcode-archives": return L("Older than 90 days; to the Trash", "Älter als 90 Tage; in den Papierkorb")
        case "ios-backups": return L("Only shown; one at a time, after a question", "Nur angezeigt; einzeln, nach einer Rückfrage")
        case "logs": return L("Older than 14 days", "Älter als 14 Tage")
        case "ai-models": return L("Only shown; each tool removes its own models", "Nur angezeigt; jedes Tool entfernt seine Modelle selbst")
        case "media-caches": return L("Of libraries and catalogs untouched for a while (30 days by default); the app makes them again", "Von Mediatheken und Katalogen, eine Weile unberührt (Standard 30 Tage); die App erzeugt sie neu")
        case "dev-caches": return L("Downloaded or made again by the next build", "Kommt mit dem nächsten Build wieder")
        case "android-avds": return L("Only shown; one at a time, after a question", "Nur angezeigt; einzeln, nach einer Rückfrage")
        case "derived-data": return L("Only shown; you pick what goes, after a question", "Nur angezeigt; du wählst, was geht, nach einer Rückfrage")
        case "dedupe": return L("Same bytes become APFS clones; every file stays usable", "Gleiche Bytes werden APFS-Klone; jede Datei bleibt nutzbar")
        case "compress": return L("Transparent APFS compression; estimated, files stay usable", "Transparente APFS-Kompression; geschätzt, Dateien bleiben nutzbar")
        case "archive-projects": return L("Everything pushed; .env backed up; deploys disk restore brings one back", "Alles gepusht; .env gesichert; deploys disk restore holt eins zurück")
        case "repo-copies": return L("Another copy stays; own commits go into a verified bundle first", "Eine andere Kopie bleibt; eigene Commits kommen vorher in ein geprüftes Bundle")
        case "app-copies": return L("Only .app bundles, none running; to the Trash", "Nur .app-Pakete, keins läuft; in den Papierkorb")
        case "docker-volumes": return L("No container uses them; their data is lost for good", "Kein Container nutzt sie; ihre Daten sind endgültig weg")
        case "simulators": return L("Devices of removed runtimes and Xcode's test devices", "Geräte entfernter Runtimes und Test-Geräte von Xcode")
        case "worktrees-merged": return L("PR merged on GitHub, no changes, not in use; branches stay", "PR auf GitHub gemergt, keine Änderungen, nicht in Benutzung; Branches bleiben")
        case "claude-app": return L("Sessions' folders: delete old sessions in the Claude app", "Ordner der Sessions: alte Sessions in der Claude-App löschen")
        case "huggingface", "applications", "library": return L("Stays", "Bleibt")
        case "snapshots": return L("macOS keeps them; installing or cancelling a pending update frees one", "macOS behält sie; ein anstehendes Update installieren oder abbrechen gibt einen frei")
        case "tmp": return L("Entries older than 3 days that no process uses", "Einträge älter als 3 Tage, die kein Prozess nutzt")
        case "docker": return L("Build cache and dangling images; volumes stay", "Build-Cache und verwaiste Images; Volumes bleiben")
        default: return c.action == "auto" ? L("Freed by the button", "Räumt der Knopf") : L("You decide", "Entscheidest du")
        }
    }
}

/// Shared disk state: free space polled every minute (cheap, from the volume), the category report
/// and the free-space run, so the header pill and the window show the same numbers.
@MainActor
final class DiskModel: ObservableObject {
    static let shared = DiskModel()
    @Published var freeBytes: Int64?
    @Published var totalBytes: Int64?
    @Published var report: DiskReport?
    @Published var plan: DiskFreeResult?
    @Published var measuring = false
    @Published var freeing = false
    @Published var preparing = false
    @Published var clearing: String?
    /// When each running step started, to show how long it runs; the last duration per step is kept as an estimate.
    @Published var started: [String: Date] = [:]
    private func begin(_ op: String) { started[op] = Date() }
    private func end(_ op: String) {
        if let t = started.removeValue(forKey: op) { UserDefaults.standard.set(Date().timeIntervalSince(t), forKey: "diskDuration." + op) }
    }
    static func lastDuration(_ op: String) -> TimeInterval? {
        let d = UserDefaults.standard.double(forKey: "diskDuration." + op); return d > 0 ? d : nil
    }
    /// Merged worktrees next to the projects (`disk clear worktrees-merged`), checked against GitHub; slow, so on its own.
    @Published var extras: [String: DiskReport.Category] = [:]
    @Published var checkingMerged = false
    /// When the slow checks last ran through; their numbers are from then, not from the last measurement.
    @Published var checkedAt: Date?
    /// Which slow check runs now ("7 of 20: Old installers").
    @Published var checkProgress: String?
    /// 0…1: the share of the slow checks that have been started (the bar next to `checkProgress`).
    @Published var checkFraction = 0.0
    var merged: DiskReport.Category? { extras["worktrees-merged"] }
    /// After how many days Claude Code transcripts go with the button (`deploys disk transcript-days`).
    @Published var transcriptDays = 14
    /// The days the CLI will really use (disk.json, else cleanupPeriodDays, else 14): the confirmation names them.
    func loadTranscriptDays() async {
        if let d = try? await Tool.run(["disk", "transcript-days"], timeout: 30), let n = Self.days(d) { transcriptDays = n }
    }
    nonisolated static func days(_ d: Data) -> Int? { Int(String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) }
    /// The fixed choices and a value set elsewhere, so the picker never shows an empty selection.
    nonisolated static func dayChoices(_ current: Int) -> [Int] { Set([3, 7, 14, 30, current]).sorted() }
    /// "Clean up automatically": the perf agent also clears old Claude things, daily (`deploys disk auto-all`).
    @Published var autoAll = false
    func loadAutoAll() async {
        if let d = try? await Tool.run(["disk", "auto-all"], timeout: 30) { autoAll = String(decoding: d, as: UTF8.self).hasPrefix("on") }
    }
    func setAutoAll(_ on: Bool) async {
        let old = autoAll
        autoAll = on; error = nil; messageAtMap = false
        do { _ = try await Tool.run(["disk", "auto-all", on ? "on" : "off"], timeout: 30) } catch { autoAll = old; self.error = error.localizedDescription }
    }

    func setTranscriptDays(_ d: Int) async {
        let old = transcriptDays
        transcriptDays = d; error = nil; messageAtMap = false
        do {
            _ = try await Tool.run(["disk", "transcript-days", String(d)], timeout: 30)
        } catch { transcriptDays = old; self.error = error.localizedDescription }
        await load(refresh: false)
    }
    /// What went wrong with the last action (delete, free, setting). A measurement does not clear it.
    @Published var error: String?
    /// What went wrong with the last measurement; kept apart so a re-measure after an action does not hide its error.
    @Published var measureError: String?
    @Published var done: String?
    /// The last action was started in "Where is the space?": its message shows there, not at the top.
    @Published var messageAtMap = false
    /// When the plan was calculated; a plan older than DiskRules.planMaxAge is calculated again before it runs.
    private var planAt: Date?
    /// The last run's steps as text ("Copy as text").
    @Published var lastLog: String?
    /// When something was freed (the chart draws a mark there); kept 60 days.
    @Published var cleanups: [Date] = (UserDefaults.standard.array(forKey: "diskCleanups") as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
    private func markCleanup() {
        let cut = Date().addingTimeInterval(-60 * 86400)
        cleanups = (cleanups + [Date()]).filter { $0 > cut }
        UserDefaults.standard.set(cleanups.map(\.timeIntervalSince1970), forKey: "diskCleanups")
    }
    /// Per slow check (by category id): why it gave no number, instead of a silent gap.
    @Published var checkErrors: [String: String] = [:]
    private var checkTask: Task<Void, Never>?
    func cancelChecks() { checkTask?.cancel() }
    private var timer: Timer?

    /// The free-space history the perf agent records; read again once an hour.
    @Published var history: DiskHistory?
    private var historyRead: Date?
    func loadHistory() async {
        historyRead = Date()
        if let d = try? await Tool.run(["disk", "history", "--json"], timeout: 30), let h = try? JSONDecoder().decode(DiskHistory.self, from: d) { history = h }
    }
    /// A small arrow for the header: down while the disk fills, up while space comes back.
    var trendIcon: String? {
        guard let g = history?.gbPerDay else { return nil }
        return g < -0.05 ? "arrow.down.right" : (g > 0.05 ? "arrow.up.right" : "arrow.right")
    }
    var trendText: String? {
        guard let g = history?.gbPerDay else { return nil }
        // The history counts in GiB.
        let d = g * 1.073741824
        return (d < 0 ? "" : "+") + DiskText.number(d) + " GB/" + L("day", "Tag")
    }
    var forecastText: String? {
        guard let h = history, let g = h.gbPerDay else { return nil }
        if let n = h.daysUntilFull { return n == 1 ? L("full in about 1 day", "voll in etwa 1 Tag") : L("full in about \(n) days", "voll in etwa \(n) Tagen") }
        return g > 0.05 ? L("free space is growing", "freier Platz wächst") : L("not filling up", "füllt sich nicht")
    }

    enum Level { case ok, low, critical }
    /// Below 15 GB macOS and builds start failing; below 40 GB it fills within days here.
    var level: Level {
        guard let f = freeBytes else { return .ok }
        let gb = Double(f) / 1_073_741_824
        switch DiskRules.level(freeGB: gb, totalGB: Double(totalBytes ?? 0) / 1_073_741_824, daysUntilFull: history?.daysUntilFull) {
        case .ok: return .ok
        case .low: return .low
        case .critical: return .critical
        }
    }
    var color: Color { level == .critical ? .red : (level == .low ? .orange : .green) }
    var freeText: String { freeBytes.map { DiskText.gb(bytes: $0) } ?? "–" }
    var usedFraction: Double {
        guard let f = freeBytes, let t = totalBytes, t > 0 else { return 0 }
        return min(1, max(0, 1 - Double(f) / Double(t)))
    }
    /// "Free up space" waits for whatever deletes right now.
    var freeBlocked: Bool { freeing || preparing || clearing != nil }
    /// What the button frees, per the last report.
    var autoKB: Int { report?.categories.filter { $0.action == "auto" }.reduce(0) { $0 + ($1.freeableKB ?? $1.kb) } ?? 0 }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in DiskModel.shared.tick() } }
    }

    private var lastPoll: Date?
    /// The timer's look: less often on battery in the background or under load (PollPace).
    func tick() {
        if let last = lastPoll, Date().timeIntervalSince(last) < 60 * Double(PollPace.now) - 5 { return }
        poll()
    }

    func poll() {
        lastPoll = Date()
        // The plain available capacity, as df shows it: purgeable space is not counted as free.
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        if let a = v?.volumeAvailableCapacity { freeBytes = Int64(a) }
        if let t = v?.volumeTotalCapacity { totalBytes = Int64(t) }
        if historyRead.map({ Date().timeIntervalSince($0) > 3600 }) ?? true { historyRead = Date(); Task { await loadHistory() } }
    }

    func load(refresh: Bool) async {
        measuring = true; measureError = nil; begin("measure"); defer { measuring = false; end("measure") }
        do {
            report = try DiskDecode.decode(DiskReport.self, from: try await Tool.run(["disk", "--json"] + (refresh ? ["--refresh"] : []), timeout: 600))
            if let report { DiskWeekly.record(report) }
        }
        catch { measureError = "\(error.localizedDescription)" }
        poll()
    }

    /// The plan for the confirmation; true when there is one to show.
    func prepare(atMap: Bool = false) async -> Bool {
        messageAtMap = atMap
        preparing = true; error = nil; done = nil; begin("prepare"); defer { preparing = false; end("prepare") }
        do {
            plan = try DiskDecode.decode(DiskFreeResult.self, from: try await Tool.run(["disk", "free", "--json"], timeout: 600))
            planAt = Date()
            await loadTranscriptDays()
            return true
        } catch { self.error = "\(error.localizedDescription)"; return false }
    }

    struct ClearPlan: Decodable { let kb: Int; let count: Int?; var noAccess: Bool? = nil }
    /// A wrong forecast: `deploys disk history reset` starts again (the old points stay as a backup file).
    func resetHistory() async {
        do { _ = try await Tool.run(["disk", "history", "reset"], timeout: 30) }
        catch { self.error = "\(error.localizedDescription)"; return }
        history = nil
        await loadHistory()
    }

    func loadMerged() async {
        guard !checkingMerged else { return }
        checkingMerged = true; checkErrors = [:]; begin("merged")
        let t = Task { await runChecks() }
        checkTask = t
        await t.value
        if !t.isCancelled { checkedAt = Date() }
        checkTask = nil; checkingMerged = false; end("merged")
    }

    private func runChecks() async {
        // Slow checks of their own: merged worktrees against GitHub, git packs against their objects. Two at a time.
        checkQueue = Self.slowChecks
        checksStarted = 0
        // The first one alone: it measures the report the others then read, instead of each measuring it.
        await checkWorker(limit: 1)
        async let first: Void = checkWorker()
        async let second: Void = checkWorker()
        _ = await (first, second)
        checkProgress = nil; checkFraction = 0
    }

    private var checkQueue: [String] = []
    private var checksStarted = 0
    private func checkWorker(limit: Int = .max) async {
        var ran = 0
        while ran < limit && !Task.isCancelled && !checkQueue.isEmpty {
            ran += 1
            let id = checkQueue.removeFirst()
            checksStarted += 1
            checkFraction = Double(checksStarted - 1) / Double(max(Self.slowChecks.count, 1))
            checkProgress = L("\(checksStarted) of \(Self.slowChecks.count): \(DiskText.name(id))", "\(checksStarted) von \(Self.slowChecks.count): \(DiskText.name(id))")
            await check(id)
        }
    }

    static let slowChecks = ["git-repack", "worktrees-merged", "worktrees-idle", "sim-runtimes", "docker-volumes", "dedupe", "compress", "archive-projects", "hf-old", "installers", "app-leftovers", "mail-downloads", "ios-leftovers", "xcode-archives", "ios-backups", "logs", "ai-models", "media-caches", "repo-copies", "app-copies", "dev-caches", "android-avds", "derived-data"]

    /// One slow category, measured again.
    func check(_ id: String) async {
        do {
            let p = try JSONDecoder().decode(ClearPlan.self, from: try await Tool.run(["disk", "clear", id, "--json"], timeout: 900))
            extras[id] = DiskReport.Category(id: id, kb: p.kb, action: "manual", timedOut: nil, stale: nil, freeableKB: nil, parts: nil)
            // macOS did not show the folder: an empty list does not mean there is nothing.
            checkErrors[id] = p.noAccess == true ? L("Cannot be read: give Deploy Center Full Disk Access (System Settings → Privacy & Security)", "Nicht lesbar: Gib Deploy Center Festplattenvollzugriff (Systemeinstellungen → Datenschutz & Sicherheit)") : nil
        } catch {
            if !Task.isCancelled { checkErrors[id] = DiskRules.checkError(id, error.localizedDescription) }
        }
    }

    /// One category on its own: `deploys disk clear <id> --yes`.
    func clear(_ id: String, atMap: Bool = false) async {
        messageAtMap = atMap
        clearing = id; error = nil; done = nil; begin("clear-" + id)
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "clear", id, "--yes", "--json"], timeout: 3600))
            let gb = DiskText.gb(r.freedKB ?? 0)
            let moved = (r.trashedKB ?? 0) > 0 ? L(", \(DiskText.gb(r.trashedKB ?? 0)) in the Trash (empty it to get the space)", ", \(DiskText.gb(r.trashedKB ?? 0)) im Papierkorb (leeren, um den Platz zu bekommen)") : ""
            CleanupLog.record(id: id, kb: r.freedKB ?? 0)
            done = DiskText.name(id) + ": " + L("\(gb) freed", "\(gb) freigegeben") + moved + ((r.failed ?? 0) > 0 ? L(" (not everything could be removed)", " (nicht alles ließ sich entfernen)") : "")
            lastLog = DiskRules.logText(r); if (r.freedKB ?? 0) > 0 { markCleanup() }
        } catch { self.error = DiskText.name(id) + ": " + error.localizedDescription }
        clearing = nil; end("clear-" + id)
        poll()
        if Self.slowChecks.contains(id) { extras[id] = nil; await check(id) }
        await load(refresh: false)
    }

    /// True when the plan was too old and has been calculated again: the person looks at it once more.
    @discardableResult func free() async -> Bool {
        // An old plan may no longer match the disk: calculate it again and let the person look once more.
        if DiskRules.planStale(planAt) {
            let before = plan
            guard await prepare(atMap: messageAtMap) else { return false }
            let change = DiskRules.planChange(old: before, new: plan).map { $0 + "\n" } ?? ""
            error = L("The plan was more than 2 minutes old and is recalculated. ", "Der Plan war über 2 Minuten alt und ist neu berechnet. ") + change
                + L("Check it and press again.", "Prüfe ihn und drücke noch einmal.")
            return true
        }
        freeing = true; error = nil; done = nil; begin("free")
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "free", "--yes", "--json"], timeout: 3600))
            let gb = DiskText.gb(r.freedKB ?? 0)
            CleanupLog.record(id: "all", kb: r.freedKB ?? 0)
            done = L("Freed \(gb)", "\(gb) freigegeben") + DiskText.failedSteps(r)
            lastLog = DiskRules.logText(r); if (r.freedKB ?? 0) > 0 { markCleanup() }
            Notify.post(L("Disk space freed", "Speicher freigegeben"),
                        L("\(gb) freed, \(DiskText.gb(r.freeKB ?? 0)) free now.", "\(gb) freigegeben, jetzt \(DiskText.gb(r.freeKB ?? 0)) frei."))
        } catch { self.error = L("Freeing failed: ", "Freigeben fehlgeschlagen: ") + error.localizedDescription }
        freeing = false; end("free")
        poll()
        await load(refresh: false)
        return false
    }
}

/// Trash (five biggest, recent files) and unused Docker volumes one by one, with a typed confirmation.
struct DiskDetailSheet: View {
    enum Kind { case trash, volumes }
    let kind: Kind
    @Environment(\.dismiss) private var dismiss
    @State private var trash: (biggest: [DiskRules.TrashItem], recent: [DiskRules.TrashItem])?
    @State private var volumes: [String]?
    /// Size per volume as Docker writes it ("1.2GB"); filled after the list, empty when Docker does not say.
    @State private var volumeSizes: [String: String] = [:]
    @State private var error: String?
    @State private var removing: String?
    @State private var typed = ""
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(kind == .trash ? L("Trash", "Papierkorb") : L("Unused Docker volumes", "Ungenutzte Docker-Volumes")).font(.title3.bold())
            if let e = error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            switch kind {
            case .trash:
                if let t = trash {
                    Text(L("The five biggest", "Die fünf größten")).font(.headline)
                    ForEach(t.biggest, id: \.name) { i in HStack { Text(Demo.file(i.name)).lineLimit(1); Spacer(); Text(i.kb.map { DiskText.gb($0) } ?? DiskText.unknown).monospacedDigit() } }
                    Text(L("Younger than 7 days (you may still want them)", "Jünger als 7 Tage (vielleicht brauchst du sie noch)")).font(.headline)
                    if t.recent.isEmpty { Text(L("None", "Keine")).foregroundStyle(.secondary) }
                    ForEach(t.recent, id: \.name) { i in HStack { Text(Demo.file(i.name)).lineLimit(1); Spacer(); Text(i.modified.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(uiLocale))).foregroundStyle(.secondary) } }
                    Text(L("Empty the Trash in Finder.", "Leere den Papierkorb im Finder.")).font(.caption).foregroundStyle(.secondary)
                } else if error == nil { ProgressView().accessibilityLabel(L("Loading", "Lädt")) }
            case .volumes:
                if let v = volumes {
                    if v.isEmpty { Text(L("No unused volumes.", "Keine ungenutzten Volumes.")).foregroundStyle(.secondary) }
                    ForEach(v, id: \.self) { name in
                        HStack {
                            Text(name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if let size = volumeSizes[name] { Text(size).monospacedDigit().foregroundStyle(.secondary) }
                            Button(L("Delete …", "Löschen …"), role: .destructive) { removing = name; typed = "" }.controlSize(.small)
                                .disabled(deleting)
                                .accessibilityLabel(L("Delete volume \(name)", "Volume \(name) löschen"))
                        }
                    }
                    if let n = removing {
                        Divider()
                        Text(L("Its data is lost for good. Type the name to confirm:", "Seine Daten sind endgültig weg. Zur Bestätigung den Namen eintippen:")).font(.callout)
                        TextField(n, text: $typed).textFieldStyle(.roundedBorder).disabled(deleting)
                        HStack {
                            Button(L("Cancel", "Abbrechen")) { removing = nil }.disabled(deleting)
                            Button(L("Delete volume", "Volume löschen"), role: .destructive) { Task { await remove(n) } }
                                .disabled(deleting || !DiskRules.typedConfirmOK(typed, expected: n))
                            if deleting { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                        }
                    }
                } else if error == nil { ProgressView().accessibilityLabel(L("Loading", "Lädt")) }
            }
            HStack { Spacer(); Button(L("Close", "Schließen")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 480)
        .task { await load() }
    }

    private func load() async {
        switch kind {
        case .trash:
            let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: dir.path) }
            catch CocoaError.fileReadNoSuchFile { names = [] }
            catch {
                self.error = L("Cannot read the Trash. Give Deploy Center Full Disk Access (System Settings → Privacy & Security) and open this again.",
                               "Der Papierkorb lässt sich nicht lesen. Gib Deploy Center den Festplattenvollzugriff (Systemeinstellungen → Datenschutz & Sicherheit) und öffne dies erneut.")
                    + "\n" + error.localizedDescription
                return
            }
            var items: [DiskRules.TrashItem] = []
            let urls = names.filter { $0 != ".DS_Store" }.map { dir.appendingPathComponent($0) }
            if urls.isEmpty { trash = DiskRules.trashView([]) }
            // One du for many entries, a batch at a time, so the list fills while the rest is measured.
            for start in stride(from: 0, to: urls.count, by: 50) {
                let batch = Array(urls[start..<min(start + 50, urls.count)])
                let r = await Tool.exec("/usr/bin/du", ["-sk"] + batch.map(\.path), timeout: 120)
                let sizes = DiskRules.duSizes(String(decoding: r.out, as: UTF8.self))
                items += batch.map { u in
                    let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                    return DiskRules.TrashItem(name: u.lastPathComponent, kb: sizes[u.path], modified: m)
                }
                trash = DiskRules.trashView(items)
                if Task.isCancelled { return }
            }
        case .volumes:
            let r = await Tool.exec("/usr/bin/env", ["PATH=" + Tool.searchPath, "docker", "volume", "ls", "-q", "-f", "dangling=true"], timeout: 20)
            if r.status == 0 { volumes = String(decoding: r.out, as: UTF8.self).split(separator: "\n").map(String.init) }
            else { error = DiskRules.checkError("docker-volumes", "docker daemon not reachable") }
            if r.status == 0 { await loadVolumeSizes() }
        }
    }

    private func loadVolumeSizes() async {
        let r = await Tool.exec("/usr/bin/env", ["PATH=" + Tool.searchPath, "docker", "system", "df", "-v", "--format", "{{json .Volumes}}"], timeout: 60)
        guard r.status == 0, let list = (try? JSONSerialization.jsonObject(with: r.out)) as? [[String: Any]] else { return }
        var sizes: [String: String] = [:]
        for v in list { if let n = v["Name"] as? String, let s = v["Size"] as? String { sizes[n] = s } }
        volumeSizes = sizes
    }

    private func remove(_ name: String) async {
        guard !deleting else { return }
        deleting = true; defer { deleting = false }
        let r = await Tool.exec("/usr/bin/env", ["PATH=" + Tool.searchPath, "docker", "volume", "rm", name], mergeStderr: true, timeout: 60)
        if r.status == 0 { volumes?.removeAll { $0 == name }; removing = nil; error = nil }
        else { error = String(decoding: r.out, as: UTF8.self).prefix(200).description }
    }
}

/// "Running for 0:42 · last time about 3 min": how long a step runs, against how long it took last time.
struct DiskElapsed: View {
    @ObservedObject var disk = DiskModel.shared
    let op: String
    var short = false

    static func clock(_ t: TimeInterval) -> String { let s = max(0, Int(t)); return String(format: "%d:%02d", s / 60, s % 60) }
    static func about(_ t: TimeInterval) -> String {
        t < 60 ? L("under a minute", "unter einer Minute") : L("about \(Int((t / 60).rounded())) min", "etwa \(Int((t / 60).rounded())) Min.")
    }

    var body: some View {
        if let since = disk.started[op] {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let run = ctx.date.timeIntervalSince(since)
                let last = DiskModel.lastDuration(op)
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                    Text(Self.clock(run)).monospacedDigit()
                    if !short, let l = last {
                        Text("· " + (run < l ? L("last time \(Self.about(l)), still about \(Self.about(l - run))", "letztes Mal \(Self.about(l)), noch \(Self.about(l - run))")
                                             : L("took \(Self.about(l)) last time", "dauerte letztes Mal \(Self.about(l))")))
                    } else if !short {
                        Text(L("· no estimate yet (first run)", "· noch keine Schätzung (erster Lauf)"))
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The confirmation before anything is deleted: the plan, step by step.
struct DiskFreeConfirm: View {
    @ObservedObject var disk = DiskModel.shared
    @Binding var shown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Free disk space?", "Platz freigeben?")).font(.title3.bold())
            Text(L("What comes back on the next install or build, plus Claude Code transcripts older than \(disk.transcriptDays) days (those sessions can no longer be resumed). The Trash, Docker volumes, Claude memory and your code stay.",
                   "Was beim nächsten Installieren oder Bauen wiederkommt, dazu Claude-Code-Verläufe älter als \(disk.transcriptDays) Tage (diese Sessions lassen sich nicht mehr fortsetzen). Papierkorb, Docker-Volumes, Claude-Memory und dein Code bleiben."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = disk.error { Text(e).font(.callout).foregroundStyle(Color.dangerText).fixedSize(horizontal: false, vertical: true) }
            // Many steps with their full text are taller than a small screen: the list scrolls, the buttons stay.
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(disk.plan?.steps ?? []) { s in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack { Text(DiskText.name(s.id)); Spacer(); Text(s.sizeUnknown == true ? DiskText.unknown : DiskText.gb(s.kb ?? 0)).monospacedDigit() }
                            Text(DiskText.stepWhat(s.id, s.what)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(minHeight: 160, maxHeight: 360)
            Divider()
            HStack { Text(L("About", "Etwa")).bold(); Spacer(); Text(DiskText.gb(disk.plan?.estimateKB ?? 0)).bold().monospacedDigit() }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { shown = false }.keyboardShortcut(.cancelAction)
                // No default button: Return must not delete.
                Button(L("Free up space", "Platz freigeben"), role: .destructive) { shown = false; Task { if await disk.free() { shown = true } } }
                    .disabled(disk.freeBlocked)
            }
        }
        .padding(20).frame(width: 480)
    }
}

/// Header of the main window: free space, always visible, coloured by how tight it is, with the button.
struct DiskPill: View {
    @ObservedObject var disk = DiskModel.shared
    @Environment(\.openWindow) private var openWindow
    @State private var confirming = false
    @State private var showingError = false

    var body: some View {
        // Quiet while there is plenty of room (50 GB and more): it comes back when space gets short.
        if HeaderRules.diskPillVisible(freeGB: disk.freeBytes.map { Double($0) / 1_000_000_000 }, ok: disk.level == .ok,
                                       busy: disk.freeing || disk.preparing || disk.error != nil) { pill } else { Color.clear.frame(width: 0, height: 0).task { disk.start() } }
    }

    /// The short row when the bar is full: a text squeezed to no width wraps per letter and blows the pill up.
    private var pill: some View {
        ViewThatFits(in: .horizontal) { row(short: false); row(short: true) }
        .onChange(of: disk.error) { _, e in if e != nil && !confirming { showingError = true } }
        .font(.callout)
        .padding(.trailing, 8)
        .task { disk.start() }
        .sheet(isPresented: $confirming) { DiskFreeConfirm(shown: $confirming) }
    }

    private func row(short: Bool) -> some View {
        HStack(spacing: 8) {
            Button { openWindow(id: "clean"); NSApp.activate(ignoringOtherApps: true) } label: {
                HStack(spacing: 6) {
                    Image(systemName: disk.level == .ok ? "internaldrive" : "exclamationmark.triangle.fill")
                    Text(L("Disk: \(disk.freeText) free", "Speicher: \(disk.freeText) frei")).monospacedDigit().fontWeight(.semibold).lineLimit(1).fixedSize()
                    if !short, disk.level != .ok { Text(disk.level == .critical ? L("critical", "kritisch") : L("low", "knapp")).fontWeight(.semibold) }
                    // A red or orange pill says why, when the forecast is the reason to hurry.
                    if !short, disk.level != .ok, let n = disk.history?.daysUntilFull {
                        Text(L("· full in ~\(n) \(n == 1 ? "day" : "days")", "· voll in ~\(n) \(n == 1 ? "Tag" : "Tagen")")).monospacedDigit()
                    }
                    if let t = disk.trendIcon {
                        Image(systemName: t).font(.caption2.bold())
                            .accessibilityLabel(t == "arrow.down.right" ? L("free space is falling", "freier Platz sinkt")
                                                : t == "arrow.up.right" ? L("free space is growing", "freier Platz wächst")
                                                : L("free space is steady", "freier Platz bleibt gleich"))
                    }
                }
                .foregroundStyle(disk.level == .ok ? Color.primary : Color.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(disk.level == .ok ? disk.color.opacity(0.18) : disk.color))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(L("Free space on this Mac, checked every minute. Click for the details.", "Freier Platz auf diesem Mac, jede Minute geprüft. Klick zeigt die Details.")
                  + [disk.trendText, disk.forecastText].compactMap { $0 }.map { "\n" + $0 }.joined())

            if disk.freeing {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
                Text(L("Freeing …", "Wird freigegeben …")).foregroundStyle(.secondary)
                DiskElapsed(op: "free", short: true)
            } else {
                // Prominent only when the disk is getting full.
                Group {
                    if disk.level == .ok { freeButton(short: short).buttonStyle(.bordered) }
                    else { freeButton(short: short).buttonStyle(.borderedProminent).tint(disk.color) }
                }
                .controlSize(.small)
                .disabled(disk.freeBlocked)
                if disk.preparing { DiskElapsed(op: "prepare", short: true) }
            }
            if let e = disk.error {
                Button { showingError.toggle() } label: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.dangerText) }
                    .buttonStyle(.borderless).help(e)
                    .accessibilityLabel(L("Disk space error", "Fehler beim Speicher"))
                    .popover(isPresented: $showingError) {
                        Text(e).lineLimit(nil).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(width: 300).padding(12)
                    }
            }
        }
        .lineLimit(1)
    }

    private func freeButton(short: Bool) -> some View {
        Button {
            Task { if await disk.prepare() { confirming = true } }
        } label: {
            if short { Image(systemName: "trash") } else { Label(L("Free up space …", "Platz freigeben …"), systemImage: "trash") }
        }
        .help(L("Free up space …", "Platz freigeben …"))
        .accessibilityLabel(L("Free up space …", "Platz freigeben …"))
    }
}

/// The "Disk space" section: how full, what the button frees (on top), then the categories by who decides.
struct DiskSpaceSection: View {
    @ObservedObject var disk = DiskModel.shared
    @State private var confirming = false
    @State private var toClear: DiskReport.Category?
    @State private var pickingCaches = false
    /// The id whose list is open (DiskText.listed: backups, AI models).
    @State private var listing: String?
    @State private var detail: DiskDetailSheet.Kind?

    private func cats(_ r: DiskReport, _ actions: Set<String>) -> [DiskReport.Category] {
        r.categories.filter { actions.contains($0.action) && ($0.kb > 0 || ($0.id == "snapshots" && !($0.parts ?? []).isEmpty)) }.sorted { $0.kb > $1.kb }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // How full: big number and bar.
            HStack(alignment: .firstTextBaseline) {
                Text(L("Disk space", "Speicher")).font(.title2.bold())
                Spacer()
                Text(disk.freeText).font(.largeTitle.weight(.bold)).monospacedDigit().foregroundStyle(disk.color)
                Text(L("free", "frei")).foregroundStyle(.secondary)
                if disk.level != .ok {
                    Text(disk.level == .critical ? L("critical", "kritisch") : L("low", "knapp")).font(.headline).foregroundStyle(disk.color)
                }
            }
            ProgressView(value: disk.usedFraction).tint(disk.color)
            DiskInsightsCard()
            if let t = disk.totalBytes {
                Text(L("of \(DiskText.gb(bytes: t, decimals: 0)), checked every minute",
                       "von \(DiskText.gb(bytes: t, decimals: 0)), jede Minute geprüft"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let h = disk.history {
                DiskHistoryChart(history: h)
                if !h.points.isEmpty { DiskHistoryResetButton() }
            }

            // What the button does, first.
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    if disk.report != nil {
                        Text(L("The button frees at least \(DiskText.gb(disk.autoKB))", "Der Knopf räumt mindestens \(DiskText.gb(disk.autoKB)) frei")).font(.headline)
                    } else {
                        Text(L("Measuring what can go …", "Wird gemessen, was weg kann …")).font(.headline)
                    }
                    Picker(L("Delete old Claude things after", "Alte Claude-Sachen löschen nach"), selection: Binding(get: { disk.transcriptDays }, set: { d in Task { await disk.setTranscriptDays(d) } })) {
                        ForEach(DiskModel.dayChoices(disk.transcriptDays), id: \.self) { d in Text(L("\(d) days", "\(d) Tagen")).tag(d) }
                    }
                    .pickerStyle(.menu).fixedSize().font(.caption)
                    Toggle(L("Clean up automatically every day (with backups)", "Jeden Tag automatisch aufräumen (mit Sicherung)"),
                           isOn: Binding(get: { disk.autoAll }, set: { v in Task { await disk.setAutoAll(v) } }))
                        .toggleStyle(.checkbox).font(.caption)
                    // Visible, not a tooltip: it says what the daily run deletes, before the box is ticked.
                    Text(L("Automatically: the background agent also deletes old Claude transcripts, unused worktrees, node_modules of idle projects, old logs and Mail attachment copies, and moves installers older than 14 days to the Trash, once a day and when space runs low.", "Automatisch: Der Hintergrund-Agent löscht auch alte Claude-Verläufe, ungenutzte Worktrees, node_modules ruhender Projekte, alte Logs und Kopien von Mail-Anhängen und legt Installer älter als 14 Tage in den Papierkorb, einmal am Tag und wenn der Platz knapp wird."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if disk.freeing { DiskElapsed(op: "free") } else if disk.preparing { DiskElapsed(op: "prepare") }
                    Text(L("Plus Claude worktrees unused for \(disk.transcriptDays) days or merged (changes and .env are backed up first, open sessions keep theirs), node_modules of idle projects and Claude transcripts older than \(disk.transcriptDays) days. Shows the list and asks first.", "Dazu Claude-Worktrees, die \(disk.transcriptDays) Tage unbenutzt oder gemergt sind (Änderungen und .env werden vorher gesichert, offene Sessions behalten ihre), node_modules ruhender Projekte und Claude-Verläufe älter als \(disk.transcriptDays) Tage. Zeigt die Liste und fragt vorher."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if disk.freeing || disk.preparing { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Free up space …", "Platz freigeben …")) { Task { if await disk.prepare() { confirming = true } } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(disk.freeBlocked)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.10)))

            if !disk.messageAtMap, let e = disk.error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let e = disk.measureError { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if !disk.messageAtMap, let d = disk.done {
                HStack {
                    Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(Color.successText)
                    if let log = disk.lastLog {
                        Button(L("Copy as text", "Als Text kopieren")) {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(log, forType: .string)
                        }.controlSize(.small)
                    }
                }
            }
            ForEach(disk.checkErrors.sorted(by: { $0.key < $1.key }), id: \.key) { id, msg in
                Label(DiskText.name(id) + ": " + msg, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }

            if let r = disk.report {
                group(L("Freed by the button", "Räumt der Knopf"), "arrow.3.trianglepath", cats(r, ["auto"]))
                group(Self.decideTitle(checked: disk.checkedAt), "hand.raised", disk.extras.values.filter { $0.kb > 0 }.sorted { $0.kb > $1.kb } + cats(r, Set(r.categories.map(\.action)).subtracting(["auto", "never"])))
                if disk.checkingMerged {
                    HStack {
                        ProgressView(value: disk.checkFraction) { Text(disk.checkProgress ?? L("Checking …", "Wird geprüft …")).font(.caption) }
                            .progressViewStyle(.linear).frame(maxWidth: 320)
                        DiskElapsed(op: "merged")
                        Button(L("Cancel", "Abbrechen")) { disk.cancelChecks() }.controlSize(.small)
                    }
                }
                group(L("Stays", "Bleibt"), "lock", cats(r, ["never"]))
                if let u = r.unassignedKB, u > r.usedKB / 10 {
                    Label(L("Not assigned: \(DiskText.gb(u)) (other users, system data, snapshots, folders not measured here)",
                            "Nicht zugeordnet: \(DiskText.gb(u)) (andere Benutzer, Systemdaten, Snapshots, hier nicht gemessene Ordner)"),
                          systemImage: "questionmark.folder")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let a = r.cached, a, let age = r.ageSec {
                    Text(L("Measured \(age / 60) min ago", "Vor \(age / 60) Min. gemessen")).font(.caption).foregroundStyle(.secondary)
                }
            } else if disk.measuring {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(L("Measuring … (up to 2 minutes)", "Wird gemessen … (bis zu 2 Minuten)"))
                    DiskElapsed(op: "measure")
                }
            }
            Button(L("Measure again", "Neu messen")) { Task { await disk.load(refresh: true); await disk.loadMerged() } }.disabled(disk.measuring || disk.freeing)
        }
        // Tasks of their own: scrolling the section out of the lazy list must not cancel a measurement.
        .onAppear {
            disk.start()
            if disk.report == nil && !disk.measuring { Task { await disk.load(refresh: false) } }
            if disk.extras.isEmpty { Task { await disk.loadMerged() } }
            Task { await disk.loadAutoAll(); await disk.loadTranscriptDays() }
        }
        .sheet(isPresented: $confirming) { DiskFreeConfirm(shown: $confirming) }
        .sheet(isPresented: $pickingCaches) { DiskCachesSheet(shown: $pickingCaches) }
        .sheet(isPresented: Binding(get: { listing != nil }, set: { if !$0 { listing = nil } })) {
            if let id = listing { DiskListSheet(id: id, shown: Binding(get: { listing != nil }, set: { if !$0 { listing = nil } })) }
        }
        .sheet(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) { DiskDetailSheet(kind: detail ?? .trash) }
        .alert(toClear.map { DiskText.clearTitle($0.id) } ?? "",
               isPresented: Binding(get: { toClear != nil }, set: { if !$0 { toClear = nil } }), presenting: toClear) { c in
            Button(DiskText.clearConfirm(c.id, c.kb), role: DiskText.keepsFiles.contains(c.id) ? nil : .destructive) { Task { await disk.clear(c.id) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { c in Text(DiskText.clearWhat(c.id)) }
    }

    nonisolated static func decideTitle(checked: Date?) -> String {
        guard let checked else { return L("You decide", "Entscheidest du") }
        let t = uiTimeOrDay(checked)
        return L("You decide · checked \(t)", "Entscheidest du · geprüft \(t)")
    }

    @ViewBuilder private func group(_ title: String, _ icon: String, _ items: [DiskReport.Category]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(title, systemImage: icon).font(.headline)
                    Spacer()
                    Text(DiskText.gb(items.reduce(0) { $0 + $1.kb })).font(.headline).monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(items) { c in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(DiskText.name(c.id))
                            Text(DiskText.rule(c)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(c.id == "snapshots" ? L("\(c.parts?.count ?? 0) snapshots", "\(c.parts?.count ?? 0) Snapshots") : DiskText.measured(c.kb, timedOut: c.timedOut ?? false, stale: c.stale ?? false))
                            .monospacedDigit()
                            .help((c.timedOut ?? false) ? L("Time ran out while measuring: an older or partial number", "Beim Messen lief die Zeit ab: eine ältere oder unvollständige Zahl") : "")
                        if c.id == "trash" || c.id == "docker-volumes" {
                            Button(L("Details …", "Details …")) { detail = c.id == "trash" ? .trash : .volumes }.controlSize(.small)
                                .accessibilityLabel(L("Details of \(DiskText.name(c.id))", "Details zu \(DiskText.name(c.id))"))
                        }
                        if DiskText.clearable.contains(c.id) && c.kb > 0 {
                            if disk.clearing == c.id {
                                HStack(spacing: 4) { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")); DiskElapsed(op: "clear-" + c.id, short: true) }
                                    .frame(width: 110, alignment: .trailing)
                            } else {
                                Button(DiskText.clearButton(c.id), role: DiskText.keepsFiles.contains(c.id) ? nil : .destructive) { if c.id == "caches" { pickingCaches = true } else { toClear = c } }
                                    .controlSize(.small).frame(width: 110, alignment: .trailing)
                                    .disabled(disk.clearing != nil || disk.freeing)
                                    .accessibilityLabel(DiskText.clearButton(c.id) + " " + DiskText.name(c.id))
                            }
                        } else if DiskText.listed.contains(c.id) && c.kb > 0 {
                            Button(L("Show …", "Zeigen …")) { listing = c.id }
                                .accessibilityLabel(L("Show \(DiskText.name(c.id))", "\(DiskText.name(c.id)) zeigen"))
                                .controlSize(.small).frame(width: 110, alignment: .trailing)
                        }
                    }
                    .padding(.leading, 24)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
        }
    }
}

/// The free space of the last 30 days as a small line, under the bar in the Free Disk Space window.
struct DiskHistoryChart: View {
    @ObservedObject var disk = DiskModel.shared
    let history: DiskHistory

    private var points: [DiskHistory.Point] {
        let cut = Date().addingTimeInterval(-30 * 86400)
        return history.points.filter { $0.date >= cut }
    }

    var body: some View {
        if points.count >= 2 {
            VStack(alignment: .leading, spacing: 2) {
                Chart(points) { p in
                    LineMark(x: .value(L("Time", "Zeit"), p.date), y: .value(L("Free GB", "Frei (GB)"), p.gb))
                        .foregroundStyle(disk.color).interpolationMethod(.monotone)
                    ForEach(disk.cleanups.filter { c in c >= (points.first?.date ?? .distantFuture) }, id: \.self) { c in
                        RuleMark(x: .value(L("Cleaned up", "Aufgeräumt"), c)).foregroundStyle(.green.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.caption2) } }
                .frame(height: 70)
                Text(([L("Free space, last 30 days", "Freier Platz, letzte 30 Tage")] + [disk.trendText, disk.forecastText].compactMap { $0 }).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Decodes what `deploys disk` printed; when that fails the error says what came instead, not "The data couldn't be read".
enum DiskDecode {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch {
            let start = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = start.isEmpty ? L("(nothing)", "(nichts)") : LogTools.maskSecrets(start)
            throw ToolError(message: L("The script's answer could not be read (the app and the script may differ in version). It began with: ",
                                       "Die Antwort des Skripts ließ sich nicht lesen (App und Skript haben vielleicht verschiedene Versionen). Sie begann mit: ") + shown)
        }
    }
}
