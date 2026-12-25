// Deploy Center for iPhone — The audit log on screen: what was done on this phone, a section per day (as the history).
// Read only: it starts nothing, changes nothing and sends nothing. The words and the grouping are in AuditExtras.swift.
// A tap opens an entry with everything its line says; a refused one first folds out its reasons.

import SwiftUI

struct AuditLogView: View {
    @ObservedObject var store: PhoneStore
    /// nil while reading.
    @State private var rows: [AuditLog.Row]?
    /// There are log files, but nothing could be read from them: that is not "no entries".
    @State private var unreadable = false
    /// How the chain of the whole log stands.
    @State private var check: AuditLog.Check?
    /// Opens on today; "All" shows the older days.
    @State private var period = AuditLog.Period.today
    /// Narrowed to one kind of action, one project and the words of the search field; "" means all.
    @State private var event = ""
    @State private var project = ""
    @State private var search = ""
    /// The files of the export, once made.
    @State private var exported: [URL] = []
    /// The refused entries that are folded out.
    @State private var open: Set<String> = []

    var body: some View {
        List {
            if let rows {
                let shown = AuditLog.filtered(rows, period: period, event: event, project: project, search: search, now: Date(), calendar: .current)
                if unreadable {
                    Label(L("The audit log could not be read.", "Das Audit-Log konnte nicht gelesen werden."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                    Button(L("Try again", "Erneut versuchen")) { Task { await load() } }
                } else if rows.isEmpty {
                    ContentUnavailableView(L("No entries yet", "Noch keine Einträge"), systemImage: "list.bullet.rectangle",
                                           description: Text(L("What you do on this iPhone, such as a deploy or a new key, is listed here.",
                                                               "Was du auf diesem iPhone tust, etwa ein Deploy oder ein neuer Schlüssel, steht hier.")))
                }
                if !unreadable, !rows.isEmpty, let check {
                    Label(AuditLog.summary(check), systemImage: check.ok ? "link" : "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(check.ok ? Color.secondary : Color.warningText)
                }
                if !unreadable, !rows.isEmpty, shown.isEmpty {
                    ContentUnavailableView {
                        Label(period == .today && event.isEmpty && project.isEmpty && search.isEmpty ? L("Nothing today", "Heute nichts")
                              : L("No matching entries", "Keine passenden Einträge"), systemImage: "calendar")
                    } actions: {
                        Button(L("Show all entries", "Alle Einträge zeigen")) { period = .all; event = ""; project = ""; search = "" }
                    }
                }
                ForEach(AuditLog.days(shown, calendar: .current), id: \.day) { d in
                    Section(header(d.day)) {
                        ForEach(Array(d.rows.enumerated()), id: \.offset) { _, r in entry(r) }
                    }
                }
            } else {
                ProgressView(L("Reading the log", "Log wird gelesen"))
            }
        }
        .navigationTitle(L("Audit log", "Audit-Log"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: L("Project, commit, login", "Projekt, Commit, Login"))
        .toolbar {
            if let rows, !rows.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { filterMenu(rows) }
            }
            // The device's part of the evidence (IDEEN-74 266): the lines as written and a manifest beside them.
            if !store.demo, rows?.isEmpty == false {
                ToolbarItem(placement: .topBarTrailing) {
                    if exported.isEmpty {
                        // The log names projects and people: only after Face ID does a copy leave the app.
                        Button {
                            Task {
                                guard await store.authenticate(L("Export the audit log", "Audit-Log exportieren")) else { return }
                                exported = Self.export()
                                if exported.isEmpty { store.say(L("The export could not be written. Nothing was shared.", "Der Export ließ sich nicht schreiben. Es wurde nichts geteilt."), error: true) }
                            }
                        } label: { Label(L("Export", "Export"), systemImage: "square.and.arrow.up") }
                            .disabled(ManagedConfig.current.refusal(.share) != nil)
                    } else {
                        ShareLink(items: exported) { Label(L("Share the export", "Export teilen"), systemImage: "paperplane") }.managedShare()
                    }
                }
            }
        }
        .safeAreaInset(edge: .top) {
            Picker(L("Show", "Zeigen"), selection: $period) {
                Text(L("Today", "Heute")).tag(AuditLog.Period.today)
                Text(L("7 days", "7 Tage")).tag(AuditLog.Period.week)
                Text(L("All", "Alle")).tag(AuditLog.Period.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .task { await load() }
        .refreshable { await load() }
    }

    /// audit.jsonl and manifest.json in the temporary folder; empty when they could not be written. The export is
    /// written into the log first, so it is part of what leaves. Also used before this device is handed back.
    static func export() -> [URL] {
        AuditTrail.record(.init(at: Date(), event: .exported, platform: "iPhone", name: "", detail: "audit log"))
        let text = AuditTrail.read()
        let id = UserDefaults.standard.string(forKey: "auditInstallID") ?? UUID().uuidString
        UserDefaults.standard.set(id, forKey: "auditInstallID")
        let manifest = AuditLog.manifest(text, device: AuditLog.deviceHash(installID: id),
                                         appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        let files = [("audit.jsonl", text), ("manifest.json", AuditLog.manifestJSON(manifest, exportedAt: Date()))]
        var urls: [URL] = []
        for (name, content) in files {
            var url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            do { try Data(content.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } catch { return [] }
            var v = URLResourceValues(); v.isExcludedFromBackup = true; try? url.setResourceValues(v)
            urls.append(url)
        }
        return urls
    }

    private func load() async {
        // The demo shows invented entries, never this phone's own log.
        if store.demo {
            let demo = AuditLog.demo(now: Date())
            check = AuditLog.verify(demo); rows = AuditLog.rows(demo); return
        }
        // Up to several monthly files: read and checked off the main thread. A break not yet noted is noted now,
        // so the log goes on and the break stays visible.
        let read = await Task.detached { () -> (text: String, files: Int, check: AuditLog.Check) in
            var text = AuditTrail.read()
            if let restart = AuditLog.restartEntry(for: text, at: Date()), AuditTrail.record(restart) { text = AuditTrail.read() }
            return (text, AuditTrail.files(in: AuditTrail.dir).count, AuditLog.verify(text))
        }.value
        let found = AuditLog.rows(read.text)
        unreadable = read.files > 0 && found.isEmpty
        check = read.check
        rows = found
    }

    private func header(_ day: Date?) -> String {
        guard let day else { return L("Without a time", "Ohne Zeit") }
        let date = day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(appLocale))
        if Calendar.current.isDateInToday(day) { return L("Today, \(date)", "Heute, \(date)") }
        if Calendar.current.isDateInYesterday(day) { return L("Yesterday, \(date)", "Gestern, \(date)") }
        return date
    }

    @ViewBuilder private func entry(_ r: AuditLog.Row) -> some View {
        if r.event == AuditLog.Event.refused.rawValue {
            let key = r.at + r.name + r.detail
            DisclosureGroup(isExpanded: Binding(get: { open.contains(key) }, set: { if $0 { open.insert(key) } else { open.remove(key) } })) {
                AuditReasons(row: r)
                NavigationLink(L("All details", "Alle Angaben")) { AuditEntryView(row: r) }
            } label: { row(r) }
        } else {
            NavigationLink { AuditEntryView(row: r) } label: { row(r) }
                .contextMenu { Button { Self.copy(r) } label: { Label(L("Copy the line", "Zeile kopieren"), systemImage: "doc.on.doc") } }
        }
    }

    /// One entry as a line of text for a ticket or a chat: secrets masked, without names while names are hidden.
    private static func copy(_ r: AuditLog.Row) {
        let hidden = NameMask.on
        let parts = [r.at, AuditLog.title(r.event), hidden ? "" : r.name, r.platform, hidden ? "" : r.detail, hidden ? "" : r.by]
        if let line = LogMask.mask(parts.filter { !$0.isEmpty }.joined(separator: " · ")) { Clip.copy(line, log: true) }
    }

    /// One action and one project out of those in the log.
    private func filterMenu(_ rows: [AuditLog.Row]) -> some View {
        Menu {
            Picker(L("Action", "Aktion"), selection: $event) {
                Text(L("All actions", "Alle Aktionen")).tag("")
                ForEach(Set(rows.map(\.event)).sorted(), id: \.self) { Text(AuditLog.title($0)).tag($0) }
            }
            .pickerStyle(.menu)
            if !NameMask.on {
                Picker(L("Project", "Projekt"), selection: $project) {
                    Text(L("All projects", "Alle Projekte")).tag("")
                    ForEach(Set(rows.map(\.name)).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            Label(L("Filter", "Filter"), systemImage: event.isEmpty && project.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
    }

    private func row(_ r: AuditLog.Row) -> some View {
        // With names hidden only what happened and on which host: project, login and detail can all name someone.
        let hidden = NameMask.on
        // Absolute and relative: "14:02 · 5 min ago".
        let time = ISO8601DateFormatter().date(from: r.at).map { TeamDaily.when($0, now: Date(), team: nil, german: appLanguage == "de", locale: appLocale) } ?? ""
        let place = [hidden ? "" : r.name, r.platform].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 2) {
            // At large text sizes the time goes under the title instead of squeezing it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(AuditLog.title(r.event)).lineLimit(1)
                    Spacer()
                    Text(time).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AuditLog.title(r.event))
                    Text(time).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !place.isEmpty { Text(place).font(.subheadline).foregroundStyle(.secondary) }
            // A refusal's detail is codes: its reasons fold out in words instead.
            if !hidden, !r.detail.isEmpty, AuditLog.refusal(r.detail) == nil { Text(r.detail).font(.caption).foregroundStyle(.secondary) }
            if !hidden, !r.by.isEmpty { Text(L("By \(r.by)", "Von \(r.by)")).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Why an entry was refused, in words: each reason with what to do. The texts are the policy's own and name nobody.
private struct AuditReasons: View {
    let row: AuditLog.Row

    var body: some View {
        if let refusal = AuditLog.refusal(row.detail) {
            ForEach(Array(refusal.codes.enumerated()), id: \.offset) { _, code in
                let known = Policy.code(code)
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: known?.text ?? code)
                        if let todo = known?.todo { Text(verbatim: todo).font(.caption).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.errorText).accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        } else {
            // Another wording (an older line): as written, unless names are hidden.
            Text(NameMask.on || row.detail.isEmpty ? L("No reason noted", "Kein Grund vermerkt") : row.detail)
                .foregroundStyle(.secondary)
        }
    }
}

/// The follow-up of an emergency deploy (IDEEN-74 K864, as `deploys change ack`): what was checked afterwards, written
/// into the audit log once.
private struct FollowupSection: View {
    let row: AuditLog.Row
    @State private var note = ""
    /// The note already in the log; nil: none yet.
    @State private var noted: String?
    @State private var failed = false

    private var forced: Followup.Forced? {
        ISO8601DateFormatter().date(from: row.at).map { Followup.Forced(id: Followup.id(at: $0, project: row.name), at: $0, project: row.name) }
    }

    var body: some View {
        Section {
            if let noted {
                Label(NameMask.on ? L("Noted", "Vermerkt") : noted, systemImage: "checkmark.circle")
            } else {
                TextField(L("What was checked afterwards?", "Was wurde danach geprüft?"), text: $note, axis: .vertical)
                Button(L("Save the note", "Vermerk speichern")) { save() }
                    .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if failed {
                    Label(L("The note could not be saved.", "Der Vermerk ließ sich nicht speichern."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warningText)
                }
            }
        } header: { Text(L("Follow-up", "Nachbereitung")) }
        .task { noted = read() }
    }

    private func read() -> String? {
        guard let f = forced else { return nil }
        let prefix = f.id + ": "
        return AuditLog.rows(AuditTrail.read()).first { $0.event == AuditLog.Event.followup.rawValue && $0.detail.hasPrefix(prefix) }
            .map { String($0.detail.dropFirst(prefix.count)) }
    }

    private func save() {
        guard let f = forced, let e = Followup.entry(f, note: note, by: AuditLog.actor(login: GateCache.login?.login), platform: row.platform, at: Date()) else { return }
        failed = !AuditTrail.record(e)
        if !failed { noted = note.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}

/// One entry with everything its line says. Read only. With names hidden, whatever could name someone is left out.
private struct AuditEntryView: View {
    let row: AuditLog.Row

    var body: some View {
        let hidden = NameMask.on
        let refused = row.event == AuditLog.Event.refused.rawValue
        let refusal = refused ? AuditLog.refusal(row.detail) : nil
        let time = ISO8601DateFormatter().date(from: row.at)?
            .formatted(Date.FormatStyle(date: .complete, time: .standard).locale(appLocale)) ?? row.at
        List {
            // Not in the demo: its entries are invented, and a note would land in the real log.
            if row.event == AuditLog.Event.breakGlass.rawValue, !UserDefaults.standard.bool(forKey: "demo") { FollowupSection(row: row) }
            Section {
                field(L("Time", "Zeit"), time)
                field(L("Project", "Projekt"), hidden ? "" : row.name)
                field(L("Platform", "Plattform"), row.platform)
                field(L("By", "Wer"), hidden ? "" : row.by)
                field(L("Account", "Konto"), hidden ? "" : row.account)
            }
            if refused {
                Section(L("Why it was refused", "Warum abgelehnt")) { AuditReasons(row: row) }
            }
            Section {
                field(L("Details", "Details"), hidden || refusal != nil ? "" : row.detail)
                field(L("Commit", "Commit"), String(row.sha.prefix(12)))
                field(L("Commit title", "Commit-Titel"), hidden ? "" : row.commitTitle)
                field(L("Ticket", "Ticket"), hidden ? "" : row.ticket)
                field(L("Change class", "Änderungsklasse"), row.changeClass)
                field(L("Team file", "Teamdatei"), String(row.teamFile.prefix(12)))
                field(L("Policy version", "Regelstand"), refusal?.version ?? "")
                field(L("Event", "Ereignis"), row.event)
            }
        }
        .navigationTitle(AuditLog.title(row.event))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Label above value: long values and large text sizes wrap instead of squeezing each other. Empty: no row.
    @ViewBuilder private func field(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(verbatim: value).textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
