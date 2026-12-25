// Deploy Center — The setup screens in the main window (a missing login or the Render key).

import SwiftUI
import AppKit

/// Opens Terminal with one of the few commands the setup screens offer (a `.command` file in the temp folder,
/// so Terminal shows it running). Anything not on the list is refused: a setup screen never runs free text.
enum TerminalRun {
    static let allowed: Set<String> = ["vercel login", "brew install jq", "xcode-select --install", "npm i -g vercel", "npm i -g vercel@latest", "gh auth login", "claude login",
                                       "brew install gh", "brew install node",
                                       CheckTools.brew, CheckTools.npm]
    /// Without Homebrew a "brew install …" fails: the screen then points to brew.sh first.
    static var hasBrew: Bool { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains { FileManager.default.fileExists(atPath: $0) } }
    static let brewSite = URL(string: "https://brew.sh")!
    @discardableResult static func open(_ command: String) -> Bool {
        guard allowed.contains(command) else { return false }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deploy-center-setup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = dir.appendingPathComponent("setup-\(UUID().uuidString.prefix(8)).command")
        let script = "#!/bin/zsh\nrm -f -- \"$0\"\nclear\necho '\(command)'\n\(command)\necho\necho 'Done. You can close this window and go back to Deploy Center.'\n"
        guard (try? script.write(to: file, atomically: true, encoding: .utf8)) != nil,
              (try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)) != nil else { return false }
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                                configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}

/// The tools of the security check (docs/SCAN.md) and the commands that install the missing ones.
enum CheckTools {
    static let brew = "brew install osv-scanner gitleaks semgrep ruff fallow shellcheck"
    static let npm = "npm install -g oxlint oxlint-tsgolint"
    static func commands(_ missing: [String]) -> [String] {
        let node = missing.filter { ["oxlint", "tsgolint"].contains($0) }
        return (missing.count > node.count ? [brew] : []) + (node.isEmpty ? [] : [npm])
    }
}

extension Store {
    /// Reads the access again; true when the check found nothing missing (`ok` says what counts as fine).
    func recheckSetup(_ ok: (Doctor) -> Bool) async -> Bool {
        Tool.forgetSearchPath()
        await start()
        guard doctorError == nil, let d = doctor else { return false }
        return ok(d)
    }
}

/// The words and commands of "Connect Vercel". The CLI comes with npm, so without npm Node.js goes first.
struct VercelSteps {
    let text: String
    let commands: [String]
    let link: (String, URL)?
    init(cli: Bool, npm: Bool, brew: Bool) {
        let node = !cli && !npm
        link = node && !brew ? (L("Open brew.sh", "brew.sh öffnen"), TerminalRun.brewSite) : nil
        commands = cli ? ["vercel login"] : (node ? ["brew install node"] : []) + ["npm i -g vercel", "vercel login"]
        if cli {
            text = L("Log in once in Terminal. The app uses that login.", "Einmal im Terminal anmelden. Die App nutzt diese Anmeldung.")
        } else if !node {
            text = L("Install the Vercel CLI, then log in once in Terminal.", "Vercel-CLI installieren und einmal im Terminal anmelden.")
        } else if brew {
            text = L("You need Node.js first. Then install the Vercel CLI and log in once in Terminal.",
                     "Du brauchst zuerst Node.js. Dann die Vercel-CLI installieren und einmal im Terminal anmelden.")
        } else {
            text = L("You need Node.js first, and Homebrew is not installed. Get Homebrew (brew.sh), then run these in Terminal:",
                     "Du brauchst zuerst Node.js, und Homebrew ist nicht installiert. Hole Homebrew (brew.sh), dann im Terminal nacheinander:")
        }
    }
}

