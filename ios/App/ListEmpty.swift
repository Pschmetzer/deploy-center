// The list before it has rows: the grey placeholder rows of the first read, and the empty state when nothing came back
// (IDEEN-74 ui 139–168).

import SwiftUI

/// Grey placeholder rows while the first read is under way (instead of a lone spinner).
struct SkeletonRows: View {
    var density = RowDensity.comfortable
    var slow = SlowLoad.normal
    var settings: () -> Void = {}
    /// The same width as the state symbol of a real row, so the text starts where it will (ui 141).
    @ScaledMetric(relativeTo: .title3) private var iconWidth = 24.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 18) {
                if slow >= .slow {
                    Text(L("Still loading – the connection seems slow.", "Lädt noch – die Verbindung scheint langsam.")).font(.footnote).foregroundStyle(.secondary)
                }
                if slow == .stuck { Button(L("Open settings", "Einstellungen öffnen"), action: settings).buttonStyle(.bordered) }
                // As many rows as the height holds: no empty half on a tall iPad, none cut off in landscape (ui 139).
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(0..<ListPick.placeholderRows(height: geo.size.height - 24, density: density), id: \.self) { _ in placeholder }
                }
                .redacted(reason: .placeholder)
                // The default placeholder is barely there on a dark grouped background (ui 150).
                .foregroundStyle(Color(.systemGray3))
                // A slow pulse: it is loading, not frozen; still with Reduce Motion (ui 143).
                .opacity(pulse ? 0.45 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Loading projects", "Projekte werden geladen"))
            }
            .padding(.horizontal)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The list's section backgrounds do not shine through (ui 145).
        .background(Color(.systemGroupedBackground))
        .onAppear {
            // Said even when VoiceOver's focus is elsewhere (ui 146); the list says when it is done.
            AccessibilityNotification.Announcement(L("Loading projects", "Projekte werden geladen")).post()
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private var placeholder: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.fill").font(.title3).frame(width: iconWidth)
            // The detailed row has a second mark (status and avatar).
            if density == .comfortable { Image(systemName: "circle.fill").font(.title3).frame(width: iconWidth) }
            VStack(alignment: .leading, spacing: 2) {
                // One line each, also at AX5: even grey bars (ui 149).
                Text(L("Project name placeholder", "Platzhalter für den Projektnamen")).font(.body.weight(.semibold)).lineLimit(1)
                Text(L("waiting · Vercel", "wartet · Vercel")).font(.caption).lineLimit(1)
                // The detailed row's third line, the domain (ui 142).
                if density == .comfortable { Text(L("shop-web.example.com", "shop-web.example.com")).font(.caption2).lineLimit(1) }
            }
        }
    }
}

/// Opens Settings at a field: "Settings" in the empty state goes to the Vercel team ID (ui 159).
@MainActor enum SettingsJump {
    static var vercelTeam = false
}

/// Keys are set, but nothing came back: why, and what to do.
struct EmptyState: View {
    @ObservedObject var store: PhoneStore
    @Binding var settings: Bool
    @AccessibilityFocusState private var titleFocus: Bool
    @State private var showAll = false
    /// When the last read ended: the app keeps trying, and this shows it (ui 163).
    @State private var triedAt: Date?

    private var offlineFirst: Bool { store.offline && store.loadedAt == nil }
    private var keyProblem: Bool { EmptyHint.keyProblem(store.errors, refused: store.keyRefused) }

    var body: some View {
        // In a scroll view, so the pull to reload works here too, and a long error at AX5 scrolls instead of pushing the buttons away (ui 161).
        GeometryReader { geo in
            ScrollView {
                content.frame(maxWidth: .infinity).frame(minHeight: geo.size.height)
            }
            .refreshable { await store.refreshByHand() }
        }
        .onAppear {
            triedAt = triedAt ?? Date()
            // VoiceOver starts at the title, not somewhere in the toolbar (ui 162).
            titleFocus = true
        }
        .onChange(of: store.loading) { was, now in if was && !now { triedAt = Date() } }
    }

