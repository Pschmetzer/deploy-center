// Deploy Center for iPhone — Incidents on the phone: start one on a failed project, follow its timeline, add notes, set a severity,
// copy the texts a team needs (escalation, status page draft, summary, postmortem) and end it. Plus the team file's links
// (runbook, monitoring, incident tool, contact) and the "on call" switch. Nothing here deploys, rolls back or freezes:
// the rollback button opens the usual question, which asks for Face ID.

import SwiftUI

/// In a project's details: its open incident, or "Start an incident" when it failed, and the links of the team file.
struct IncidentSection: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    @State private var links: TeamLinks.Links?
    @State private var file: TeamLinks.File?
    @State private var openIncident: Incident?
    @State private var starting = false
    @State private var rolledBack: (at: Date, text: String)?

    var body: some View {
        let p = project
        Group {
            if openIncident != nil || p.failed || rolledBack != nil || !(links?.urls.isEmpty ?? true) {
                Section {
                    if let i = openIncident {
                        NavigationLink {
                            IncidentView(store: store, asks: asks, project: p, id: i.id, severities: file?.severities ?? [:])
                        } label: {
                            TimelineView(.periodic(from: .now, by: 60)) { t in
                                Label(L("Incident open", "Vorfall offen") + " · " + Incident.minutes(i.duration(now: t.date)) + (i.severity.map { " · " + $0.label } ?? ""),
                                      systemImage: "light.beacon.max").foregroundStyle(Color.errorText)
                            }
                        }
                    } else if p.failed && !store.demo {
                        Button {
                            starting = true
                            Task { openIncident = await store.startIncident(p); starting = false }
                        } label: {
                            HStack {
                                Label(L("Start an incident", "Vorfall starten"), systemImage: "light.beacon.max")
                                if starting { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(starting)
                    }
                    // An open incident has the template in its own page.
                    if openIncident == nil, let r = rolledBack {
                        ShareLink(item: Incident.postmortemAfterRollback(name: p.shownName, platform: p.provider.rawValue, at: r.at,
                                                                         noted: r.text, hideName: PhoneStore.hideNames)) {
                            Label(L("Share a postmortem template", "Postmortem-Vorlage teilen"), systemImage: "doc.richtext")
                        }.managedShare()
                    }
                    // In a failure the runbook comes first; the others follow in their order.
                    ForEach(Array((links?.ordered ?? []).enumerated()), id: \.offset) { _, l in
                        Link(destination: l.url) { Label(l.kind.word, systemImage: l.kind.symbol) }
                            .accessibilityHint(l.url.host ?? "")
                    }
                } header: {
                    Text(p.failed || openIncident != nil || rolledBack != nil ? L("Incident", "Vorfall") : L("Team links", "Team-Links"))
                } footer: {
                    if let problems = file?.problems, !problems.isEmpty {
                        Text(L("deploy-center.json: ", "deploy-center.json: ") + problems.prefix(3).joined(separator: "; "))
                    }
                }
            }
        }
        // A rollback just sent shows its template at once.
        .onChange(of: store.running[p.key]) { rolledBack = IncidentStore.recentRollback(project: p.key) }
        .task(id: p.key) {
            rolledBack = IncidentStore.recentRollback(project: p.key)
            openIncident = IncidentStore.openOne(for: p.key)
            if let r = await store.teamLinks(p) { links = r.links; file = r.file }
        }
        .onAppear { openIncident = IncidentStore.openOne(for: p.key) }
    }
}

/// "Something is broken since …": a time, what went live in the 48 hours before it (from the host's history), and the
/// way to the usual rollback question. Also there when nothing failed: a customer's report comes later.
struct SinceBrokenSection: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    @State private var when = Date()
    @State private var open = false
    @State private var records: [DeployRecord]?
    @State private var reading = false
    @State private var why: String?

    var body: some View {
        Section {
            DisclosureGroup(L("Something is broken since …", "Etwas ist kaputt seit …"), isExpanded: $open) {
                DatePicker(L("Since", "Seit"), selection: $when, in: ...Date())
                if reading { ProgressView() }
                if let why { Text(why).font(.callout).foregroundStyle(Color.errorText) }
                if let records {
                    let live = HistoryRows.wentLive(records, before: when)
                    if live.isEmpty && why == nil {   // a saved, shorter list proves nothing
                        Text(L("Nothing went live in the 48 hours before that (in the last 60 deploys).",
                               "In den 48 Stunden davor ging nichts live (in den letzten 60 Deploys)."))
                            .font(.callout).foregroundStyle(.secondary)
                    } else if !live.isEmpty {
                        ForEach(live) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title ?? r.sha.map { String($0.prefix(7)) } ?? r.id).font(.callout).lineLimit(2)
                                if let at = r.finishedAt ?? r.at {
                                    Text(at.formatted(date: .abbreviated, time: .shortened) + (r.current ? " · " + L("live now", "jetzt live") : ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Button(role: .destructive) { asks.askRollback(project, store) } label: {
                            Label(L("Roll back to the deploy before …", "Auf den Stand davor zurückrollen …"), systemImage: "arrow.uturn.backward")
                        }
                        .disabled(!asks.canRollBack(project, store))
                    }
                }
            }
        }
        // Read when the section is opened, and again when what is live may have changed; the time only filters.
        .task(id: open ? [project.key, project.liveSha ?? "", store.running[project.key] == nil ? "" : "busy"].joined(separator: "|") : "") {
            guard open else { return }
            reading = true; why = nil
            let read = await store.history(project, limit: 60) { if !Task.isCancelled { why = $0.localizedDescription } }
            guard !Task.isCancelled else { return }
            records = read; reading = false
        }
    }
}

/// One incident: duration, severity, timeline, notes, texts to share, the end.
struct IncidentView: View {
    @ObservedObject var store: PhoneStore
    @ObservedObject var asks: Asks
    let project: PhoneProject
    let id: String
    let severities: [Severity: String]
    @State private var incident: Incident?
    @State private var note = ""
    @State private var impact = ""
    @State private var cause = ""
    @State private var phase = Incident.Phase.investigating
    @State private var confirmEnd = false

    var body: some View {
        List {
            if let i = incident {
                Section {
                    TimelineView(.periodic(from: .now, by: 30)) { t in
                        LabeledContent(L("Duration", "Dauer"), value: Incident.minutes(i.duration(now: t.date)) + (i.open ? "" : " · " + L("ended", "beendet")))
                    }
                    if let a = i.mtta { LabeledContent(L("Time to acknowledge", "Zeit bis zur Reaktion"), value: Incident.minutes(a)) }
                    if let g = i.lastGood {
                        LabeledContent(L("Last good deploy", "Letzter guter Stand"), value: (g.title ?? g.sha.map { String($0.prefix(7)) } ?? g.id))
                    }
                    if let c = i.chainText(hideName: NameMask.on) { LabeledContent(L("Escalation chain", "Eskalationskette"), value: c) }
                    Picker(L("Severity", "Schweregrad"), selection: Binding(get: { i.severity }, set: { s in if let s { change { $0.setSeverity(s, team: severities) } } })) {
                        Text(L("Not set", "Nicht gesetzt")).tag(Severity?.none)
                        ForEach(Severity.allCases, id: \.self) { s in Text(s.label + " – " + s.meaning(severities)).tag(Severity?.some(s)) }
                    }
                    .disabled(!i.open)
                    Toggle(L("Host outage (\(i.platform) status page)", "Anbieter-Ausfall (Statusseite \(i.platform))"),
                           isOn: Binding(get: { i.providerOutage }, set: { on in
                               change { $0.providerOutage = on; if on { $0.add(.providerOutage, L("\(i.platform) reports an outage", "\(i.platform) meldet eine Störung")) } }
                           }))
                        .disabled(!i.open)
                } footer: {
                    if i.suggestsFreeze {
                        Label(L("SEV1: consider closing deploys until it is fixed (on the Mac: deploys incident start). Nothing is closed from here.",
                                "SEV1: Deploys bis zur Behebung sperren erwägen (am Mac: deploys incident start). Von hier wird nichts gesperrt."),
                              systemImage: "lock.shield").foregroundStyle(Color.warningText)
                    }
                }
                if i.open {
                    Section {
                        Button(role: .destructive) { asks.askRollback(project, store) } label: {
                            Label(L("Roll back to the last good deploy …", "Auf den letzten guten Stand zurückrollen …"), systemImage: "arrow.uturn.backward")
                        }
                        .disabled(!asks.canRollBack(project, store))
                    } footer: { Text(L("Asks for \(store.unlockName) first, as every rollback.", "Fragt zuerst nach \(store.unlockName), wie jeder Rollback.")) }
                }
                Section(L("Timeline", "Zeitachse")) {
                    ForEach(Array(i.events.sorted { $0.at < $1.at }.enumerated()), id: \.offset) { _, e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.kind.word).font(.callout.weight(.semibold))
                            if !e.text.isEmpty { Text(e.text).font(.callout) }
                            // With the date once the timeline runs over more than one day.
                            Text(e.at.formatted(date: Set(i.events.map { Calendar.current.startOfDay(for: $0.at) }).count > 1 ? .abbreviated : .omitted, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    HStack {
                        TextField(L("Add a note", "Notiz ergänzen"), text: $note, axis: .vertical)
                            .submitLabel(.done)
                        Button(L("Add", "Hinzufügen")) { let n = note; note = ""; change { $0.add(.note, n) } }
                            .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    let hide = PhoneStore.hideNames
                    ShareLink(item: i.escalation(rollbackRunning: store.running[project.key] == "rollback", hideName: hide)) {
                        Label(L("Share the escalation text", "Eskalations-Text teilen"), systemImage: "megaphone")
                    }.managedShare()
                    Picker(L("Status page text", "Statusseiten-Text"), selection: $phase) {                        Text(L("Investigating", "Untersuchung")).tag(Incident.Phase.investigating)
                        Text(L("Identified", "Ursache gefunden")).tag(Incident.Phase.identified)
                        Text(L("Monitoring", "Beobachtung")).tag(Incident.Phase.monitoring)
                        Text(L("Resolved", "Behoben")).tag(Incident.Phase.resolved)
                    }
                    .onChange(of: i.open, initial: true) { _, open in if !open { phase = .resolved } }
                    ShareLink(item: Incident.statusText(phase)) { Label(L("Share the status page draft", "Statusseiten-Entwurf teilen"), systemImage: "text.bubble") }.managedShare()
                    ShareLink(item: i.summary(hideName: hide)) { Label(L("Share the summary", "Zusammenfassung teilen"), systemImage: "doc.plaintext") }.managedShare()
                    // The same summary for a chat: Slack mrkdwn or Teams Markdown (IDEEN-74 P 1081-1082). The share sheet sends it.
                    Menu {
                        ForEach([ChatFormat.slack, .teams]) { f in
                            ShareLink(item: f.render(ChatFormat.markup(fromPlain: i.summary(hideName: hide)))) { Text(f.title) }.managedShare()
                        }
                    } label: { Label(L("Share the summary in a chat", "Zusammenfassung in einen Chat teilen"), systemImage: "bubble.left.and.bubble.right") }
                    ShareLink(item: i.postmortem(hideName: hide)) { Label(L("Share a postmortem template", "Postmortem-Vorlage teilen"), systemImage: "doc.richtext") }.managedShare()
                } header: { Text(L("Tell others", "Andere informieren")) }
                if i.open {
                    Section {
                        TextField(L("Impact (who, how long)", "Auswirkung (wer, wie lange)"), text: $impact, axis: .vertical)
                        TextField(L("Likely cause", "Vermutete Ursache"), text: $cause, axis: .vertical)
                        Button(L("End the incident …", "Vorfall beenden …")) { confirmEnd = true }
                    } header: { Text(L("End", "Ende")) }
                } else {
                    if !i.impact.isEmpty { Section(L("Impact", "Auswirkung")) { Text(i.impact) } }
                    if !i.cause.isEmpty { Section(L("Likely cause", "Vermutete Ursache")) { Text(i.cause) } }
                }
            }
        }
        .navigationTitle(L("Incident", "Vorfall"))
        // The fields are filled when the page opens only: a later load() must not overwrite what is being typed.
        .onAppear { load(); impact = incident?.impact ?? ""; cause = incident?.cause ?? "" }
        .onChange(of: [impact, cause]) { _, _ in change { $0.draft(impact: impact, cause: cause) } }
        .onChange(of: store.running[project.key]) { _, _ in load() }
        .confirmationDialog(L("End the incident?", "Vorfall beenden?"), isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(L("End", "Beenden")) { store.endIncident(id, impact: impact, cause: cause); load() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { Text(L("The timeline stays on this iPhone; the summary can be shared afterwards.", "Die Zeitachse bleibt auf diesem iPhone; die Zusammenfassung lässt sich danach teilen.")) }
    }

    private func load() { incident = IncidentStore.all().first { $0.id == id } }
    private func change(_ f: (inout Incident) -> Void) { IncidentStore.update(id, .standard, f); load() }
}

/// On the list: open incidents, the oldest first, with how long they run.
struct OpenIncidentsRow: View {
    @ObservedObject var store: PhoneStore
    var body: some View {
        let open = IncidentStore.open()
        if !open.isEmpty {
            TimelineView(.periodic(from: .now, by: 60)) { t in
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(open, id: \.id) { i in
                        Button { store.openKey = i.project } label: {
                            Label((NameMask.on ? L("Incident", "Vorfall") : i.name) + " · " + Incident.minutes(i.duration(now: t.date))
                                  + (i.severity.map { " · " + $0.label } ?? ""), systemImage: "light.beacon.max")
                                .font(.subheadline).foregroundStyle(Color.errorText)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .accessibilityLabel(L("Open incidents: \(open.count)", "Offene Vorfälle: \(open.count)"))
        }
    }
}

/// Settings: "I am on call". Production failures then come through a mute, the quiet hours and a Focus.
struct OnCallToggle: View {
    @ObservedObject var store: PhoneStore
    @State private var until: Date? = UserDefaults.standard.object(forKey: OnCallMode.untilKey) as? Date

    var body: some View {
        let on = until.map { $0 > Date() } ?? false
        Toggle(isOn: Binding(get: { on }, set: { v in
            let end: Date? = v ? OnCallMode.defaultEnd(feedUntil: store.feed?.oncall?.until) : nil
            OnCallMode.set(until: end); until = end
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("I am on call", "Ich habe Bereitschaft"))
                Text(on ? L("Until \(until!.formatted(date: .abbreviated, time: .shortened)): production failures come through mutes, quiet hours and Focus.",
                            "Bis \(until!.formatted(date: .abbreviated, time: .shortened)): Prod-Fehler kommen trotz Stummschaltung, Ruhezeit und Fokus durch.")
                        : L("Production failures come through mutes, quiet hours and Focus.", "Prod-Fehler kommen trotz Stummschaltung, Ruhezeit und Fokus durch."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
