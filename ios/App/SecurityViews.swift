// Deploy Center for iPhone — What the phone knows about its own security, and the screens that show it (IDEEN-74 E388,
// E398, E404, E405, E407, E420, F434, F484, F500): the facts for SecurityCheck and PolicyCheck, the report to the MDM
// (com.apple.feedback.managed), the banner over the list, the page "Security check" and the page "Managed settings".
// The rules themselves are pure (SecurityCheck, PolicyCheck, Freeze, ManagedRows) and tested in ios/Tests.

import LocalAuthentication
import SwiftUI
import UIKit

@MainActor
enum DeviceFacts {
    /// The newest major iOS version this build knows of (the app does not ask the internet); one behind is fine.
    static let newestMajor = 26
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var appBuild: String? { Bundle.main.infoDictionary?["CFBundleVersion"] as? String }

    /// The jailbreak probe reads files: once per start is enough.
    private static var integrity: [DeviceIntegrity.Finding]?
    static func findings() -> [DeviceIntegrity.Finding] {
        if let f = integrity { return f }
        let f = DeviceIntegrity.probeHere(); integrity = f; return f
    }

    static func keyAges() -> [String: Int] {
        var out: [String: Int] = [:]
        for k in [PhoneStore.TokenKey.vercel, .render, .github] where PhoneStore.shared.ownToken(k) != nil {
            if let d = KeyHealth.ageDays(savedAt: KeyHealth.savedAt(k.rawValue)) { out[k.rawValue] = d }
        }
        return out
    }

    static func facts() -> SecurityCheck.Facts {
        let ctx = LAContext(), d = UserDefaults.standard
        let passcode = ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        let bio = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        let changed = BiometryState.compare(stored: d.string(forKey: BiometryState.key),
                                            current: BiometryState.fingerprint(ctx.evaluatedPolicyDomainState)) == .changed
        let m = ManagedConfig.current
        var facts = SecurityCheck.Facts(passcode: passcode,biometrics: bio, appLock: m.appLock(user: PhoneStore.lockOnOpen),
                                   strictKeys: Keychain.strict, keyAgeDays: keyAges(),
                                   keyMaxAgeDays: m.keyMaxAgeDays ?? KeyHealth.rotateAfterDays, osVersion: UIDevice.current.systemVersion,
                                   newestMajor: newestMajor, jailbreak: DeviceIntegrity.level(findings()), biometryChanged: changed)
        facts.keysFromMac = [PhoneStore.TokenKey.vercel, .render, .github].contains { PhoneStore.shared.ownToken($0) == nil && PhoneStore.shared.token($0) != nil }
        return facts
    }

    static func state(_ f: SecurityCheck.Facts) -> PolicyCheck.State {
        let gh = PhoneStore.shared.token(.github).flatMap(PolicyCheck.fineGrained(githubKey:))
        var s = PolicyCheck.State(appVersion: appVersion, appBuild: appBuild, osVersion: f.osVersion, keyAgeDays: f.keyAgeDays, hasPasscode: f.passcode,
                                  hasBiometrics: f.biometrics, jailbreakSuspect: f.jailbreak == .suspect, appLockOn: f.appLock,
                                  githubFineGrained: gh)
        s.vercelTeams = PhoneStore.shared.reachedTeams; s.renderOwners = PhoneStore.shared.reachedOwners
        return s
    }

    /// Looks again, keeps the violations for the banner and the deploy buttons, and reports to the MDM (only when managed).
    /// Called when the app comes to the front and when the MDM changes the configuration.
    static func refresh(_ store: PhoneStore) {
        let m = ManagedConfig.current, f = facts()
        let v = PolicyCheck.run(m, state(f))
        if store.policyViolations != v { store.policyViolations = v }
        let keys = [PhoneStore.TokenKey.vercel, .render, .github].filter { (store.ownToken($0) ?? store.linkedToken($0)) != nil }.map(\.rawValue)
        let feedback = ManagedConfig.feedback(config: m, appVersion: appVersion, appBuild: appBuild, keysSet: keys, oldestKeyDays: f.keyAgeDays.values.max(),
                                              now: Date(), violations: PolicyCheck.codes(of: v),
                                              security: SecurityCheck.run(f))
        ManagedConfig.report(feedback, config: m)
        selfTest(store, SecurityCheck.run(f))
    }

