// Settings → "Data of this app": what lies on this iPhone, and a way to clear the cached part.
// The logic is in AppDataLogic.swift; the pinned projects page and the helpers are in AppDataParts.swift.

import CFNetwork
import SwiftUI
import UniformTypeIdentifiers

/// The settings file for the system's "Save to Files" sheet.
struct SettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// The diagnostics text, made only when it is shared or looked at: not at every redraw over 200 projects.
struct DiagnosticsText: Transferable {
    let make: @MainActor @Sendable () -> String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { item in Data(await item.make().utf8) }
    }
}

/// What the last action did, with a symbol and a color (IDEEN-74 ui 1279).
struct DataOutcome: Equatable {
    var ok: Bool
    var text: String
    /// Offered after an import: puts back what was there before (IDEEN-74 ui 1290).
    var canUndo = false
}

struct AppDataView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var histories = 0
    @State private var projects = 0
    @State private var listAt: Date?
    @State private var pins = 0
    @State private var recent = 0
    /// Nil while it is measured off the main thread (IDEEN-74 ui 1307).
    @State private var cacheBytes: Int?
    /// Diagnostics.auditLines, read off the main thread.
    @State private var auditLines: [String] = []
    @State private var hidden = 0
    @State private var muted = 0
    @State private var notes = 0
    @State private var logs = 0
    @State private var inbox = 0
    @State private var confirm = false
    @State private var confirmReset = false
    @State private var confirmHandBack = false
    @State private var auditExport: [URL] = []
    @State private var auditBytes = 0
    @State private var export: SettingsDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: SettingsFile?
    @State private var outcome: DataOutcome?
    /// The state before the last import, for "Undo".
    @State private var before: SettingsFile?

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var bytes: Int { cacheBytes ?? 0 }
    private var nothingSaved: Bool {
        AppDataLogic.nothingSaved(listSaved: listAt != nil, histories: histories, recent: recent, pins: pins, hidden: hidden, muted: muted, notes: notes, logs: logs)
    }

    var body: some View {
        Form {
            if let outcome { outcomeSection(outcome) }
            if nothingSaved {
                // The first start: one calm line instead of a page of zeros (IDEEN-74 ui 1302).
                Section { Text(L("Nothing saved yet.", "Noch nichts gespeichert.")).foregroundStyle(.secondary) }
            } else {
                cacheSection
                choicesSection
            }
            backupSection
            diagnosticsSection
            Section {
                Button(L("Clear the cache …", "Zwischenspeicher leeren …"), role: .destructive) { confirm = true }
                    .disabled(histories == 0 && listAt == nil && recent == 0 && bytes == 0)
                // Back to the defaults without touching keys or protection (IDEEN-74 ui 1304).
                Button(L("Reset settings …", "Einstellungen zurücksetzen …"), role: .destructive) { confirmReset = true }
            } footer: {
                // The consequences, before the tap (IDEEN-74 ui 1300).
                Text(L("Clearing keeps pins, notes and keys. Resetting puts sorting, quiet hours, summaries and tips back to the defaults; keys and protection stay.",
                       "Leeren behält Angeheftete, Notizen und Schlüssel. Zurücksetzen stellt Sortierung, Ruhezeiten, Berichte und Tipps auf Standard; Schlüssel und Schutz bleiben."))
            }
            Section {
                if !auditExport.isEmpty {
                    ShareLink(items: auditExport) { Label(L("Share the audit log", "Audit-Log teilen"), systemImage: "paperplane") }.managedShare()
                }
                Button(L("Hand the device back …", "Gerät zurückgeben …"), role: .destructive) { confirmHandBack = true }
            } footer: {
                Text(L("Deletes everything this app keeps here, keys and audit log included. Export the audit log first if it is needed.",
                       "Löscht alles, was diese App hier speichert, samt Schlüsseln und Audit-Log. Vorher das Audit-Log exportieren, falls es gebraucht wird."))
            }
        }
        .labeledContentStyle(StackedAtLargeSizes(stacked: typeSize.isAccessibilitySize))    // IDEEN-74 ui 1309
        // iPad: lines of a readable length (IDEEN-74 ui 1303).
        .frame(maxWidth: isPad ? 700 : CGFloat.infinity)
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("Data of this app", "Daten dieser App"))
        // At the largest text sizes the big title would take two lines of the screen.
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
        // Both file sheets on the form: two siblings with one each do not always both open (IDEEN-74 ui 1278).
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: AppDataLogic.exportName()) { r in
            switch r {
            case .success: show(DataOutcome(ok: true, text: L("Settings saved.", "Einstellungen gesichert.")))
            // Canceling in the sheet is no error (IDEEN-74 ui 1275); a real one says why (1276).
            case .failure(let e):
                if (e as? CocoaError)?.code == .userCancelled { return }
                show(DataOutcome(ok: false, text: L("Could not save the file: ", "Die Datei ließ sich nicht sichern: ") + explain(e)))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            switch r {
            case .success(let url): load(url)
            case .failure(let e):
                // Not silent any more (IDEEN-74 ui 1277).
                if (e as? CocoaError)?.code == .userCancelled { return }
                show(DataOutcome(ok: false, text: L("The file could not be opened.", "Die Datei ließ sich nicht öffnen.")))
            }
        }
        // iPad: a settings file dropped from Files is read like one picked with "Import".
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "json" }) else { return false }
            load(url); return true
        }
        .onAppear(perform: read)
        // Back in the app: a background check may have written a new list (IDEEN-74 ui 1301).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in read() }
        // An outcome does not stay until the page is left (IDEEN-74 ui 1281).
        .task(id: outcome) {
            guard outcome != nil, outcome?.canUndo != true else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { outcome = nil }
        }
        .alert(L("Import these settings?", "Diese Einstellungen importieren?"),
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { file in
            // It replaces what is there: shown with the weight of it.
            Button(L("Import", "Importieren"), role: .destructive) { apply(file) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { file in
            // What is in it, before it is taken (IDEEN-74 ui 1288).
            Text(L("The file holds: \(AppDataLogic.importText(file)). It replaces these on this iPhone; what it does not hold stays as it is.",
                   "Die Datei enthält: \(AppDataLogic.importText(file)). Sie ersetzt das auf diesem iPhone; was sie nicht enthält, bleibt."))
        }
        .confirmationDialog(L("Clear the cache?", "Zwischenspeicher leeren?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Clear", "Leeren"), role: .destructive) { clear() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            // IDEEN-74 ui 1298.
            Text(L("The list reloads next time. Pins, notes and keys stay.", "Die Liste lädt beim nächsten Öffnen neu. Angeheftete, Notizen und Schlüssel bleiben."))
        }
        .confirmationDialog(L("Delete everything from this device?", "Alles von diesem Gerät löschen?"), isPresented: $confirmHandBack, titleVisibility: .visible) {
            Button(L("Delete everything", "Alles löschen"), role: .destructive) {
                Task {
                    guard let report = await PhoneStore.shared.handBack() else { return }
                    read()
                    show(DataOutcome(ok: true, text: report))
                }
            }
            // The evidence first: the export lands in the section, then the device is handed back.
            if !PhoneStore.shared.demo, ManagedConfig.current.refusal(.share) == nil {
                Button(L("Export the audit log first", "Vorher das Audit-Log exportieren")) {
                    Task {
                        guard await PhoneStore.shared.authenticate(L("Export the audit log", "Audit-Log exportieren")) else { return }
                        auditExport = AuditLogView.export()
                    }
                }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Keys, settings, the saved list, histories, logs, notes and the audit log. This cannot be undone. Keys on the providers stay valid.",
                   "Schlüssel, Einstellungen, die gespeicherte Liste, Verläufe, Logs, Notizen und das Audit-Log. Das lässt sich nicht rückgängig machen. Schlüssel bei den Anbietern bleiben gültig."))
        }
        .confirmationDialog(L("Reset settings?", "Einstellungen zurücksetzen?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L("Reset", "Zurücksetzen"), role: .destructive) { resetSettings() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Sorting, quiet hours, summaries, notification choices and tips go back to the defaults. Keys, the lock, Face ID, pins and notes stay.",
                   "Sortierung, Ruhezeiten, Berichte, Mitteilungs-Auswahl und Tipps gehen auf Standard zurück. Schlüssel, Sperre, Face ID, Angeheftete und Notizen bleiben."))
        }
    }

    // MARK: Sections

    private func outcomeSection(_ o: DataOutcome) -> some View {
        Section {
            Label(o.text, systemImage: o.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(o.ok ? Color.successText : Color.errorText)
                .textSelection(.enabled)
            if o.canUndo, let before {
                Button(L("Undo the import", "Import rückgängig machen")) {
                    before.restore(); self.before = nil
                    afterChange()
                    show(DataOutcome(ok: true, text: L("Import undone.", "Import rückgängig gemacht.")))
                }
            }
        }
    }

    private var cacheSection: some View {
        Section {
            LabeledContent(L("Cached projects", "Projekte im Zwischenspeicher"),
                           value: listAt == nil ? L("none", "keine") : plural(projects, ("project", "Projekt"), ("projects", "Projekte")))    // IDEEN-74 ui 1253
            if let at = listAt {
                // Absolute and relative; older than a day in the warning color (IDEEN-74 ui 1255).
                LabeledContent(L("As of", "Stand")) {
                    VStack(alignment: .trailing) {
                        Text(at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                        Text(at.formatted(.relative(presentation: .named).locale(appLocale))).font(.footnote)
                    }
                    .foregroundStyle(AppDataLogic.isStale(at) ? Color.warningText : Color.secondary)
                }
            }
            LabeledContent(L("Saved deploy histories", "Gespeicherte Deploy-Verläufe"), value: plural(histories, ("history", "Verlauf"), ("histories", "Verläufe")))
            LabeledContent(L("Size of the audit log", "Größe des Audit-Logs"), value: Diagnostics.size(auditBytes))
            // What reads offline (IDEEN-74 ui 1262).
            LabeledContent(L("Saved failure logs", "Gespeicherte Fehler-Logs"), value: plural(logs, ("log", "Log"), ("logs", "Logs")))
            LabeledContent(L("Size of the list, histories and logs", "Größe von Liste, Verläufen und Logs")) {
                if let b = cacheBytes { Text(Diagnostics.size(b)) } else { ProgressView().accessibilityLabel(L("Measuring", "Wird gemessen")) }
            }
            LabeledContent(L("Recent searches", "Letzte Suchen"), value: plural(recent, ("search", "Suche"), ("searches", "Suchen")))
            // Only the searches, not the whole cache (IDEEN-74 ui 1264).
            if recent > 0 {
                Button(L("Clear recent searches", "Letzte Suchen löschen")) {
                    RecentSearches.clear(); read()
                    show(DataOutcome(ok: true, text: L("Recent searches cleared.", "Letzte Suchen gelöscht.")))
                }
            }
            // Everything kept, in one place (IDEEN-74 ui 1305).
            NavigationLink { NoteInboxView(store: PhoneStore.shared) } label: {
                LabeledContent(L("Notification history", "Mitteilungsverlauf"), value: plural(inbox, ("entry", "Eintrag"), ("entries", "Einträge")))
            }
        } header: { Text(L("Cache", "Zwischenspeicher")) } footer: {
            Text(L("Names, domains, states and commit titles, so the list reads offline, and the masked logs of the last failed builds. No key. Clearing deletes nothing at Vercel, Render or GitHub.",
                   "Namen, Domains, Zustände und Commit-Titel, damit die Liste offline lesbar ist, und die maskierten Logs der letzten fehlgeschlagenen Builds. Kein Schlüssel. Leeren löscht nichts bei Vercel, Render oder GitHub."))
        }
    }

    private var choicesSection: some View {
        Section {
            // Pins managed here, without searching the list (IDEEN-74 ui 1265).
            NavigationLink { PinnedProjectsView(store: PhoneStore.shared) } label: {
                LabeledContent(L("Pinned projects", "Angeheftete Projekte"), value: "\(pins)")
            }
            .disabled(pins == 0)
            LabeledContent(L("Hidden for now", "Zurzeit ausgeblendet"), value: "\(hidden)")
            // A quick way back (IDEEN-74 ui 1267).
            if hidden > 0 {
                Button(L("Show all again", "Alle wieder einblenden")) {
                    Snooze.clear(); afterChange()
                    show(DataOutcome(ok: true, text: L("All projects shown again.", "Alle Projekte wieder eingeblendet.")))
                }
            }
            // The rest of "your choices" (IDEEN-74 ui 1268).
            LabeledContent(L("Muted projects", "Stumme Projekte"), value: "\(muted)")
            LabeledContent(L("Project notes", "Projektnotizen"), value: "\(notes)")
        } header: { Text(L("Pinned and hidden", "Angeheftet und ausgeblendet")) } footer: {
            Text(L("Widgets keep their own small copy of the state. Keys lie in the keychain: remove them with “Remove all keys from this device …” one page back.",
                   "Widgets haben eine eigene kleine Kopie des Stands. Schlüssel liegen im Schlüsselbund: entfernen mit „Alle Schlüssel von diesem Gerät entfernen …“ eine Seite zurück."))
        }
    }

    private var backupSection: some View {
        Section {
            // Symbols make the two told apart at once (IDEEN-74 ui 1271).
            Button { Task { await startExport() } } label: { Label(L("Export settings …", "Einstellungen exportieren …"), systemImage: "square.and.arrow.up") }
                .keyboardShortcut("e")
                .disabled(exportRefusal != nil)
            Button { importing = true } label: { Label(L("Import settings …", "Einstellungen importieren …"), systemImage: "square.and.arrow.down") }
                .keyboardShortcut("o")
        } header: { Text(L("Back up and move", "Sichern und umziehen")) } footer: {
            Text(L("The file names your projects. It holds pins, muted projects, your notes, sorting and alert settings, never a key or token. On import a file can switch Spotlight off; it never changes the lock or protection.",
                   "Die Datei nennt deine Projekte. Sie enthält angeheftete und stumme Projekte, deine Notizen, Sortierung und Mitteilungs-Einstellungen, nie einen Schlüssel oder ein Token. Beim Import kann die Datei Spotlight ausschalten; Sperre und Schutz ändert sie nie."))
            if let why = exportRefusal { Text(why) }
        }
    }

    private var diagnosticsSection: some View {
        Section {
            NavigationLink {
                DiagnosticsPreview(item: DiagnosticsText { diagnostics })
            } label: { Label(L("Show diagnostics", "Diagnose ansehen"), systemImage: "doc.text.magnifyingglass") }
            // A subject for mail, a title in the share sheet (IDEEN-74 ui 1295).
            ShareLink(item: DiagnosticsText { diagnostics }, subject: Text(L("Deploy Center diagnostics", "Deploy-Center-Diagnose")),
                      preview: SharePreview(L("Deploy Center diagnostics", "Deploy-Center-Diagnose"))) {
                Label(L("Share diagnostics", "Diagnose teilen"), systemImage: "stethoscope")
            }.managedShare(.shareDiagnostics)
            // For support (IDEEN-74 J): states and counts with "Project 1" for every name, no domain, no commit text.
            ShareLink(item: DiagnosticsText { anonymousStatus },
                      preview: SharePreview(L("Status without names", "Status ohne Namen"))) {
                Label(L("Share the status without names", "Status ohne Namen teilen"), systemImage: "person.fill.questionmark")
            }.managedShare(.shareDiagnostics)
            // For pasting into a form (IDEEN-74 ui 1296).
            Button {
                Clip.copy(diagnostics, log: true)
                show(DataOutcome(ok: true, text: L("Diagnostics copied.", "Diagnose kopiert.")))
            } label: { Label(L("Copy diagnostics", "Diagnose kopieren"), systemImage: "doc.on.doc") }
            .disabled(diagnosticsRefusal != nil)
            // The calls of this session, normalized: hosts and paths without ids, no header, no key (IDEEN-74 I667).
            NavigationLink {
                DiagnosticsPreview(item: DiagnosticsText { NetLog.report(NetLog.shared.calls, last: NetLog.capacity).joined(separator: "\n") },
                                   title: L("Network log", "Netzwerk-Protokoll"))
            } label: { Label(L("Network log", "Netzwerk-Protokoll"), systemImage: "network") }
            // "What does the app know about me?" (Art. 15 GDPR, IDEEN-74 J749): every kind of data kept here, with counts.
            NavigationLink {
                DiagnosticsPreview(item: DiagnosticsText { inventory }, title: L("What this app keeps", "Was diese App speichert"), action: .share)
            } label: { Label(L("What this app keeps", "Was diese App speichert"), systemImage: "person.text.rectangle") }
        } footer: {
            Text(L("Versions, counts and sizes only. No project names, domains, error texts or keys. You can read the text before sending it.",
                   "Nur Versionen, Anzahlen und Größen. Keine Projektnamen, Domains, Fehlertexte oder Schlüssel. Du siehst den Text vor dem Senden."))
            if let why = diagnosticsRefusal ?? ManagedConfig.current.refusal(.share) { Text(why) }
        }
    }

    // MARK: Actions

    private var exportRefusal: String? { ManagedConfig.current.refusal(.exportSettings) }
    private var diagnosticsRefusal: String? { ManagedConfig.current.refusal(.shareDiagnostics) }

    /// Shows the outcome, says it to VoiceOver and, on success, gives a tick (IDEEN-74 ui 1280).
    private func show(_ o: DataOutcome) {
        withAnimation(reduceMotion ? nil : Animation.default) { outcome = o }
        AccessibilityNotification.Announcement(o.text).post()
        if o.ok { Haptics.success() }
    }

    private func startExport() async {
        // With names hidden, a file with the real ones asks first; canceling says so (IDEEN-74 ui 1272).
        if NameMask.on, !(await PhoneStore.shared.authenticate(L("Export the project names", "Projektnamen exportieren"))) {
            show(DataOutcome(ok: false, text: L("Export canceled.", "Export abgebrochen.")))
            return
        }
        // Not silent when the file cannot be written (IDEEN-74 ui 1273).
        guard let data = try? SettingsFile.current().data() else {
            show(DataOutcome(ok: false, text: L("The settings could not be written.", "Die Einstellungen ließen sich nicht schreiben.")))
            return
        }
        export = SettingsDocument(data: data)
        exporting = true
    }

    private func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        outcome = nil
        do {
            // One byte over the limit is enough to know that a file is too big.
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            pending = try SettingsFile.read(try handle.read(upToCount: SettingsFile.maxBytes + 1) ?? Data())
        } catch SettingsFile.Problem.tooBig {
            show(DataOutcome(ok: false, text: L("The file is too big to be a settings file (at most 1 MB).", "Die Datei ist zu groß für eine Einstellungsdatei (höchstens 1 MB).")))
        } catch SettingsFile.Problem.notOurs {
            show(DataOutcome(ok: false, text: L("This is not a Deploy Center settings file. Pick a “deploy-center-settings” file.", "Das ist keine Einstellungsdatei von Deploy Center. Wähle eine „deploy-center-settings“-Datei.")))
        } catch SettingsFile.Problem.newer {
            show(DataOutcome(ok: false, text: L("This file comes from a newer version of the app. Update Deploy Center, then import again.", "Die Datei stammt aus einer neueren Version der App. Aktualisiere Deploy Center und importiere dann noch einmal.")))
        } catch {
            show(DataOutcome(ok: false, text: L("The file could not be read or has invalid values. Nothing was changed.",
                                                "Die Datei ist nicht lesbar oder enthält ungültige Werte. Nichts wurde geändert.")))
        }
    }

    private func apply(_ file: SettingsFile) {
        before = SettingsFile.current()
        file.apply()
        afterChange()
        show(DataOutcome(ok: true, text: L("Settings imported.", "Einstellungen importiert."), canUndo: true))
    }

    /// Everything that holds a copy of the settings reads them again.
    private func afterChange() {
        NotificationCenter.default.post(name: SettingsFile.imported, object: nil)
        let store = PhoneStore.shared
        Spotlight.index(store.projects, demo: store.demo)
        Task { await store.updateBadge(); await MorningSummaryNote.schedule(store.projects, demo: store.demo); await EveningSummaryNote.schedule(store.projects, demo: store.demo) }
        read()
    }

    private func clear() {
        let had = bytes
        HistoryCache.clear(); RecentSearches.clear(); LogCache.clear(); RemoteOutbox.shared.clearLog()
        try? FileManager.default.removeItem(at: Background.lastURL)
        read()
        // What it freed, said and felt (IDEEN-74 ui 1299).
        show(DataOutcome(ok: true, text: AppDataLogic.clearedText(freed: had)))
    }

    private func resetSettings() {
        AppDataLogic.reset()
        DemoTour.reset()
        afterChange()
        show(DataOutcome(ok: true, text: L("Settings reset.", "Einstellungen zurückgesetzt.")))
    }

    private var diagnostics: String {
        let s = PhoneStore.shared, info = Bundle.main.infoDictionary, d = UserDefaults.standard, m = ManagedConfig.current
        let lockOn = d.bool(forKey: "lockOnOpen")
        return Diagnostics.report(.init(
            version: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?",
            system: ProcessInfo.processInfo.operatingSystemVersionString, language: appLanguage,
            projects: s.projects.count, failed: s.projects.filter(\.failed).count, waiting: s.projects.waitingOnly.count,
            histories: histories, pins: pins, hidden: hidden, listAt: s.loadedAt, offline: s.offline, demo: s.demo,
            vercelKey: s.token(.vercel) != nil, renderKey: s.token(.render) != nil, githubKey: s.token(.github) != nil,
            errors: s.errors, cacheBytes: bytes,
            // The switches support asks about first: yes/no and numbers only (IDEEN-74 ui 1297).
            lockOn: lockOn, lockGraceMinutes: d.integer(forKey: LockGrace.key), strictKeys: Keychain.strict,
            notify: d.bool(forKey: "notify"), backgroundMinutesAgo: Background.lastRun.map { max(0, Int(Date().timeIntervalSince($0) / 60)) },
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, device: isPad ? "iPad" : "iPhone",
            managed: m.isManaged, managedProblems: m.problems.count, managedUnknown: m.unknown,
            // The last calls, normalized, and which privacy switches are on (IDEEN-74 I668, J796).
            network: NetLog.report(NetLog.shared.calls),
            privacy: PrivacyMode(maskNames: d.bool(forKey: "maskNames"), maskIPs: LogMask.maskIPs, noSpotlight: d.bool(forKey: "noSpotlight")).diagnosisLine,
            proxy: NetGuard.proxyOn(CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]), audit: auditLines))
    }

    /// The status JSON (docs/status-export.schema.json) with stand-in names, so it can go to support.
    private var anonymousStatus: String {
        let store = PhoneStore.shared
        let rows = store.projects.map { p in
            StatusExport.Row(name: p.name, platform: p.provider.rawValue, state: p.latestState ?? p.liveState ?? "", failed: p.failed,
                             waitingCommits: p.pendingCommits ?? 0, waitingPRs: p.pendingPRs ?? 0, liveAt: p.liveAt, incidentSince: nil)
        }
        return StatusExport.json(StatusExport.make(rows, readAt: store.loadedAt ?? Date(), demo: store.demo, hideNames: true))
    }

    private var inventory: String {
        DataInventory.report(counts: ["projects": projects, "history": histories, "logs": logs, "notes": notes + inbox,
                                      "keys": PhoneStore.TokenKey.allCases.filter { PhoneStore.shared.token($0) != nil }.count],
                             german: appLanguage == "de")
    }

    private func read() {
        let last = Background.loadLast()
        projects = last?.projects.count ?? 0
        listAt = last?.at
        histories = HistoryCache.count
        recent = RecentSearches.all().count
        pins = Pins.all().count
        hidden = Snooze.active().count
        muted = (UserDefaults.standard.stringArray(forKey: NoteChoice.mutedKey) ?? []).count
        notes = ((UserDefaults.standard.dictionary(forKey: ProjectNotes.defaultsKey) as? [String: String]) ?? [:]).filter { !$0.value.isEmpty }.count
        logs = LogCache.count
        inbox = NoteInbox.load().entries.count
        // The size is read off the main thread: a big history copy would make the page stutter (IDEEN-74 ui 1307).
        let files = [Background.lastURL, LogCache.url]
        Task {
            let size = await Task.detached(priority: .userInitiated) {
                Diagnostics.bytes(of: files) + (UserDefaults.standard.data(forKey: "historyCache.v1")?.count ?? 0)
            }.value
            cacheBytes = size
        }
        Task {
            auditLines = await Task.detached(priority: .userInitiated) { Diagnostics.auditLines(AuditLog.rows(AuditTrail.read())) }.value
        }
        Task { auditBytes = await Task.detached(priority: .userInitiated) { Diagnostics.bytes(of: AuditTrail.files(in: AuditTrail.dir)) }.value }
    }
}

/// The diagnostics as they will be sent, to read before sharing.
struct DiagnosticsPreview: View {
    let item: DiagnosticsText
    var title = L("Diagnostics", "Diagnose")
    var action = ManagedConfig.Action.shareDiagnostics
    @State private var text = ""
    var body: some View {
        ScrollView {
            Text(text).font(.footnote.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(title)
        .onAppear { text = item.make() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: item, preview: SharePreview(title)).managedShare(action)
        }
    }
}