/// "Why deploy by hand?" on the first screens, with a sum, so a new user need not read the README.
struct WhyByHand: View {
    var body: some View {
        DisclosureGroup(L("Why deploy by hand?", "Warum von Hand deployen?")) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("With auto-deploy on, every push starts a build. Example: 5 projects, 20 pushes each a day, 3 minutes per build.",
                       "Mit Auto-Deploy startet jeder Push einen Build. Beispiel: 5 Projekte, je 20 Pushes am Tag, 3 Minuten pro Build."))
                Text(L("Every push: 5 × 20 × 3 = 300 build minutes a day.", "Jeder Push: 5 × 20 × 3 = 300 Build-Minuten am Tag."))
                Text(L("One deploy per project by hand: 5 × 1 × 3 = 15 build minutes a day.",
                       "Ein Deploy je Projekt von Hand: 5 × 1 × 3 = 15 Build-Minuten am Tag."))
                Text(L("You also decide when something goes live.", "Außerdem entscheidest du, wann etwas live geht."))
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Setup: View {
    let title: String
    let text: String
    let commands: [String]
    /// The script's own words, folded away with a copy button and the log.
    var details: String? = nil
    /// An extra link under the commands (Homebrew's site, say).
    var link: (String, URL)? = nil
    /// "Back" to the list, where this screen was asked for and is not forced by a missing login.
    var back: (() -> Void)? = nil
    /// Reads again; true when it is fine now.
    let retry: () async -> Bool
    @Environment(\.openWindow) private var openWindow
    @State private var checking = false
    @State private var result: String?
    /// The keyboard and VoiceOver start on the first command.
    @FocusState private var focusedCommand: String?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "link.circle").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ForEach(commands, id: \.self) { c in
                HStack {
                    Text(c).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    CopyButton(title: L("Copy \(c)", "\(c) kopieren"), systemImage: "doc.on.doc") { c }.buttonStyle(.borderless)
                        .focused($focusedCommand, equals: c)
                    if TerminalRun.allowed.contains(c) {
                        Button(L("Run in Terminal", "Im Terminal ausführen")) { TerminalRun.open(c) }
                            .controlSize(.small)
                            .help(L("Opens Terminal and runs this one command", "Öffnet das Terminal und führt genau diesen Befehl aus"))
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
                // One group per command: VoiceOver reads the command with its buttons.
                .accessibilityElement(children: .contain)
            }
            if let link { Button(link.0) { SafeLink.open(link.1) }.buttonStyle(.link) }
            if let details {
                DisclosureGroup(L("Details", "Details")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(details).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            CopyButton(title: L("Copy the error", "Fehler kopieren")) { LogTools.maskSecrets(details) }
                            Button(L("Open the error log", "Fehlerprotokoll öffnen")) { Log.reveal() }
                        }.controlSize(.small)
                    }
                }.font(.caption)
            }
            HStack(spacing: 8) {
                Button(L("Done – check again", "Fertig – nochmal prüfen")) {
                    checking = true; result = nil
                    Task {
                        let ok = await retry()
                        checking = false
                        result = RecheckResult.text(stillMissing: !ok)
                        AccessibilityNotification.Announcement(result ?? "").post()
                    }
                }
                .buttonStyle(.borderedProminent).disabled(checking)
                if checking { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            if let back { Button(L("Back to the list", "Zurück zur Liste"), action: back) }
            if let result { Text(result).font(.caption).foregroundStyle(.secondary).accessibilityLabel(result) }
            Button(L("Try with sample projects first", "Erst mit Beispielprojekten ausprobieren")) { openWindow(id: "sample") }.buttonStyle(.link)
            Text(ConnectNotes.readOnly).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            WhyByHand()
        }
        .padding(30).frame(maxWidth: 460).frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($focusedCommand, commands.first)
        .overlay(alignment: .topTrailing) { HelpButton(topic: .setup).buttonStyle(.borderless).padding(12) }
    }
}