    /// The security self-test, once after each app update: a note only when something got worse.
    static func selfTest(_ store: PhoneStore, _ items: [SecurityCheck.Item]) {
        guard !store.demo else { return }
        let d = UserDefaults.standard
        let last = d.data(forKey: SecurityCheck.lastKey).flatMap { try? JSONDecoder().decode(SecurityCheck.Snapshot.self, from: $0) }
        guard let r = SecurityCheck.selfTest(items, version: "\(appVersion) (\(appBuild ?? "?"))", last: last) else { return }
        d.set(try? JSONEncoder().encode(r.keep), forKey: SecurityCheck.lastKey)
        if !r.worse.isEmpty { store.say(SecurityCheck.worseText(r.worse), error: true) }
    }
}

/// Over the list: the most urgent policy violation, a freeze the MDM set, or signs of a jailbreak (IDEEN-74 E407, E420, F434).
struct PolicyBanner: View {
    @ObservedObject var store: PhoneStore

    var body: some View {
        let now = Date(), m = ManagedConfig.current
        let freeze = Freeze.active(Freeze.timeline(mdm: m.freezeCalendar ?? [], team: [], macUntil: nil, now: now).spans, now: now)
        let top = PolicyCheck.banner(store.policyViolations)
        // DC-P005 already says it when the MDM looks at it; an unmanaged phone still gets the hint.
        let jbHint = DeviceIntegrity.level(DeviceFacts.findings()) == .suspect && !store.policyViolations.contains { $0.code == "DC-P005" }
        if !store.demo, top != nil || freeze != nil || jbHint {
            Section {
                if let top {
                    Label(top.text, systemImage: top.severity == .block ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(top.severity == .block ? Color.errorText : Color.warningText)
                        .accessibilityLabel((top.severity == .block ? L("Deploys rest: ", "Deploys ruhen: ") : L("Warning: ", "Warnung: ")) + top.text)
                }
                if let freeze {
                    Label(Freeze.banner(freeze, now: now, zone: m.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current), systemImage: "snowflake")
                }
                if jbHint {
                    Label(DeviceIntegrity.summary(DeviceFacts.findings()) + " " + L("Other apps may read the keys here.", "Andere Apps könnten hier die Schlüssel lesen."),
                          systemImage: "exclamationmark.shield").foregroundStyle(Color.warningText)
                }
            }
        }
    }
}

/// Settings › Security check: the traffic light, what to do, and a text for the IT without names (IDEEN-74 F484–F487).
struct SecurityCheckView: View {
    @ObservedObject var store: PhoneStore
    @State private var items: [SecurityCheck.Item] = []

