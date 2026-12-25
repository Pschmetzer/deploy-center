// Settings, top part: the problem banner, the Mac link, the key fields and "Test the keys" (IDEEN-74 ui C).

import SwiftUI

extension SettingsView {
    /// The toast lies under this sheet: an error is shown here as text, not only said to VoiceOver (IDEEN-12 C11).
    @ViewBuilder var problemSection: some View {
        if let m = store.message, store.messageIsError {
            Section {
                Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.errorText)
                    .textSelection(.enabled)
                    .contextMenu { Button(L("Copy", "Kopieren")) { Clip.copy(m) } }
                Button(L("Dismiss the message", "Hinweis ausblenden")) { store.message = nil }
            } header: { Text(L("Problem", "Problem")).accessibilityAddTraits(.isHeader) }
        }
    }

    /// No key and no Mac yet: connecting is the quickest start, so its button stands out (IDEEN-74 ui 1242).
    var nothingSetUp: Bool { store.linked == nil && !Key.allCases.contains { store.ownToken($0) != nil } }

    @ViewBuilder var macSection: some View {
        Section {
            if let why = PhoneStore.linkRefusal {
                Label(why, systemImage: "lock.shield").foregroundStyle(.secondary)
            } else if store.linked != nil && !store.ignoreLink {
                Label(L("Connected to the Mac (iCloud Keychain)", "Mit dem Mac verbunden (iCloud-Schlüsselbund)"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.successText)
                if store.linkedMacs.count > 1 {
                    Picker(L("Keys from", "Schlüssel von"), selection: Binding(get: { store.linkedMac ?? "" }, set: { store.chooseMac($0) })) {
                        ForEach(store.linkedMacs) { mac in Text(NameMask.on ? "Mac" : mac.name).tag(mac.id) }
                    }
                }
                if let at = store.linked?.updated {
                    Text(L("Keys synced ", "Schlüssel abgeglichen ") + at.formatted(.relative(presentation: .named).locale(appLocale))).font(.footnote).foregroundStyle(.secondary)
                }
            } else if store.linked != nil {
                Label(L("Mac keys paused on this iPhone", "Mac-Schlüssel auf diesem iPhone pausiert"), systemImage: "pause.circle").foregroundStyle(.secondary)
            }
            if nothingSetUp {
                Button { connect = true } label: { Label(L("Connect to the Mac …", "Mit dem Mac verbinden …"), systemImage: "laptopcomputer.and.iphone") }
                    .prominentRow()
            } else {
                Button { connect = true } label: {
                    Label(store.linked == nil ? L("Connect to the Mac …", "Mit dem Mac verbinden …")
                          : store.ignoreLink ? L("Use the Mac's keys again …", "Mac-Schlüssel wieder nutzen …")
                          : L("Mac connection …", "Verbindung zum Mac …"), systemImage: "laptopcomputer.and.iphone")
                }
            }
        } header: {
            // On an iPad "Mac" alone could be read as a device; it is the Mac app (IDEEN-74 ui 1216).
            Text(isPad ? L("Mac app", "Mac-App") : "Mac").id(SettingsSection.mac)
        } footer: {
            Text(L("Keys from the Mac are used when a field below is empty. A key typed here wins. Clear a field to use the Mac's key again.",
                   "Schlüssel vom Mac gelten, wenn ein Feld unten leer ist. Ein hier eingetragener Schlüssel hat Vorrang. Leere ein Feld, um wieder den Schlüssel vom Mac zu nutzen."))
        }
    }

    // MARK: Key fields

    /// The short label left of a field; the field's name is said in full to VoiceOver (IDEEN-74 ui 1062).
    func shortName(_ k: Key) -> String {
        switch k {
        case .vercel: "Vercel"
        case .vercelTeam: L("Team id", "Team-ID")
        case .render: "Render"
        case .github: "GitHub"
        }
    }
    func host(_ k: Key) -> String { k == .render ? "Render" : k == .github ? "GitHub" : "Vercel" }

    /// The shape problem of a typed field, shown under it as soon as the field is left (IDEEN-74 ui 1069, 1070).
    func shapeProblem(_ k: Key) -> String? {
        guard focus != k else { return nil }
        let v = fields[k] ?? ""
        return TokenShape.problem(v, kind: kind(k))
    }
    @ViewBuilder func hint(_ k: Key) -> some View {
        if focus != k, let why = shapeProblem(k), !(fields[k] ?? "").isEmpty {
            Text(why).font(.footnote).foregroundStyle(Color.errorText)
        }
    }
    /// Return moves on to the next field; in the last one it saves (IDEEN-74 ui 1064).
    func next(after k: Key) {
        switch k {
        case .vercel: focus = .vercelTeam
        case .vercelTeam: focus = .render
        case .render: focus = .github
        case .github: focus = nil
        }
    }
    /// A small clear button, shown only when the field has text (IDEEN-74 ui 1066).
    @ViewBuilder func clearButton(_ k: Key) -> some View {
        if !(fields[k] ?? "").isEmpty {
            Button { fields[k] = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Clear the field", "Feld leeren"))
        }
    }

    func placeholder(_ k: Key) -> String {
        switch k {
        case .vercel: L("Token", "Token")
        case .vercelTeam: L("team_… (optional)", "team_… (optional)")
        case .render: L("API key", "API-Schlüssel")
        case .github: L("Token (optional)", "Token (optional)")
        }
    }

    @ViewBuilder func input(_ k: Key) -> some View {
        // No password content type: iOS would offer to save the tokens in iCloud Passwords, against "never synced".
        let prompt = placeholder(k)
        Group {
            if k == .vercelTeam {
                TextField(prompt, text: field(k)).textInputAutocapitalization(.never).autocorrectionDisabled()
            } else {
                SecureField(prompt, text: field(k)).textContentType(nil)
            }
        }
        // The team id is no secret, but it names the customer in a screenshot (IDEEN-74 ui 1229).
        .privacySensitive()
        .keyboardType(.asciiCapable).focused($focus, equals: k)
        .submitLabel(k == .github ? .done : .next)
        .onSubmit { if k == .github { if save() { finish() } } else { next(after: k) } }
        .accessibilityLabel(name(k))
    }

    /// One key: label, field, where it comes from, paste and clear, and below it what is known about it.
    @ViewBuilder func keyRow(_ k: Key) -> some View {
        let value = fields[k] ?? ""
        LabeledContent {
            HStack(spacing: 4) {
                input(k)
                // Where the key comes from, as a small tag: the placeholder was cut in Split View (IDEEN-74 ui 1071).
                if value.isEmpty, store.linkedToken(k) != nil {
                    Text(L("from the Mac", "vom Mac")).font(.caption2).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: Capsule()).fixedSize()
                }
                clearButton(k)
                // One tap instead of a long press in a secure field; the clipboard is cleared on saving (IDEEN-74 ui 1067).
                if value.isEmpty {
                    PasteButton(payloadType: String.self) { got in
                        let v = (got.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        DispatchQueue.main.async { if !v.isEmpty { fields[k] = v } }
                    }
                    .labelStyle(.iconOnly).buttonBorderShape(.capsule)
                    .accessibilityLabel(L("Paste into ", "Einfügen in ") + name(k))
                }
            }
        } label: { Text(shortName(k)).accessibilityHidden(true) }
        hint(k)
        // A saved key shows when it was saved, never a part of it (IDEEN-74 ui 1068).
        if !value.isEmpty, value == saved[k], k != .vercelTeam, let at = KeyHealth.savedAt(k.rawValue) {
            let day = at.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(appLocale))
            Text(L("Saved on \(day)", "Gesichert am \(day)")).font(.footnote).foregroundStyle(.secondary)
        }
        // The shortest way to the right token (IDEEN-74 ui 1078).
        if value.isEmpty, k != .vercelTeam, let u = SettingsLogic.tokenPage(host(k)) {
            external(L("Create a \(host(k)) token …", "\(host(k))-Token erstellen …"), u).font(.footnote)
        }
        if value.isEmpty, k == .github, let id = ManagedConfig.current.githubOAuthClientId {
            GitHubSignIn(clientId: id) { fields[.github] = $0 }
        }
    }

    /// One line: where each key comes from right now ("Vercel: from the Mac · Render: typed · GitHub: none").
    /// A typed key that is not saved yet says so (IDEEN-74 ui 1098).
    var activeKeys: String {
        func src(_ k: Key) -> String {
            let typed = fields[k] ?? ""
            if !typed.isEmpty, typed != (saved[k] ?? "") { return L("typed (not saved yet)", "eingetragen (noch nicht gesichert)") }
            if let own = store.ownToken(k), !own.isEmpty { return L("on this iPhone", "auf diesem iPhone") }
            if store.linkedToken(k) != nil { return L("from the Mac", "vom Mac") }
            return k == .github ? L("none (optional)", "keiner (optional)") : L("none", "keiner")
        }
        return "Vercel: \(src(.vercel)) · Render: \(src(.render)) · GitHub: \(src(.github))"
    }

    @ViewBuilder var keysSection: some View {
        Section {
            if captured {
                // Recording or mirroring the screen: the fields are covered, so no key ends up in a video (IDEEN-74 ui 1230).
                Label(L("Keys are hidden while the screen is recorded or mirrored.", "Schlüssel sind verdeckt, solange der Bildschirm aufgenommen oder gespiegelt wird."),
                      systemImage: "eye.slash").foregroundStyle(.secondary)
            } else {
                ForEach(Key.allCases, id: \.self) { k in keyRow(k) }
                // Several teams: pick one by name instead of copying team_… from the website (IDEEN-74 ui 1092).
                if !teamChoices.isEmpty {
                    Picker(L("Vercel team", "Vercel-Team"), selection: field(.vercelTeam)) {
                        Text(L("Personal account", "Persönliches Konto")).tag("")
                        ForEach(teamChoices, id: \.id) { t in Text(t.name).tag(t.id) }
                    }
                }
            }
            if !writeScopes.isEmpty {
                Label(L("This GitHub token can also write (\(writeScopes.joined(separator: ", "))). The app only reads: a fine-grained, read-only token for contents and pull requests is enough.",
                        "Dieses GitHub-Token darf auch schreiben (\(writeScopes.joined(separator: ", "))). Die App liest nur: Ein fein granulares Nur-Lese-Token für Inhalte und Pull Requests genügt."),
                      systemImage: "exclamationmark.shield").font(.footnote).foregroundStyle(Color.warningText)
                    .accessibilityLabel(L("Warning: ", "Warnung: ") + L("This GitHub token can also write. A read-only token is enough.", "Dieses GitHub-Token darf auch schreiben. Ein Nur-Lese-Token genügt."))
                // The warning leads somewhere (IDEEN-74 ui 1080).
                if let u = SettingsLogic.tokenPage("GitHub") { external(L("Create a read-only token …", "Nur-Lese-Token erstellen …"), u).font(.footnote) }
            }
            // A fine-grained token sends no scopes: no warning above does not mean it only reads.
            if KeyPolicy.kind(of: store.token(.github) ?? "") == .githubFineGrained {
                Text(L("GitHub does not say what a fine-grained token may do. Check on GitHub that it only reads.",
                       "GitHub sagt nicht, was ein fein granulares Token darf. Prüfe auf GitHub, dass es nur liest."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button { testRun += 1 } label: {
                // A label with the spinner as its icon wraps cleanly at the largest text sizes (IDEEN-74 ui 1215).
                Label {
                    Text(dirty ? L("Test what you typed", "Eingaben testen") : L("Test the keys", "Schlüssel testen"))
                } icon: {
                    if testing { ProgressView().accessibilityLabel(L("Testing", "Wird getestet")) } else { Image(systemName: "checkmark.seal") }
                }
            }
            .disabled(testing)
            .onChange(of: fields) { old, new in
                testResults = []    // a result must not stand next to a changed key
                if old[.vercel] != new[.vercel] { teamChoices = [] }
                if old[.github] != new[.github] { typedScopes = nil }
            }
            ForEach(Array(testResults.enumerated()), id: \.element.id) { i, r in resultRow(r, index: i) }
            // Nothing to test and nothing connected: the demo shows what the app does (IDEEN-74 ui 1221).
            if testResults.count == 1, testResults[0].host.isEmpty, nothingSetUp, !store.demo {
                Button(L("Try the demo", "Demo ansehen")) { store.demo = true }
            }
        } header: { Text(L("Keys", "Schlüssel")).id(SettingsSection.keys) } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(activeKeys).accessibilityIdentifier("activeKeys")
                    .accessibilityLabel(activeKeys.replacingOccurrences(of: " · ", with: ", "))
                Text(L("Keys typed here stay on this device, never synced. Sent only to api.vercel.com, api.render.com and api.github.com. The GitHub token is needed only for private repos. Team id: Vercel → Team Settings → General, starts with team_.",
                       "Hier eingetragene Schlüssel bleiben auf diesem Gerät, nie synchronisiert. Gesendet nur an api.vercel.com, api.render.com und api.github.com. Das GitHub-Token brauchst du nur für private Repos. Team-ID: bei Vercel unter Team-Einstellungen → Allgemein, beginnt mit team_."))
            }
        }
    }

    /// One test answer: symbol and color for success or failure, the time, selectable text (IDEEN-74 ui 1086, 1088, 1214).
    @ViewBuilder func resultRow(_ r: KeyTestResult, index: Int) -> some View {
        let time = r.at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(appLocale))
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(r.line).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } icon: {
                Image(systemName: r.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.ok ? Color.successText : Color.errorText)
            }
            Text(L("checked at \(time)", "geprüft um \(time)")).font(.caption2).foregroundStyle(.secondary)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
        .accessibilityLabel((r.ok ? L("OK: ", "OK: ") : L("Problem: ", "Problem: ")) + r.line)
        .accessibilityFocused($resultFocus, equals: index)
        // A refused key: straight to where a new one is made (IDEEN-74 ui 1220).
        if let u = r.fixURL { external(r.ok ? L("Authorise the token …", "Token autorisieren …") : L("Create a new key …", "Neuen Schlüssel erstellen …"), u).font(.footnote) }
    }

    // MARK: Test

    /// The typed key, else the Mac's; none for a host the MDM's allowedProviders leaves out.
    func pick(_ k: Key) -> String? {
        guard ManagedConfig.current.providerAllowed(k.provider) else { return nil }
        let typed = (fields[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? store.linkedToken(k) : typed
    }

    /// A cheap read per key, all three at once (IDEEN-74 ui 1089): who it belongs to, or why it fails.
    func test() async {
        testing = true; defer { testing = false }
        testResults = []
        let v = pick(.vercel), r = pick(.render), g = pick(.github)
        // The team of the token tested: a typed token goes with the typed team only, never with the Mac's.
        let typedVercel = !(fields[.vercel] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let typedTeam = (fields[.vercelTeam] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let t: String? = typedVercel ? (typedTeam.isEmpty ? nil : typedTeam) : pick(.vercelTeam)
        // After three refused keys in a row a host rests for a minute.
        var resting: [KeyTestResult] = []
        func open(_ host: String, _ key: String?) -> String? {
            guard key != nil, let seconds = KeyTestLock.wait(host) else { return key }
            resting.append(KeyTestResult(host: host, ok: false, text: L("Refused three times. Try again in \(seconds) s.", "Dreimal abgelehnt. In \(seconds) s erneut versuchen."), at: Date()))
            return nil
        }
        // Decided before the child tasks: an async let's arguments run inside them.
        let ov = open("Vercel", v), or = open("Render", r), og = open("GitHub", g)
        async let vr = vercelTest(ov, team: t)
        async let rr = renderTest(or)
        async let gr = githubTest(og)
        let asked = [await vr, await rr, await gr].compactMap { $0 }
        if Task.isCancelled { return }    // the page was closed
        for a in asked { KeyTestLock.note(a.host, refused: !a.ok && a.fixURL != nil) }
        let all = asked + resting
        testResults = all.isEmpty
            ? [KeyTestResult(host: "", ok: false, text: L("No key to test. Enter one above or connect the Mac.", "Kein Schlüssel zum Testen. Trag oben einen ein oder verbinde den Mac."), at: Date())]
            : KeyTestResult.merged(all)
        AccessibilityNotification.Announcement(testResults.map(\.line).joined(separator: ". ")).post()
        // Felt, and found by VoiceOver: the focus goes to the first answer (IDEEN-74 ui 1094).
        if Haptics.on { UINotificationFeedbackGenerator().notificationOccurred(testResults.allSatisfy(\.ok) ? .success : .error) }
        try? await Task.sleep(for: .milliseconds(300))
        resultFocus = 0
    }

    func failure(_ host: String, _ error: Error) -> KeyTestResult {
        KeyTestResult(host: host, ok: false, text: SettingsLogic.testError(error), at: Date(),
                      fixURL: SettingsLogic.isRefused(error) ? SettingsLogic.tokenPage(host) : nil)
    }

    func vercelTest(_ v: String?, team t: String?) async -> KeyTestResult? {
        guard let v else { return nil }
        do {
            // No team typed: the one team the token sees, as the list does; with several, say so and offer them.
            var team = t, note = ""
            if team == nil {
                let r = try await Vercel.resolveTeam(token: v)
                team = r.id
                if r.teams > 1 {
                    note = L(" · personal account; \(r.teams) teams: pick one below or enter a team id", " · persönliches Konto; \(r.teams) Teams: unten eins wählen oder eine Team-ID eintragen")
                    teamChoices = (try? await Vercel.teams(token: v)) ?? []
                }
            }
            let client = Vercel(token: v, team: team)
            let start = Date()
            let who = try await client.whoami()
            let took = timing(start)
            // A typed team id is asked about too: a typo would otherwise only show as an empty list.
            if let id = t {
                do { note = " · " + L("Team: ", "Team: ") + (try await Vercel(token: v, team: id).teamName()) }
                catch { return KeyTestResult(host: "Vercel", ok: false, text: SettingsLogic.testError(error, teamLookup: true), at: Date()) }
            }
            if let info = await client.tokenInfo() {
                note += " · " + (info.scope == "team" ? L("Token of a team", "Token eines Teams") : L("Personal token: the whole account", "Persönliches Token: das ganze Konto"))
                if let end = info.expires { note += " · " + L("Token ", "Token ") + KeyHealth.expiryText(KeyHealth.expiry(of: end)) }
                // Only the saved key's expiry is remembered and warned about, not a typed one's.
                if v == store.ownToken(.vercel) { KeyHealth.noteExpiry(host: "api.vercel.com", info.expires) }
            }
            if await client.requiresSSO() {
                note += " · " + L("The team asks for SAML SSO: a token made without it is refused, create a new one after signing in with SSO.",
                                  "Das Team verlangt SAML-SSO: Ein ohne SSO erstelltes Token wird abgelehnt, nach der Anmeldung mit SSO neu erstellen.")
            }
            // Separate lines instead of " · ": a long team name wraps in Split View (IDEEN-74 ui 1243).
            return KeyTestResult(host: "Vercel", ok: true, text: SettingsLogic.lines(who + note) + "\n" + took, at: Date())
        } catch {
            var r = failure("Vercel", error)
            // A team with SAML refuses a token made without it, and then nothing about the team can be asked.
            if (error as? APIError)?.status == 403 {
                r.text += "\n" + L("If the team uses SAML SSO, create a new token after signing in with SSO.",
                                   "Nutzt das Team SAML-SSO, nach der Anmeldung mit SSO ein neues Token erstellen.")
            }
            return r
        }
    }

    func renderTest(_ r: String?) async -> KeyTestResult? {
        guard let r else { return nil }
        do {
            let start = Date()
            let who = try await Render(key: r).whoami()
            return KeyTestResult(host: "Render", ok: true, text: SettingsLogic.lines(who) + "\n" + timing(start), at: Date())
        } catch { return failure("Render", error) }
    }

    /// How long the host took: a slow answer is the network, not the key.
    func timing(_ start: Date) -> String { KeyPolicy.diagnosis(status: 200, milliseconds: Int(Date().timeIntervalSince(start) * 1000)) }

    func githubTest(_ g: String?) async -> KeyTestResult? {
        guard let g else { return nil }
        do {
            let start = Date()
            var text = try await GitHub(token: g).whoami()
            text += "\n" + timing(start)
            // The list of organisations carries GitHub's word about single sign-on.
            // Which organisations the token sees: a missing one explains missing repositories.
            if let orgs = try? await GitHub(token: g).orgs(), !orgs.isEmpty {
                text += "\n" + L("Organisations: ", "Organisationen: ") + orgs.joined(separator: ", ")
            }
            var authorize: URL?
            switch KeyHealth.sso {
            case .required(let url):
                authorize = url
                text += "\n" + L("An organisation asks to authorise this token for SAML SSO.", "Eine Organisation verlangt, dieses Token für SAML-SSO zu autorisieren.")
            case .partial(let ids):
                text += "\n" + L("\(ids.count) organisation(s) hidden: the token is not authorised for their SAML SSO.",
                                 "\(ids.count) Organisation(en) ausgeblendet: Das Token ist für deren SAML-SSO nicht autorisiert.")
            case nil: break
            }
            // When the token ends, if GitHub said so (IDEEN-74 ui 1246).
            if let end = KeyHealth.expires(host: "api.github.com") { text += "\n" + KeyHealth.expiryText(KeyHealth.expiry(of: end)) }
            // A typed token's rights are checked before it is saved (IDEEN-74 ui 1205).
            let typed = (fields[.github] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty, typed != saved[.github] { typedScopes = await GitHub(token: typed).scopes() ?? [] }
            return KeyTestResult(host: "GitHub", ok: true, text: text, at: Date(), fixURL: authorize)
        } catch { return failure("GitHub", error) }
    }

    /// A link that leaves the app: the arrow says Safari opens; a long press copies it (IDEEN-74 ui 1233).
    func external(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack { Text(title); Spacer(); Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
        .contextMenu { Button { Clip.copy(url) } label: { Label(L("Copy link", "Link kopieren"), systemImage: "doc.on.doc") } }
    }
}