    private var content: some View {
        ContentUnavailableView {
            title
        } description: {
            VStack(spacing: 10) { description }
        } actions: {
            actions
        }
    }

    private var title: some View {
        Group {
            if offlineFirst {
                Label { Text(L("You are offline", "Du bist offline")) } icon: { Image(systemName: "wifi.slash").foregroundStyle(Color.warningText) }
            } else if store.errors.isEmpty {
                Label(L("No projects found", "Keine Projekte gefunden"), systemImage: "tray")
            } else {
                // The state at a glance: the warning symbol in colour (ui 168).
                Label { Text(L("Could not read your projects", "Deine Projekte konnten nicht gelesen werden")) } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.warningText)
                }
            }
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($titleFocus)
    }

    @ViewBuilder private var description: some View {
        if offlineFirst {
            Text(L("Deploy Center needs a connection to read your projects. They load when you are back online.",
                   "Deploy Center braucht Internet, um deine Projekte zu lesen. Sie laden, sobald du wieder online bist."))
            if let t = triedAt {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(L("Last tried \(relative(t))", "Zuletzt versucht \(relative(t))")).font(.footnote)
                }
            }
        } else if store.errors.isEmpty {
            Text(L("The keys work, but these accounts show no projects or services. For a Vercel team, enter its team ID in Settings. For Render, check that the key comes from the account that owns the services.",
                   "Die Schlüssel funktionieren, aber diese Konten zeigen keine Projekte oder Dienste. Für ein Vercel-Team trage seine Team-ID in den Einstellungen ein. Bei Render prüfe, ob der Schlüssel von dem Konto stammt, dem die Dienste gehören."))
            // Which accounts were asked: a wrong team shows at once (ui 164).
            if let c = EmptyHint.checked(vercel: store.token(.vercel) != nil, team: store.teamCache?.team, render: store.token(.render) != nil, masked: NameMask.on) {
                Text(c).font(.footnote)
            }
        }
        // Errors are named also when offline (ui 166).
        if !store.errors.isEmpty { errors }
    }

    /// Left-aligned, one per line, selectable, three lines each until "More" (ui 154, 155).
    private var errors: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(store.errors.enumerated()), id: \.offset) { _, e in
                Text(e).font(.callout).multilineTextAlignment(.leading).lineLimit(showAll ? nil : 3).textSelection(.enabled)
                ErrorHelpLink(message: e)
            }
            if store.errors.count > 1 || store.errors.joined().count > 160 {
                Button(showAll ? L("Less", "Weniger") : L("More", "Mehr")) { showAll.toggle() }.font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var actions: some View {
        // A refused key is the likely cause: checking the keys is the first thing to offer (ui 165).
        if keyProblem && !offlineFirst {
            Button(L("Check keys", "Schlüssel prüfen")) { settings = true }.buttonStyle(.borderedProminent)
            tryAgain.buttonStyle(.bordered)
        } else {
            tryAgain.buttonStyle(.borderedProminent)
            Button(L("Settings", "Einstellungen")) {
                // No projects with a Vercel key: straight to the team ID field (ui 159).
                if store.errors.isEmpty && store.token(.vercel) != nil { SettingsJump.vercelTeam = true }
                settings = true
            }
        }
        // Offline it loads by itself: the button is off and says why (ui 158).
        if offlineFirst {
            Text(L("Loads automatically when you are online.", "Lädt automatisch, sobald du online bist.")).font(.footnote).foregroundStyle(.secondary)
        }
        // An empty account can still be explored (ui 160).
        if !offlineFirst && store.errors.isEmpty && !store.demo {
            Button(L("Try with demo data", "Mit Demodaten ausprobieren")) { store.demo = true }
        }
    }

    /// The same as the pull: offline it says so instead of reading (ui 156); off while a read runs (ui 157).
    private var tryAgain: some View {
        Button { Task { await store.refreshByHand() } } label: {
            if store.loading { ProgressView() } else { Text(L("Try again", "Erneut versuchen")) }
        }
        .disabled(store.loading || offlineFirst)
    }
}