    var body: some View {
        List {
            Section {
                let light = SecurityCheck.light(items)
                Label(light == .green ? L("All good", "Alles in Ordnung") : light == .yellow ? L("Worth a look", "Einen Blick wert") : L("Fix this first", "Zuerst beheben"),
                      systemImage: icon(light)).foregroundStyle(color(light)).font(.headline)
            }
            Section {
                ForEach(items, id: \.id) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(i.title, systemImage: icon(i.light)).foregroundStyle(color(i.light))
                        Text(i.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Section {
                ShareLink(item: SecurityCheck.shareText(items, appVersion: DeviceFacts.appVersion, now: Date())) {
                    Label(L("Send to your IT", "An die IT senden"), systemImage: "square.and.arrow.up")
                }.managedShare()
            } footer: {
                Text(L("The text holds the lights and titles only: no project, team or account name and no key.",
                       "Der Text enthält nur Ampeln und Titel: keinen Projekt-, Team- oder Kontonamen und keinen Schlüssel."))
            }
        }
        .navigationTitle(L("Security check", "Sicherheits-Check"))
        .task { items = SecurityCheck.run(DeviceFacts.facts()) }
        .refreshable { items = SecurityCheck.run(DeviceFacts.facts()) }
    }

    private func icon(_ l: SecurityCheck.Light) -> String {
        switch l { case .green: "checkmark.circle.fill"; case .yellow: "exclamationmark.triangle.fill"; case .red: "xmark.octagon.fill" }
    }
    private func color(_ l: SecurityCheck.Light) -> Color {
        switch l { case .green: .successText; case .yellow: .warningText; case .red: .errorText }
    }
}

/// Settings › Managed settings: who manages the app, how to reach their IT, and every value they set (IDEEN-74 E388, E404, E405).
struct ManagedView: View {
    var body: some View {
        let m = ManagedConfig.current
        let rows = ManagedRows.rows(UserDefaults.standard.dictionary(forKey: ManagedConfig.defaultsKey))
        List {
            Section {
                Text(m.organizationName.map { L("Managed by \($0)", "Verwaltet von \($0)") } ?? L("Managed by your organization", "Von deiner Organisation verwaltet"))
                    .font(.headline)
                if let u = m.supportLink {
                    Link(destination: u) { Label(L("Contact your IT", "IT kontaktieren"), systemImage: "questionmark.bubble") }
                }
            } footer: {
                Text(L("These values come from your organization's device management. They can only make the app stricter; you cannot change them here.",
                       "Diese Werte kommen aus der Geräteverwaltung deiner Organisation. Sie machen die App nur strenger; ändern kannst du sie hier nicht."))
            }
            Section(L("Values", "Werte")) {
                ForEach(rows.filter { !$0.unknown }, id: \.name) { r in
                    LabeledContent { Text(verbatim: r.value).multilineTextAlignment(.trailing) } label: { Text(verbatim: r.name).font(.callout.monospaced()) }
                }
            }
            let unknown = rows.filter(\.unknown)
            if !unknown.isEmpty || !m.problems.isEmpty {
                Section(L("Not used", "Nicht verwendet")) {
                    ForEach(unknown, id: \.name) { r in
                        Label { Text(verbatim: r.name).font(.callout.monospaced()) } icon: { Image(systemName: "questionmark.circle") }
                            .accessibilityLabel(L("\(r.name): this app does not know the key", "\(r.name): diesen Schlüssel kennt die App nicht"))
                    }
                    ForEach(m.problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.warningText) }
                }
            }
        }
        .navigationTitle(L("Managed settings", "Verwaltete Einstellungen"))
    }
}

/// On the window: a new look when the app comes to the front or the MDM changes the configuration (IDEEN-74 E387, E398),
/// and after a screenshot the question whether to hide the names, at most once a day (F432).
struct DeviceWatch: ViewModifier {
    @ObservedObject var store: PhoneStore
    @Environment(\.scenePhase) private var phase
    @State private var lastPolicy = DeviceWatch.managedNow()
    @State private var askHide = false
    static let askedKey = "screenshotHintAt"
    static func managedNow() -> [ManagedRows.Row] { ManagedRows.rows(UserDefaults.standard.dictionary(forKey: ManagedConfig.defaultsKey)) }

    func body(content: Content) -> some View {
        content
            .onChange(of: phase, initial: true) { _, p in if p == .active { DeviceFacts.refresh(store) } }
            // Every defaults write sends this; only a change of the MDM's values counts.
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
                let now = DeviceWatch.managedNow()
                guard now != lastPolicy else { return }
                lastPolicy = now
                store.projects = store.projects    // names hidden or shown again
                store.writeSnapshot()              // widgets, Spotlight, quick actions
                DeviceFacts.refresh(store)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
                let d = UserDefaults.standard, last = d.object(forKey: Self.askedKey) as? Date ?? .distantPast
                guard !store.demo, !NameMask.on, !store.projects.isEmpty, Date().timeIntervalSince(last) > 86_400 else { return }
                d.set(Date(), forKey: Self.askedKey)
                askHide = true
            }
            .alert(L("Hide the project names?", "Projektnamen verbergen?"), isPresented: $askHide) {
                Button(L("Hide names", "Namen verbergen")) {
                    UserDefaults.standard.set(true, forKey: NameMaskSwitch.key)
                    NameMaskSwitch.changed(true, store: store)
                }
                Button(L("Not now", "Nicht jetzt"), role: .cancel) {}
            } message: {
                Text(L("The screenshot shows the names of your projects. With hidden names, screenshots and the lock screen show stand-ins.",
                       "Der Screenshot zeigt die Namen deiner Projekte. Mit verborgenen Namen zeigen Screenshots und der Sperrbildschirm Platzhalter."))
            }
    }
}
