// Deploy Center — Widgets: more Control Center controls (iPhone and iPad): the failed deploys and one chosen
// project. They only read the snapshot; a tap opens the app.

#if os(iOS)
import SwiftUI
import WidgetKit
import AppIntents

/// The failed deploys as a red number.
struct FailedControl: ControlWidget {
    struct Value: ControlValueProvider {
        var previewValue: Int { 1 }
        /// -1: not known.
        func currentValue() async throws -> Int {
            guard let s = DeploySnapshot.read(), s.connected != false, !s.isStale(at: Date()),
                  s.failed > 0 || s.allRead else { return -1 }
            return s.failed
        }
    }
    private func newestFailed() -> URL {
        let row = DeploySnapshot.read()?.projects.filter { $0.status == .failed }.max { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
        var c = URLComponents(); c.scheme = "deploycenter"; c.host = "select"
        if let key = row?.key { c.queryItems = [URLQueryItem(name: "key", value: key)] }
        return (row?.key == nil ? nil : c.url) ?? URL(string: "deploycenter://")!
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.failed", provider: Value()) { n in
            // Straight to the newest failed project, when the snapshot names one.
            ControlWidgetButton(action: OpenURLIntent(newestFailed())) {
                if n < 0 { Label(w("Open Deploy Center", "Deploy Center öffnen"), systemImage: "paperplane") }
                else { Label(w.n(n, ("failed deploy", "fehlgeschlagener Deploy"), ("failed deploys", "fehlgeschlagene Deploys")), systemImage: n > 0 ? "xmark.octagon.fill" : "checkmark.circle") }
            }
            .tint(n > 0 ? .red : nil)
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Failed deploys", "Fehlgeschlagene Deploys"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Opens Deploy Center.", "Öffnet Deploy Center."))))
    }
}

/// Whether deploys are closed just now; only shows, a tap opens the app.
struct FreezeControl: ControlWidget {
    struct Value: ControlValueProvider {
        var previewValue: Int { 0 }
        /// 1 closed, 0 open, -1 not known.
        func currentValue() async throws -> Int {
            guard let s = DeploySnapshot.read() else { return -1 }
            if let end = s.freezeUntil, end > Date() { return 1 }
            guard !WidgetRefresh.isOld(.feed, readAt: s.at, now: Date()), let frozen = s.frozen else { return -1 }
            // Closed with no known end; a passed end says nothing about now.
            return !frozen ? 0 : s.freezeUntil == nil ? 1 : -1
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return StaticControlConfiguration(kind: "app.deploycenter.ios.control.freeze", provider: Value()) { state in
            ControlWidgetButton(action: OpenURLIntent(URL(string: "deploycenter://")!)) {
                if state == 1 { Label(w("Deploys closed", "Deploys gesperrt"), systemImage: "snowflake") }
                else if state == 0 { Label(w("Deploys open", "Deploys offen"), systemImage: "checkmark.circle") }
                else { Label(w("Freeze unknown", "Freeze unbekannt"), systemImage: "questionmark.circle") }
            }
            .tint(state == 1 ? .red : state == 0 ? .green : nil)
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Freeze status", "Freeze-Status"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("Whether deploys are closed. Only shows.", "Ob Deploys gesperrt sind. Nur Anzeige."))))
    }
}

/// A project as the control's picker knows it: from the snapshot the app wrote.
struct ControlProject: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Project"
    static let defaultQuery = ControlProjectQuery()
    var id: String
    var name: String
    var platform: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(platform)") }
}

struct ControlProjectQuery: EntityQuery {
    private func all() -> [ControlProject] {
        (DeploySnapshot.read()?.catalog ?? []).map { ControlProject(id: $0.key, name: $0.name, platform: $0.platform) }
    }
    func entities(for identifiers: [String]) async throws -> [ControlProject] { all().filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [ControlProject] { all() }
}

struct ProjectControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Project"
    static let isDiscoverable = false
    @Parameter(title: "Project") var project: ControlProject?
}

/// One project's state; a tap opens it in the app.
struct ProjectControl: ControlWidget {
    struct State: Sendable {
        let key: String?
        let name: String?
        /// nil: nothing waits or the state is not known (`known` tells which).
        let status: DeploySnapshot.Project.Status?
        let known: Bool
    }
    struct Value: AppIntentControlValueProvider {
        func previewValue(configuration: ProjectControlIntent) -> State { State(key: nil, name: configuration.project?.name, status: nil, known: false) }
        func currentValue(configuration: ProjectControlIntent) async throws -> State {
            guard let p = configuration.project else { return State(key: nil, name: nil, status: nil, known: false) }
            let s = DeploySnapshot.read()
            let row = s?.projects.first { $0.key == p.id }
            // A project without a row is up to date only when the list was not cut and the snapshot is fresh.
            // Nothing is known from an old snapshot or while signed out: a row there is as old as the snapshot.
            let current = s.map { !$0.isStale(at: Date()) && $0.connected != false } ?? false
            let unread = s?.catalog?.contains { $0.key == p.id && $0.unknown == true } ?? false
            let host = s?.unread?.contains(p.platform) == true
            let complete = current && !unread && !host && (s?.listsAll ?? false)
            // The app leaves the catalog out while names are hidden: the name chosen earlier is not shown either.
            let hidden = s != nil && s?.catalog == nil
            return State(key: p.id, name: hidden ? nil : p.name, status: current ? row?.status : nil, known: current && (row != nil || complete))
        }
    }
    var body: some ControlWidgetConfiguration {
        let w = galleryWords
        return AppIntentControlConfiguration(kind: "app.deploycenter.ios.control.project", provider: Value()) { s in
            ControlWidgetButton(action: OpenURLIntent(url(s.key))) {
                Label {
                    Text(s.name ?? (s.key == nil ? w("Choose a project", "Projekt wählen") : w("Project", "Projekt")))
                    if s.key != nil { Text(text(s, w)) }
                } icon: {
                    Image(systemName: s.status == .failed ? "xmark.octagon.fill" : s.status == .building ? "hammer.fill"
                          : s.status == .waiting ? "arrow.up.circle.fill" : s.known ? "checkmark.circle" : "paperplane")
                }
            }
            .tint(s.status == .failed ? .red : s.status == nil && s.known ? .green : nil)
        }
        .displayName(LocalizedStringResource(String.LocalizationValue(w("Project state", "Projektstand"))))
        .description(LocalizedStringResource(String.LocalizationValue(w("The state of one project. Opens Deploy Center.", "Der Stand eines Projekts. Öffnet Deploy Center."))))
        .promptsForUserConfiguration()
    }
    private func text(_ s: State, _ w: Words) -> String {
        guard s.known else { return w("State unknown", "Stand unbekannt") }
        switch s.status {
        case .failed: return w("Failed", "Fehlgeschlagen")
        case .building: return w("Building", "Wird gebaut")
        case .waiting: return w("Waiting", "Wartet")
        case nil: return w("Nothing waits", "Nichts wartet")
        }
    }
    private func url(_ key: String?) -> URL {
        var c = URLComponents(); c.scheme = "deploycenter"; c.host = "select"
        if let key { c.queryItems = [URLQueryItem(name: "key", value: key)] }
        return key == nil ? URL(string: "deploycenter://")! : c.url ?? URL(string: "deploycenter://")!
    }
}
#endif
