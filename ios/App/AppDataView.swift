// Settings → "Data of this app": what lies on this iPhone, and a way to clear the cached part.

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

struct AppDataView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var histories = 0
    @State private var projects = 0
    @State private var listAt: Date?
    @State private var pins = 0
    @State private var recent = 0
    @State private var cacheBytes = 0
    @State private var hidden = 0
    @State private var confirm = false
    @State private var export: SettingsDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: SettingsFile?
    @State private var outcome: String?

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Cached projects", "Projekte im Zwischenspeicher"), value: listAt == nil ? L("none", "keine") : "\(projects)")
                if let at = listAt {
                    LabeledContent(L("As of", "Stand"), value: at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(appLocale)))
                }
                LabeledContent(L("Saved deploy histories", "Gespeicherte Deploy-Verläufe"), value: "\(histories)")
                LabeledContent(L("Size of the list, histories and logs", "Größe von Liste, Verläufen und Logs"), value: Diagnostics.size(cacheBytes))
                LabeledContent(L("Recent searches", "Letzte Suchen"), value: "\(recent)")
            } header: { Text(L("Cache", "Zwischenspeicher")) } footer: {
                Text(L("Names, domains, states and commit titles, so the list reads offline, and the masked logs of the last failed builds. No key. Clearing deletes nothing at Vercel, Render or GitHub.",
                       "Namen, Domains, Zustände und Commit-Titel, damit die Liste offline lesbar ist, und die maskierten Logs der letzten fehlgeschlagenen Builds. Kein Schlüssel. Leeren löscht nichts bei Vercel, Render oder GitHub."))
            }
            Section {
                LabeledContent(L("Pinned projects", "Angeheftete Projekte"), value: "\(pins)")
                LabeledContent(L("Hidden for now", "Zurzeit ausgeblendet"), value: "\(hidden)")
            } header: { Text(L("Pinned and hidden", "Angeheftet und ausgeblendet")) } footer: {
                Text(L("Widgets keep their own small copy of the state. Keys lie in the keychain: remove them with “Remove all keys from this device …” one page back.",
                       "Widgets haben eine eigene kleine Kopie des Stands. Schlüssel liegen im Schlüsselbund: entfernen mit „Alle Schlüssel von diesem Gerät entfernen …“ eine Seite zurück."))
            }
            Section {
                Button(L("Export settings …", "Einstellungen exportieren …")) { Task { await startExport() } }
                    .keyboardShortcut("e")
                    .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "deploy-center-settings") { r in
                        if case .success = r { outcome = L("Settings saved.", "Einstellungen gesichert.") }
                        if case .failure = r { outcome = L("Could not save the file.", "Die Datei ließ sich nicht sichern.") }
                    }
                Button(L("Import settings …", "Einstellungen importieren …")) { importing = true }
                    .keyboardShortcut("o")
                    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
                        if case .success(let url) = r { load(url) }
                    }
                if let outcome { Text(outcome).font(.footnote) }
            } header: { Text(L("Back up and move", "Sichern und umziehen")) } footer: {
                Text(L("The file names your projects. It holds pins, muted projects, your notes, sorting and alert settings, never a key or token. On import a file can switch Spotlight off; it never changes the lock or protection.",
                       "Die Datei nennt deine Projekte. Sie enthält angeheftete und stumme Projekte, deine Notizen, Sortierung und Mitteilungs-Einstellungen, nie einen Schlüssel oder ein Token. Beim Import kann die Datei Spotlight ausschalten; Sperre und Schutz ändert sie nie."))
            }
            Section {
                NavigationLink {
                    DiagnosticsPreview(item: DiagnosticsText { diagnostics })
                } label: { Label(L("Show diagnostics", "Diagnose ansehen"), systemImage: "doc.text.magnifyingglass") }
                ShareLink(item: DiagnosticsText { diagnostics }, preview: SharePreview(L("Deploy Center diagnostics", "Deploy-Center-Diagnose"))) {
                    Label(L("Share diagnostics", "Diagnose teilen"), systemImage: "stethoscope")
                }
            } footer: {
                Text(L("Versions, counts and sizes only. No project names, domains, error texts or keys. You can read the text before sending it.",
                       "Nur Versionen, Anzahlen und Größen. Keine Projektnamen, Domains, Fehlertexte oder Schlüssel. Du siehst den Text vor dem Senden."))
            }
            Section {
                Button(L("Clear the cache …", "Zwischenspeicher leeren …"), role: .destructive) { confirm = true }
                    .disabled(histories == 0 && listAt == nil && recent == 0 && cacheBytes == 0)
            }
        }
        .navigationTitle(L("Data of this app", "Daten dieser App"))
        // At the largest text sizes the big title would take two lines of the screen.
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
        // iPad: a settings file dropped from Files is read like one picked with "Import".
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "json" }) else { return false }
            load(url); return true
        }
        .onAppear(perform: read)
        .alert(L("Import these settings?", "Diese Einstellungen importieren?"),
               isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { file in
            // It replaces what is there: shown with the weight of it.
            Button(L("Import", "Importieren"), role: .destructive) { apply(file) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { _ in
            Text(L("Pins, muted projects, notes and settings in the file replace the ones on this iPhone. What the file does not hold stays as it is.",
                   "Angeheftete und stumme Projekte, Notizen und Einstellungen aus der Datei ersetzen die auf diesem iPhone. Was die Datei nicht enthält, bleibt."))
        }
        .confirmationDialog(L("Clear the cache?", "Zwischenspeicher leeren?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Clear", "Leeren"), role: .destructive) {
                HistoryCache.clear(); RecentSearches.clear(); LogCache.clear()
                try? FileManager.default.removeItem(at: Background.lastURL)
                read()
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
    }

    private func startExport() async {
        // With names hidden, a file with the real ones asks first.
        if NameMask.on, !(await PhoneStore.shared.authenticate(L("Export the project names", "Projektnamen exportieren"))) { return }
        guard let data = try? SettingsFile.current().data() else { return }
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
            outcome = L("The file is too big to be a settings file (at most 1 MB).", "Die Datei ist zu groß für eine Einstellungsdatei (höchstens 1 MB).")
        } catch SettingsFile.Problem.notOurs {
            outcome = L("This is not a Deploy Center settings file. Pick “deploy-center-settings.json”.", "Das ist keine Einstellungsdatei von Deploy Center. Wähle „deploy-center-settings.json“.")
        } catch SettingsFile.Problem.newer {
            outcome = L("This file comes from a newer version of the app. Update Deploy Center, then import again.", "Die Datei stammt aus einer neueren Version der App. Aktualisiere Deploy Center und importiere dann noch einmal.")
        } catch {
            outcome = L("The file could not be read or has invalid values. Nothing was changed.",
                        "Die Datei ist nicht lesbar oder enthält ungültige Werte. Nichts wurde geändert.")
        }
    }

    private func apply(_ file: SettingsFile) {
        file.apply()
        NotificationCenter.default.post(name: SettingsFile.imported, object: nil)
        let store = PhoneStore.shared
        Spotlight.index(store.projects, demo: store.demo)
        Task { await store.updateBadge(); await MorningSummaryNote.schedule(store.projects, demo: store.demo); await EveningSummaryNote.schedule(store.projects, demo: store.demo) }
        read()
        outcome = L("Settings imported.", "Einstellungen importiert.")
    }

    private var diagnostics: String {
        let s = PhoneStore.shared, info = Bundle.main.infoDictionary
        return Diagnostics.report(.init(
            version: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?",
            system: ProcessInfo.processInfo.operatingSystemVersionString, language: appLanguage,
            projects: s.projects.count, failed: s.projects.filter(\.failed).count, waiting: s.projects.filter { $0.group == .waiting }.count,
            histories: histories, pins: pins, hidden: hidden, listAt: s.loadedAt, offline: s.offline, demo: s.demo,
            vercelKey: s.token(.vercel) != nil, renderKey: s.token(.render) != nil, githubKey: s.token(.github) != nil,
            errors: s.errors, cacheBytes: cacheBytes))
    }

    private func read() {
        cacheBytes = Diagnostics.bytes(of: [Background.lastURL, LogCache.url]) + (UserDefaults.standard.data(forKey: "historyCache.v1")?.count ?? 0)
        let last = Background.loadLast()
        projects = last?.projects.count ?? 0
        listAt = last?.at
        histories = HistoryCache.count
        recent = RecentSearches.all().count
        pins = Pins.all().count
        hidden = Snooze.active().count
    }
}

/// The diagnostics as they will be sent, to read before sharing.
struct DiagnosticsPreview: View {
    let item: DiagnosticsText
    @State private var text = ""
    var body: some View {
        ScrollView {
            Text(text).font(.footnote.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(L("Diagnostics", "Diagnose"))
        .onAppear { text = item.make() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: item, preview: SharePreview(L("Deploy Center diagnostics", "Deploy-Center-Diagnose")))
        }
    }
}