/// Under "All" when no platform is connected yet: one screen with a button per platform, instead of
/// "no projects" (which would say the account is empty).
struct NothingConnectedView: View {
    @ObservedObject var store: Store
    let platforms: [Platform]
    /// The enabled providers without a setup screen here (Netlify, Fly.io, …): each has its own tab.
    var others: [ProviderInfo] = []
    var show: (String) -> Void = { _ in }
    let connect: (Platform) -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "link.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(L("Nothing connected yet", "Noch nichts verbunden")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(L("Connect Vercel or Render to see your projects here.", "Verbinde Vercel oder Render, dann siehst du hier deine Projekte."))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            ForEach(platforms) { p in
                HStack(spacing: 10) {
                    Button(L("Connect \(p.rawValue)", "\(p.rawValue) verbinden")) { connect(p) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel(L("Set up \(p.rawValue)", "\(p.rawValue) einrichten"))
                    // Not the last one: with every platform off the window would have nothing to show.
                    Button(L("Don't use \(p.rawValue)", "\(p.rawValue) nicht verwenden")) {
                        Task { await store.switchProvider(p.cli, on: false) }
                    }
                    .buttonStyle(.link).disabled(platforms.count < 2)
                    .help(L("Switches this platform off in Deploy Center. You can switch it on again in Settings.",
                            "Schaltet diese Plattform in Deploy Center aus. Du kannst sie in den Einstellungen wieder einschalten."))
                }
            }
            if !others.isEmpty {
                Text(L("Your other platforms have their own tabs:", "Deine anderen Plattformen haben eigene Tabs:"))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ForEach(others) { p in Button(L("Show \(p.label)", "\(p.label) anzeigen")) { show(p.id) } }
            }
            Text(ConnectNotes.readOnly).font(.callout).multilineTextAlignment(.center)
            DisclosureGroup(L("What happens when I connect?", "Was passiert beim Verbinden?")) {
                Text(ConnectNotes.whatHappens).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            WhyByHand()
            Button(L("Try with sample projects first", "Erst mit Beispielprojekten ausprobieren")) { openWindow(id: "sample") }.buttonStyle(.link)
        }
        .padding(30).frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { HelpButton(topic: .setup).buttonStyle(.borderless).padding(12) }
    }
}

