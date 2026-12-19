// Deploy Center for iPhone and iPad — List, details, settings. System fonts and colours only:
// Dynamic Type, dark mode and VoiceOver come with them.

import CoreSpotlight
import SwiftUI
import TipKit
import UniformTypeIdentifiers
import UserNotifications

struct RootView: View {
    @ObservedObject var store: PhoneStore
    @StateObject private var asks = Asks()
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Per window: with Stage Manager two windows can show two projects.
    @SceneStorage("selection") private var selection: String?
    @State private var settings = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var insightsPage = false
    @State private var historyPage = false
    @State private var connect = false
    @State private var recent = false
    /// Kept by the scene: if iOS ends the app while someone adds a widget, the guide opens again (IDEEN-74 ui 1431).
    @SceneStorage("setupGuideOpen") private var guide = false
    @AppStorage(SetupStep.pendingKey) private var setupPending = false
    @State private var captured = UIScreen.main.isCaptured
    /// A widget link that came before the list was read: name and platform.
    @State private var pendingOpen: [String]?
    /// When it was set: a link the first list does not hold is dropped after DeepLink.patience.
    @State private var pendingAt = Date.distantPast

    private var selected: PhoneProject? { selection.flatMap { key in store.projects.first { $0.key == key } } }

    /// Opens the deploy question of a listed project; false when the list does not hold it (yet).
    private func openDeploy(_ key: String) -> Bool {
        guard let p = store.projects.first(where: { $0.key == key }) else { return false }
        store.confirmDeployKey = nil
        selection = key
        if asks.canDeploy(p, store) { asks.deploy = p }
        // A widget or note asked for a deploy that cannot start: say why instead of only showing the project.
        else if let why = p.deployBlocked(running: store.running[p.key] != nil, offline: store.offline) { store.say(why) }
        return true
    }

    private var guideDue: Bool {
        SetupStep.isDue(pending: setupPending, hasAccount: store.booted && store.hasAccount, demo: store.demo,
                        sheetOpen: settings || connect || recent || store.locked)
    }

