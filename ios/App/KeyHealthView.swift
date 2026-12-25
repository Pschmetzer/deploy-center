// Deploy Center for iPhone — Limits and age of the keys, from what the app has read so far. Reads nothing new.
// The texts are in KeyHealth (KeyHealth.swift, CardRules.swift); IDEEN-74 B 952-980. No key is ever shown.

import SwiftUI
import UserNotifications

struct KeyHealthView: View {
    @ObservedObject var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var reminded = UserDefaults.standard.object(forKey: KeyReminder.key) as? Date

    var body: some View {
        // KeyHealth is no observable object: the values are read again every 10 seconds.
        TimelineView(.periodic(from: .now, by: 10)) { ctx in
            List {
                limits(now: ctx.date)
                running
                keys(now: ctx.date)
                // Rotation, inventory, end dates, "might be known", handing the device in (IDEEN-74 G, KeyCareView.swift).
                Section { NavigationLink { KeyCareView(store: store) } label: { Label(L("Key care …", "Schlüsselpflege …"), systemImage: "key.horizontal") } }
            }
            .labeledContentStyle(StackedWhenLarge())
        }
        .navigationTitle(L("Limits and keys", "Limits und Schlüssel"))
    }

    @ViewBuilder private func limits(now: Date) -> some View {
        let hosts = KeyHealth.hosts(github: store.token(.github) != nil, vercel: store.token(.vercel) != nil, render: store.token(.render) != nil)
        if !hosts.isEmpty {
            Section {
                ForEach(hosts, id: \.host) { h in
                    if let l = KeyHealth.limit(host: h.host) {
                        let low = KeyHealth.low(l)
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent {
                                HStack(spacing: 4) {
                                    if low { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
                                    Text(KeyHealth.limitLine(l, now: now))
                                }
                                .foregroundStyle(low ? Color.warningText : Color.secondary)
                            } label: { Text(verbatim: h.name) }
                            ProgressView(value: KeyHealth.fraction(l)).tint(low ? Color.warningText : Color.accentColor).accessibilityHidden(true)
                            Text(KeyHealth.seenText(l, now: now)).font(.caption).foregroundStyle(.secondary)
                            if let note = KeyHealth.shareNote(host: h.host) { Text(note).font(.caption).foregroundStyle(Color.warningText) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(low ? L("low", "knapp") : "")
                    } else {
                        LabeledContent { Text(L("no answer read yet", "noch keine Antwort gelesen")) } label: { Text(verbatim: h.name) }
                    }
                }
            } header: { Text(L("API calls left", "Übrige API-Aufrufe")) } footer: {
                Text(L("Updated as the app reads; this page reads nothing itself.", "Aktualisiert sich, während die App liest; diese Seite liest selbst nichts."))
            }
        }
    }

    /// Builds running at once per host, as the list read them: a host queues what is over the plan's concurrency.
    @ViewBuilder private var running: some View {
        let counts = [ProviderKind.vercel, .render].map { host in (host, store.projects.filter { $0.provider == host && $0.building }.count) }.filter { $0.1 > 0 }
        if !counts.isEmpty {
            Section(L("Builds running now", "Gerade laufende Builds")) {
                ForEach(counts, id: \.0.rawValue) { LabeledContent($0.0.rawValue, value: "\($0.1)") }
            }
        }
    }

    @ViewBuilder private func keys(now: Date) -> some View {
        let kinds = PhoneStore.TokenKey.allCases.filter { $0 != .vercelTeam && store.token($0) != nil }
        Section {
            if kinds.isEmpty {
                // Back to Settings, where the keys are typed.
                Button { dismiss() } label: { Label(L("No keys saved · Add one in Settings", "Keine Schlüssel gespeichert · In den Einstellungen hinzufügen"), systemImage: "key") }
            }
            ForEach(kinds, id: \.rawValue) { k in keyRow(k, now: now) }
            if let team = store.vercelTeamToken(), !team.isEmpty {
                LabeledContent(L("Vercel team", "Vercel-Team"), value: NameMask.on ? L("hidden", "verborgen") : team)
            }
            if let scopes = KeyHealth.scopes(host: "api.github.com") {
                LabeledContent(L("GitHub token rights", "Rechte des GitHub-Tokens"), value: scopes.isEmpty ? L("none", "keine") : scopes.joined(separator: ", "))
            }
            if let e = KeyHealth.expires(host: "api.github.com") { expiry(e, now: now) }
            if let e = KeyHealth.expires(host: "api.vercel.com") {
                Label(L("The Vercel token ", "Das Vercel-Token ") + KeyHealth.expiryLine(e, now: now) + ".", systemImage: "calendar")
                    .foregroundStyle(KeyHealth.expiry(of: e, now: now) == .over ? Color.errorText : Color.primary)
            }
            // Strict protection is on, but a key was written without it (set by the MDM after the key).
            let loose = kinds.filter { store.ownToken($0) != nil && KeyWritten.needsRewrite($0.rawValue, strict: Keychain.strict) }
            if !loose.isEmpty {
                Label(L("Some keys were saved before strict protection was on.", "Manche Schlüssel wurden vor dem strengen Schutz gespeichert."),
                      systemImage: "lock.open").foregroundStyle(Color.warningText)
                Button(L("Write them again now", "Jetzt neu schreiben")) { rewrite(loose) }
            }
        } header: { Text(L("Keys", "Schlüssel")) } footer: {
            Text(L("A key older than \(KeyHealth.rotateAfterDays) days is worth replacing.", "Einen Schlüssel, der älter als \(KeyHealth.rotateAfterDays) Tage ist, erneuerst du besser."))
        }
    }

    /// The same value written again takes the protection that is on now.
    private func rewrite(_ keys: [PhoneStore.TokenKey]) {
        let done = keys.filter { k in store.ownToken(k).map { store.setOwnToken(k, $0) } ?? false }
        if !done.isEmpty { AuditTrail.record(.init(at: Date(), event: .keysRewritten, platform: "iPhone", name: "", detail: "strict key protection on")) }
    }

    @ViewBuilder private func keyRow(_ k: PhoneStore.TokenKey, now: Date) -> some View {
        let name = k == .github ? "GitHub" : k.rawValue.capitalized
        if store.ownToken(k) == nil {
            // From the Mac (iPhone link): it is renewed there.
            LabeledContent { Text(L("from your Mac · renew it there", "vom Mac · dort erneuern")).foregroundStyle(.secondary) } label: { Text(verbatim: name) }
        } else {
            let d = KeyHealth.ageDays(savedAt: KeyHealth.savedAt(k.rawValue), now: now)
            let old = (d ?? 0) >= KeyHealth.rotateAfterDays
            let age = d.map { n in n < 1 ? L("saved today", "heute gespeichert") : n == 1 ? L("saved yesterday", "gestern gespeichert") : L("saved \(n) days ago", "vor \(n) Tagen gespeichert") }
                ?? L("saved before this was tracked", "gespeichert, bevor das Alter gemerkt wurde")
            if old {
                Button { dismiss() } label: {
                    LabeledContent {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(age).foregroundStyle(Color.warningText)
                            Text(L("Replace key …", "Schlüssel ersetzen …")).font(.footnote)
                        }
                    } label: { Text(verbatim: name) }
                }
                .foregroundStyle(.primary)
                .accessibilityHint(L("Goes back to Settings, where the key is typed", "Geht zurück zu den Einstellungen, wo der Schlüssel eingegeben wird"))
            } else {
                LabeledContent { Text(age).foregroundStyle(.secondary) } label: { Text(verbatim: name) }
            }
        }
    }

    @ViewBuilder private func expiry(_ e: Date, now: Date) -> some View {
        switch KeyHealth.expiry(of: e, now: now) {
        case .over:
            Label(L("The GitHub token has expired.", "Das GitHub-Token ist abgelaufen."), systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText)
            Link(destination: URL(string: "https://github.com/settings/tokens")!) {
                Label(L("Create a new token", "Neues Token erstellen"), systemImage: "arrow.up.right.square")
            }
        case .soon:
            Label(L("The GitHub token ", "Das GitHub-Token ") + KeyHealth.expiryLine(e, now: now) + ".", systemImage: "exclamationmark.triangle").foregroundStyle(Color.warningText)
            reminder(e, now: now)
        case .ok:
            LabeledContent(L("GitHub token", "GitHub-Token"), value: KeyHealth.expiryLine(e, now: now))
            reminder(e, now: now)
        }
    }

    /// A local note a week before the token ends; it names no key and no project.
    @ViewBuilder private func reminder(_ end: Date, now: Date) -> some View {
        if let at = KeyHealth.reminderDate(end, now: now) {
            if let r = reminded, abs(r.timeIntervalSince(at)) < 60 {
                Label(L("Reminder set", "Erinnerung gesetzt"), systemImage: "bell.fill").foregroundStyle(.secondary)
            } else {
                Button { Task { if await KeyReminder.schedule(at: at) { reminded = at } } } label: {
                    Label(L("Remind me 7 days before", "7 Tage vorher erinnern"), systemImage: "bell")
                }
            }
        }
    }
}

/// The token reminder: one pending note, replaced when set again.
enum KeyReminder {
    static let id = "keyhealth.github-expiry"
    static let key = "keyHealth.reminderAt"

    @MainActor static func schedule(at: Date) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let c = UNMutableNotificationContent()
        c.title = "Deploy Center"
        c.body = L("Your GitHub token ends in 7 days. Create a new one and save it in the app.", "Dein GitHub-Token endet in 7 Tagen. Erstelle ein neues und speichere es in der App.")
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard (try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))) != nil else { return false }
        UserDefaults.standard.set(at, forKey: key)
        return true
    }
}