/// No projects although connected: the usual reasons, each with a way to check.
struct EmptyAccountView: View {
    @ObservedObject var store: Store
    let scopes: [Platform]
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray").font(.system(size: 34)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(L("No projects here", "Keine Projekte hier")).font(.headline)
            Text(L("This account has no projects on \(scopes.map(\.rawValue).joined(separator: " or ")). Maybe the wrong team or scope is selected.",
                   "Dieses Konto hat keine Projekte bei \(scopes.map(\.rawValue).joined(separator: " oder ")). Vielleicht ist das falsche Team oder der falsche Scope gewählt."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button(L("Reload", "Neu laden")) { Task { for p in scopes { await store.load(p, fresh: true) } } }
                ForEach(scopes) { p in
                    Button(L("Open \(p.rawValue) dashboard", "\(p.rawValue)-Dashboard öffnen")) {
                        SafeLink.open(p == .vercel ? URL(string: "https://vercel.com/dashboard")! : URL(string: "https://dashboard.render.com")!)
                    }
                }
            }
            HStack {
                Button(L("Check team / scope", "Team / Scope prüfen")) { store.openSettings(.platforms) }
                Button(L("Sample projects", "Beispielprojekte")) { openWindow(id: "sample") }
            }
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "Checking access …", and after 15 seconds an honest "this takes long" with a way to try again.
struct CheckingAccessView: View {
    let again: () -> Void
    @State private var since = Date()
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            VStack(spacing: 10) {
                ProgressView(L("Checking access …", "Prüfe Zugang …"))
                if SlowCheck.isSlow(since: since, now: ctx.date) {
                    Text(L("This takes longer than usual. Is the Mac online?", "Das dauert länger als sonst. Ist der Mac online?"))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(L("Try again", "Nochmal versuchen")) { since = Date(); again() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// "Test key": one read at Render with the typed key. The key is only in the request's header,
/// never in a log, on a command line or saved.
enum RenderKeyTest {
    static func request(_ key: String) -> URLRequest? {
        guard let clean = Accounts.cleanKey(key), let url = URL(string: "https://api.render.com/v1/services?limit=1") else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("Bearer " + clean, forHTTPHeaderField: "Authorization")
        return r
    }
    /// The HTTP status, nil when nothing answered.
    static func status(_ request: URLRequest) async -> Int? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        return ((try? await session.data(for: request, delegate: PublicRedirectDelegate()))?.1 as? HTTPURLResponse)?.statusCode
    }
    static func verdict(code: Int?) -> (ok: Bool, text: String) {
        switch code {
        case 200?: return (true, L("Render accepts this key. It is not saved yet.", "Render nimmt diesen Key an. Er ist noch nicht gespeichert."))
        case 401?, 403?: return (false, KeyProblem.wrong.text)
        case nil: return (false, KeyProblem.offline.text)
        default:
            let n = code ?? 0
            return (false, L("Render answered \(n). The key was not checked.", "Render antwortet mit \(n). Der Key wurde nicht geprüft."))
        }
    }
}

struct RenderKeySetup: View {
    @ObservedObject var store: Store
    var onSaved: () -> Void = {}
    var back: (() -> Void)? = nil
    @State private var key = ""
    @State private var error: String?
    @State private var saving = false
    @State private var testing = false
    @State private var tested: (ok: Bool, text: String)?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "key.fill").font(.system(size: 36)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(L("Connect Render", "Render verbinden")).font(.title2.weight(.semibold))
            Text(L("Create an API key at dashboard.render.com → Account Settings → API Keys and paste it here. It is stored in your macOS keychain, nowhere else.",
                   "Erstelle einen API-Key unter dashboard.render.com → Account Settings → API Keys und füge ihn hier ein. Er wird nur im macOS-Schlüsselbund gespeichert."))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            SecureField(L("Render API key", "Render-API-Key"), text: $key, prompt: Text("rnd_…"))
                .textFieldStyle(.roundedBorder).frame(minWidth: 280, idealWidth: 320, maxWidth: 420)
                .onSubmit { if canSave { save() } }
                // The answer about the old key says nothing about the edited one.
                .onChange(of: key) { _, _ in tested = nil; error = nil }
            if let tested {
                if tested.ok { Text(tested.text).font(.caption).foregroundStyle(.secondary) }
                else { ErrorText(tested.text).multilineTextAlignment(.center) }
            }
            if !key.isEmpty && !looksRight {
                Text(L("A Render API key starts with rnd_.", "Ein Render-API-Key beginnt mit rnd_."))
                    .font(.caption).foregroundStyle(Color.warningText)
            }
            if let error {
                let problem = KeyProblem.classify(error)
                ErrorText(problem == .other ? error : problem.text).multilineTextAlignment(.center)
                HStack {
                    Button(L("How to create a key", "So erstellst du einen Key")) { SafeLink.open(KeyProblem.guideURL) }.buttonStyle(.link)
                    if problem == .keychainLocked {
                        Button(L("Open Keychain Access", "Schlüsselbundverwaltung öffnen")) {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Keychain Access.app"))
                        }.buttonStyle(.link)
                    }
                }.font(.caption)
            }
            if let back { Button(L("Back to the list", "Zurück zur Liste"), action: back) }
            HStack {
                // Offered when the clipboard holds text: only its type is checked on a redraw. The text is read
                // on the click and taken only when it looks like a Render key.
                if key.isEmpty, NSPasteboard.general.availableType(from: [.string]) != nil {
                    Button(L("Paste key", "Key einfügen")) {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           clip.hasPrefix("rnd_"), clip.count >= 10, clip.count < 200 { key = clip }
                    }
                }
                Button(L("Open Render", "Render öffnen")) {
                    NSWorkspace.shared.open(URL(string: "https://dashboard.render.com/u/settings#api-keys")!)
                }
                Button(testing ? L("Testing …", "Teste …") : L("Test key", "Key testen")) { test() }
                    .disabled(!canSave || testing)
                    .help(L("Asks Render whether it accepts the key. Nothing is saved.", "Fragt Render, ob der Key angenommen wird. Nichts wird gespeichert."))
                Button(saving ? L("Saving …", "Speichere …") : L("Save key", "Key speichern")) { save() }
                    .buttonStyle(.borderedProminent).disabled(!canSave)
            }
            Button(L("Try with sample projects first", "Erst mit Beispielprojekten ausprobieren")) { openWindow(id: "sample") }.buttonStyle(.link)
            Text(ConnectNotes.readOnly).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(30).frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { HelpButton(topic: .setup).buttonStyle(.borderless).padding(12) }
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var looksRight: Bool { trimmed.hasPrefix("rnd_") && trimmed.count >= 10 }
    private var canSave: Bool { looksRight && !saving }
    private func test() {
        guard let request = RenderKeyTest.request(key) else { return }
        testing = true; tested = nil
        let asked = key
        Task {
            let code = await RenderKeyTest.status(request)
            testing = false
            // An answer about a key that was edited meanwhile says nothing about the new one.
            guard asked == key else { return }
            let r = RenderKeyTest.verdict(code: code)
            tested = r
            AccessibilityNotification.Announcement(r.text).post()
        }
    }
    private func save() {
        saving = true
        Task {
            error = await store.saveRenderKey(key); saving = false
            if error == nil {
                key = ""; onSaved()
                AccessibilityNotification.Announcement(L("Render key saved", "Render-Key gespeichert")).post()
            }
        }
    }
}