    var body: some View {
        NavigationSplitView {
            Group {
                if !store.booted && store.projects.isEmpty && !store.demo { ProgressView().accessibilityLabel(L("Loading projects", "Projekte werden geladen")) }
                else if !store.demo && !store.hasAccount { Welcome(store: store, settings: $settings, connect: $connect) }
                else { ProjectList(store: store, asks: asks, selection: $selection, settings: $settings) }
            }
            .navigationTitle("Deploy Center")
            // At the largest text sizes the large title is cut ("Deploy Cent…"): the small one fits in the bar.
            .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { recent = true } label: { Image(systemName: "clock.arrow.circlepath") }
                        .accessibilityLabel(L("Recent deploys", "Letzte Deploys"))
                        .accessibilityInputLabels([L("Recent deploys", "Letzte Deploys"), L("Timeline", "Zeitleiste")])
                }
                // On the iPad's sidebar there is room: Insights one tap away, not only in Settings (IDEEN-74 ui 1162).
                if UIDevice.current.userInterfaceIdiom == .pad && store.hasAccount && !store.locked {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { insightsPage = true } label: { Image(systemName: "chart.bar") }
                            .accessibilityLabel(L("Insights", "Einblicke"))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { settings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(L("Settings", "Einstellungen"))
                        .accessibilityInputLabels([L("Settings", "Einstellungen"), L("Preferences", "Optionen")])
                }
            }
        } detail: {
            if let p = selected {
                // A stack of its own: the log and the history push inside the detail column on iPad too.
                NavigationStack { ProjectDetail(store: store, asks: asks, project: p) }.id(p.key)
            } else if store.projects.isEmpty && (store.loadedAt != nil || store.offline) && (store.demo || store.hasAccount) {
                // iPad: why the list is empty, where there is room for it (IDEEN-74 ui 167).
                EmptyState(store: store, settings: $settings)
            } else {
                ContentUnavailableView(L("No project selected", "Kein Projekt ausgewählt"), systemImage: "square.stack.3d.up")
            }
        }
        .focusedSceneValue(\.deployActions, DeployActions(
            reload: { Task { await store.reload() } },
            // Behind the lock screen ⌘, and ⌘D do nothing: no names, no settings until it is unlocked.
            settings: { if !store.locked { settings = true } },
            // No second question over an open one.
            deploy: store.locked || asks.busy ? nil : selected.flatMap { p in asks.canDeploy(p, store) ? { asks.deploy = p } : nil },
            deployAll: { () -> (() -> Void)? in
                let ready = store.projects.filter { $0.group == .waiting && asks.canDeploy($0, store) }
                return store.locked || asks.busy || ready.isEmpty ? nil : { asks.deployAll = ready }
            }(),
            loading: store.loading))
        .focusedSceneValue(\.selectedKey, $selection)
        // Once, after the first connection: test, widgets, notifications.
        .onChange(of: guideDue, initial: true) { _, due in if due { setupPending = false; guide = true } }
        .sheet(isPresented: $guide) { SetupGuideView(store: store) }
        .deployQuestions(store: store, asks: asks)
        // The tap after Face ID comes at once (Siri's suggestion is given after the deploy is confirmed, in PhoneStore.deploy).
        .onChange(of: asks.deploy?.key) { _, k in if k != nil { Haptics.prepare(.deploy) } }
        .onChange(of: asks.rollback?.project.key) { _, k in if k != nil { Haptics.prepare(.rollback) } }
        // "View log" from a note: a sheet already open would swallow it, so it closes first and the log follows.
        .onChange(of: store.logKey) { _, k in
            guard let k, settings || recent || insightsPage || historyPage || connect else { return }
            settings = false; recent = false; insightsPage = false; historyPage = false; connect = false
            store.logKey = nil
            Task { try? await Task.sleep(for: .milliseconds(600)); store.logKey = k }
        }
        .sheet(isPresented: $settings) { SettingsView(store: store) }
        .sheet(isPresented: $recent) { RecentDeploysView(store: store) }
        .sheet(isPresented: $insightsPage) { NavigationStack { InsightsView(store: store) } }
        .sheet(isPresented: $historyPage) { NavigationStack { NoteInboxView(store: store) } }
        // Our own sentence first, then the system's question (IDEEN-12 C12).
        .alert(L("Get notified when a deploy is done?", "Benachrichtigen, wenn ein Deploy fertig ist?"), isPresented: $store.askNotes) {
            Button(L("Continue", "Weiter")) { Task { await Notes.askOnce() } }
            // "Not now" is remembered: the question is not asked at every deploy.
            Button(L("Not now", "Nicht jetzt"), role: .cancel) { UserDefaults.standard.set(true, forKey: "notesAskDeclined") }
        } message: {
            Text(L("Deploy Center can tell you when a deploy you started is live or has failed, even when the app is in the background. Next, iOS asks for permission. You can change this later in Settings.",
                   "Deploy Center kann dir sagen, wann ein gestarteter Deploy live ist oder fehlgeschlagen ist, auch wenn die App im Hintergrund ist. Danach fragt iOS um Erlaubnis. Das lässt sich später in den Einstellungen ändern."))
        }
        .sheet(isPresented: $connect) { ConnectMacView(store: store) }
        .onChange(of: phase) { _, p in
            guard p == .active, !store.demo, !store.loading else { return }
            store.forgetKeptTokens()    // the keychain may have changed while the app was away
            Task {
                let had = store.linked
                await store.refreshLink()
                // Back after a while: read again, the list would show an old state otherwise.
                let old = store.loadedAt.map { Date().timeIntervalSince($0) > 5 * 60 } ?? true
                if store.linked != had || old { await store.reload() }
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { a in if let k = Spotlight.key(a) { selection = k } }
        .onContinueUserActivity(Spotlight.activity) { a in if let k = Spotlight.key(a) { selection = k } }
        .onChange(of: store.openKey, initial: true) { _, k in if let k { selection = k; store.openKey = nil } }
        // The key stays until its project is listed: a link that started the app must not get lost before the first load.
        .onChange(of: store.confirmDeployKey, initial: true) { _, k in
            guard let k, !openDeploy(k) else { return }
            Task {
                await store.reload()
                guard store.confirmDeployKey == k, !openDeploy(k) else { return }
                store.confirmDeployKey = nil
                store.say(L("Project not found. Nothing was started. It may be hidden or belong to another account.", "Projekt nicht gefunden. Es wurde nichts gestartet. Es ist vielleicht ausgeblendet oder gehört zu einem anderen Konto."), error: true)
            }
        }
        .onChange(of: store.projects) { _, _ in
            guard let w = pendingOpen, let first = w.first else { return }
            // A link from an hour ago must not open a project that appears now.
            if Date().timeIntervalSince(pendingAt) > DeepLink.patience { pendingOpen = nil; return }
            if first.hasPrefix("key:") {
                let k = String(first.dropFirst(4))
                if store.projects.contains(where: { $0.key == k }) { selection = k; pendingOpen = nil }
            } else { open(name: first, platform: w.count > 1 ? w[1] : nil) }
        }
        // A link to a project the first full list does not hold is dropped: a later list must not open it by surprise.
        .onChange(of: store.loadedAt) { _, t in
            guard t != nil, let w = pendingOpen, let first = w.first else { return }
            if Date().timeIntervalSince(pendingAt) > DeepLink.patience { pendingOpen = nil; return }
            if first.hasPrefix("key:") {
                let k = String(first.dropFirst(4))
                if store.projects.contains(where: { $0.key == k }) { selection = k }
            } else { open(name: first, platform: w.count > 1 ? w[1] : nil) }
            pendingOpen = nil
        }
        // deploycenter://select?project=<name>&platform=<Vercel|Render>, from the widget. It only shows the project.
        .onOpenURL { url in
            guard url.scheme == "deploycenter" else { return }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            // deploycenter://settings and deploycenter://reload: harmless. deploycenter://deploy?key=…: only opens the question; a tap and Face ID still start it (IDEEN-12 C34).
            switch url.host {
            case "settings": if !store.locked { settings = true }; return
            case "insights": if !store.locked { insightsPage = true }; return
            case "history": if !store.locked { historyPage = true }; return
            case "reload": Task { await store.reload() }; return
            case "deploy":
                // Selected only once it is found: an unknown key would open an empty page.
                if let key = items.first(where: { $0.name == "key" })?.value { store.confirmDeployKey = key }
                return
            default: break
            }
            // The key is exact; name and platform are the fallback for links from an older widget or the Mac.
            if let key = items.first(where: { $0.name == "key" })?.value, !key.isEmpty {
                if store.projects.contains(where: { $0.key == key }) { selection = key; pendingOpen = nil } else { pendingOpen = ["key:" + key]; pendingAt = Date() }
                return
            }
            guard let name = items.first(where: { $0.name == "project" })?.value else { return }
            open(name: name, platform: items.first { $0.name == "platform" }?.value)
        }
        .task {
            // "Show tips again" in Settings: TipKit forgets what was shown only before it starts (IDEEN-74 ui 1171).
            if UserDefaults.standard.bool(forKey: SettingsView.resetTipsKey) {
                UserDefaults.standard.removeObject(forKey: SettingsView.resetTipsKey)
                try? Tips.resetDatastore()
            }
            try? Tips.configure()
            // The swipe tip waits for the second launch (GuideCards).
            await SwipeTip.opened.donate()
            Background.schedule()
            await store.reload()
            Task { await store.resumeFollowed() }
            #if DEBUG
            // For screenshots: -open <name> selects a project, -settings shows the settings.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-open"), i + 1 < args.count {
                selection = store.projects.first { $0.name == args[i + 1] }?.key
            }
            #endif
            // Wide screens: an empty detail column helps nobody. The window's own choice stays.
            if sizeClass == .regular && selected == nil {
                selection = (store.projects.first { $0.group == .attention } ?? store.projects.first { $0.group == .waiting })?.key
            }
            #if DEBUG
            if args.contains("-settings") { try? await Task.sleep(for: .seconds(1)); settings = true }
            if args.contains("-insights") { try? await Task.sleep(for: .seconds(1)); insightsPage = true }
            if args.contains("-history") { try? await Task.sleep(for: .seconds(1)); historyPage = true }
            // -keepalive: runs the background-time helper once, without a deploy (a check that it does not crash).
            if args.contains("-keepalive") {
                let k = KeepAlive.start(title: "Test", subtitle: "Deploy Center")
                try? await Task.sleep(for: .seconds(2)); k.update("building", fraction: 0.5)
                try? await Task.sleep(for: .seconds(2)); k.finish(success: true)
                store.say("keepalive ok")
            }
            #endif
        }
        // Under the list, not over its last row (IDEEN-12 C10).
        .safeAreaInset(edge: .bottom) {
            if let names = store.undoNames {
                HStack {
                    Text(names.count == 1 ? L("\(names[0]) starts in a moment …", "\(names[0]) startet gleich …") : L("\(PhoneProject.nameList(names)) start in a moment …", "\(PhoneProject.nameList(names)) starten gleich …")).font(.callout)
                    Spacer()
                    Button(L("Cancel deploy", "Deploy abbrechen")) { store.undoKeys = [] }.buttonStyle(.borderedProminent)
                }
                .padding().background(.bar)
            } else if let m = store.message { Toast(store: store, text: m) }
        }
        .sensoryFeedback(trigger: store.messageSerial) { _, _ in
            guard store.message != nil, Haptics.on else { return nil }
            return store.messageIsError ? .error : .success
        }
        // App lock (optional) and the cover in the app switcher: nothing of the list shows.
        .overlay {
            // Not while Face ID asks: its sheet makes the app inactive too, and the cover would flicker over the question (IDEEN-12 C8).
            if store.locked || (PhoneStore.lockOnOpen && !store.demo && ((phase != .active && !store.authenticating) || store.graceExpired)) {
                LockCover(store: store)
            } else if captured && !store.demo {
                // Screen recording or mirroring: the names stay out of it (IDEEN-12 C41).
                CapturedCover()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in captured = UIScreen.main.isCaptured }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            store.lockIfAway()
            if store.locked { Task { await store.unlock() } }
        }
        // Sheets lie above the cover: close them when locking (the settings sheet takes its own QR sheet along).
        .onChange(of: store.locked) { _, on in if on { settings = false; connect = false; recent = false; guide = false } }
    }

    private func open(name: String, platform: String?) {
        // "vercel:web" (the Mac, Alfred and Raycast write it so) or a name with a platform parameter; any case.
        let t = DeepLink.target(project: name, platform: platform)
        if let p = store.projects.first(where: { $0.name == t.name && DeepLink.samePlatform($0.provider.rawValue, t.platform) }) {
            selection = p.key; pendingOpen = nil
        } else if pendingOpen == nil || pendingOpen?.first != t.name {
            pendingOpen = [t.name] + (t.platform.map { [$0] } ?? []); pendingAt = Date()
        }
    }
}
