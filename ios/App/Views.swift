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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    /// Per window: with Stage Manager two windows can show two projects.
    @SceneStorage("selection") private var selection: String?
    /// The selected project's name, for the note when it leaves the list (IDEEN-74 ui 1501).
    @SceneStorage("selectionName") private var selectionName = ""
    /// The group of the iPad's leading column, per window.
    @SceneStorage("sidebarGroup") private var groupRaw = ""
    private var group: Binding<SidebarGroup> { Binding(get: { SidebarGroup(raw: groupRaw) }, set: { groupRaw = $0.raw }) }
    /// The columns the window showed, kept when iPadOS restarts the app (IDEEN-74 ui 1482, 1488).
    @SceneStorage("columns") private var columnsRaw = ""
    /// The window's width and the text size, for the columns shown while none were chosen.
    @State private var width: CGFloat = 0
    @Environment(\.textScale) private var textScale
    @State private var settings = false
    /// A setup link waiting for "Use" (IDEEN-74 E395).
    @State private var setupOffer: SetupLink.Fields?
    /// A link that arrived while the app was locked.
    @State private var heldLink: URL?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var insightsPage = false
    @State private var historyPage = false
    @State private var connect = false
    @State private var recent = false
    /// Kept by the scene: if iOS ends the app while someone adds a widget, the guide opens again (IDEEN-74 ui 1431).
    @SceneStorage("setupGuideOpen") private var guide = false
    @State private var shortcutsPage = false
    @AppStorage(SetupStep.pendingKey) private var setupPending = false
    @AppStorage(Roles.localKey) private var roleLocal = ""
    /// A widget link that came before the list was read: name and platform.
    @State private var pendingOpen: [String]?
    /// When it was set: a link the first list does not hold is dropped after DeepLink.patience.
    @State private var pendingAt = Date.distantPast
    /// The deploy link whose project is being looked for (one reload at a time).
    @State private var lookingFor: String?
    @State private var windowRef = WindowRef()
    /// This window is the one in front: only it shows notes and takes links and notifications (IDEEN-74 ui 1568–1570).
    @State private var keyWindow = true
    /// Back after a while: the list is read again (IDEEN-74 ui 1518).
    @State private var updating = false
    @State private var unread = NoteInbox.load().unread
    @State private var approvalsPage = false
    @State private var sessionsPage = false
    /// When the app was last unlocked: a deploy question right after it explains its own Face ID (IDEEN-74 ui 1594).
    @State private var unlockedAt = Date.distantPast
    /// The log a link asked for: opened once the app is unlocked, never over the lock.
    @State private var linkedLog: String?
    @AccessibilityFocusState private var barFocus: BarButton?
    private enum BarButton: Hashable { case recent, settings, more }

    private var selected: PhoneProject? { selection.flatMap { key in store.projects.first { $0.key == key } } }
    private var anySheet: Bool { settings || connect || recent || guide || insightsPage || historyPage || approvalsPage || sessionsPage || shortcutsPage }
    private var hasData: Bool { store.demo || store.hasAccount }
    private var loadingFirst: Bool { !store.booted && store.projects.isEmpty && !store.demo }
    private var welcome: Bool { !loadingFirst && !store.demo && !store.hasAccount }
    private var wide: Bool { sizeClass == .regular }
    /// A refused key or a GitHub token that ends soon: the gear shows a dot (IDEEN-74 ui 1499).
    private var keysNeedLook: Bool {
        if store.keyRefused { return true }
        guard let e = KeyHealth.expires(host: "api.github.com") else { return false }
        if case .ok(_) = KeyHealth.expiry(of: e) { return false }
        return true
    }
    private var startColumns: NavigationSplitViewVisibility {
        AdaptiveLayout.allColumns(width: width, scale: textScale) ? .all : .doubleColumn
    }
    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get: {
            switch columnsRaw {
            case "all": return .all
            case "double": return .doubleColumn
            case "detail": return .detailOnly
            // Not .automatic: upright, an iPad hid the list and started with an empty page.
            default: return startColumns
            }
        }, set: { v in
            // The system writes back what it was given: that is no choice, and the next width decides again.
            guard !columnsRaw.isEmpty || v != startColumns else { return }
            columnsRaw = v == .all ? "all" : v == .doubleColumn ? "double" : v == .detailOnly ? "detail" : ""
        })
    }

    /// Opens the deploy question of a listed project; false when the list does not hold it (yet).
    private func openDeploy(_ key: String) -> Bool {
        guard let p = store.projects.first(where: { $0.key == key }) else { return false }
        store.confirmDeployKey = nil
        let hadSheet = anySheet
        select(key)
        if asks.canDeploy(p, store) {
            // Unlocked a moment ago for this: the deploy still asks Face ID itself, and says so (IDEEN-74 ui 1594).
            if Date().timeIntervalSince(unlockedAt) < 15 {
                store.say(L("Unlocked. Deploying asks for \(store.unlockName) once more, on purpose.", "Entsperrt. Deployen fragt noch einmal nach \(store.unlockName), mit Absicht."))
            }
            // A sheet that is closing would swallow the question.
            if hadSheet { Task { try? await Task.sleep(for: .milliseconds(500)); asks.deploy = p } } else { asks.deploy = p }
        }
        // A widget or note asked for a deploy that cannot start: say which project and why, and let the note stay (IDEEN-74 ui 1485, 1486).
        else { store.say(blockedText(p), error: true, project: p.key) }
        return true
    }
    /// Selects the project and asks its rollback question, which still asks for Face ID; or says why it cannot.
    private func openRollback(_ key: String) -> Bool {
        guard let p = store.projects.first(where: { $0.key == key }) else { return false }
        store.rollbackKey = nil
        select(key)
        if let why = asks.rollbackBlocked(p, store) { store.say("\(p.shownName): \(why)", error: true, project: p.key) }
        else { asks.askRollback(p, store) }
        return true
    }
    private func blockedText(_ p: PhoneProject) -> String {
        "\(p.shownName): " + (Roles.refusal(.deploy, Roles.current(), managed: .current, project: p.name, bulk: nil)
                              ?? p.deployBlocked(running: store.running[p.key] != nil, offline: store.offline)
                              ?? L("It cannot be deployed from here.", "Es lässt sich hier nicht deployen."))
    }

    private var guideDue: Bool {
        // Not while another sheet, a question or the log is up: the guide could not appear, and its turn would be lost (IDEEN-74 ui 1487).
        SetupStep.isDue(pending: setupPending, hasAccount: store.booted && store.hasAccount, demo: store.demo,
                        sheetOpen: anySheet || store.locked || store.logKey != nil || asks.deploy != nil || asks.deployAll != nil || asks.rollback != nil)
    }

    var body: some View {
        withLinks
            // Under the list, not over its last row (IDEEN-12 C10). The note and the undo bar stack: neither hides the other (IDEEN-74 ui 1547).
            .safeAreaInset(edge: .bottom) { bottomBar }
            // Only good news feels like success; a neutral note ("Nothing to roll back") feels like nothing (IDEEN-74 ui 1549).
            .sensoryFeedback(trigger: store.messageSerial) { _, _ in
                guard store.message != nil, Haptics.on else { return nil }
                return store.messageIsError ? .error : store.messageIsSuccess ? .success : nil
            }
            // App lock (optional), the cover in the app switcher and the recording cover: nothing of the list shows, nor is read out.
            .privacyCovers(store)
            .background(WindowProbe { w, _ in windowRef.window = w; keyWindow = windowRef.isKey }.allowsHitTesting(false))
            .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { _ in keyWindow = windowRef.isKey }
            .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) { _ in keyWindow = windowRef.isKey }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            if keyWindow, let m = store.message {
                Toast(store: store, text: m, announce: !anySheet, selected: selection, escCloses: store.undoNames == nil && !anySheet)
            }
            if keyWindow, let names = store.undoNames { UndoBar(store: store, names: names) }
        }
        .animation(reduceMotion ? nil : .snappy, value: store.message)
    }

    /// What ⌘D, ⌘O, ⌘Y and the other keyboard commands act on in this window.
    private func keyboardActions() -> DeployActions {
        let recentAction: (() -> Void)? = store.locked || !hasData ? nil : { recent.toggle() }
        let lockAction: (() -> Void)? = PhoneStore.lockOnOpen && !store.demo && !store.locked ? { lockNow() } : nil
        let shortcutsAction: (() -> Void)? = store.locked ? nil : { if anySheet { closeSheets() } else { shortcutsPage = true } }
        let blocked: String? = selected.flatMap { p in asks.canDeploy(p, store) ? nil : blockedText(p) }
        let ready = store.projects.filter { $0.group == .waiting && asks.canDeploy($0, store) }
        let allAction: (() -> Void)? = store.locked || asks.busy || ready.isEmpty ? nil : { asks.deployAll = ready }
        return DeployActions(reload: { Task { await store.reload() } }, settings: openSettingsByKey, deploy: deployAction(),
                             deployAll: allAction, loading: store.loading, deployBlocked: blocked, rollback: rollbackAction(), openDomain: domainAction(),
                             copySHA: copySHAAction(), log: logAction(), recent: recentAction, lock: lockAction, shortcuts: shortcutsAction)
    }

    /// Three columns (groups, list, project) on a wide window; iPhone and narrow windows keep list and project.
    @ViewBuilder private var columnsView: some View {
        if sizeClass == .regular {
            NavigationSplitView(columnVisibility: columns) {
                GroupSidebar(store: store, group: group)
                    .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
            } content: {
                listColumn(group)
            } detail: {
                detailColumn
            }
        } else {
            NavigationSplitView(columnVisibility: columns) {
                listColumn(.constant(.all))
            } detail: {
                detailColumn
            }
        }
    }

    private func listColumn(_ group: Binding<SidebarGroup>) -> some View {
        sidebar(group)
            // Long names ("shop-web-checkout-staging") are not cut on an iPad (IDEEN-74 ui 1489).
            .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 440)
    }

    @ViewBuilder private var detailColumn: some View {
        if let p = selected {
            // A stack of its own: the log and the history push inside the detail column on iPad too.
            NavigationStack { ProjectDetail(store: store, asks: asks, project: p) }.id(p.key)
        } else if loadingFirst {
            // No "Choose a project" while there are no projects yet (IDEEN-74 ui 1493).
            ProgressView(L("Loading projects …", "Projekte werden geladen …"))
        } else if welcome && wide {
            // The welcome page in the wide column, not squeezed into the sidebar (IDEEN-74 ui 1494).
            Welcome(store: store, settings: $settings, connect: $connect)
        } else if store.projects.isEmpty && (store.loadedAt != nil || store.offline) && (store.demo || store.hasAccount) {
            // iPad: why the list is empty, where there is room for it (IDEEN-74 ui 167).
            EmptyState(store: store, settings: $settings)
        } else {
            DetailPlaceholder(store: store) { k in select(k) }
        }
    }

    private var split: some View {
        columnsView
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The sidebar pushes the detail aside instead of lying over it in portrait (IDEEN-74 ui 1488).
        .navigationSplitViewStyle(.balanced)
        // Behind the lock screen ⌘, and ⌘D do nothing: no names, no settings until it is unlocked.
        .focusedSceneValue(\.deployActions, keyboardActions())
        .focusedSceneValue(\.selectedKey, $selection)
    }

    private var withSheets: some View {
        split
        // Once, after the first connection: test, widgets, notifications. Done once the sheet is really up (IDEEN-74 ui 1510).
        .onChange(of: guideDue, initial: true) { _, due in if due { guide = true } }
        .sheet(isPresented: $guide) {
            SetupGuideView(store: store).onAppear { setupPending = false }
                .presentationSizing(.form).sheetExtras(store)
        }
        .deployQuestions(store: store, asks: asks)
        // The tap after Face ID comes at once (Siri's suggestion is given after the deploy is confirmed, in PhoneStore.deploy).
        .onChange(of: roleLocal) { _, _ in asks.dropRefused(store); store.writeSnapshot() }
        // An MDM configuration that arrives while the app is in front: an open question the role no longer allows closes too.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            asks.dropRefused(store); RoleWatch.check(store)
        }
        .onAppear { RoleWatch.check(store) }
        .onChange(of: asks.deploy?.key) { _, k in if k != nil { Haptics.prepare(.deploy) } }
        .onChange(of: asks.rollback?.project.key) { _, k in if k != nil { Haptics.prepare(.rollback) } }
        // "View log" from a note: a sheet already open would swallow it, so it closes first and the log follows.
        .onChange(of: store.logKey) { _, k in
            // Also from Settings (IDEEN-74 ui 1582).
            guard let k, anySheet else { return }
            closeSheets()
            store.logKey = nil
            Task { try? await Task.sleep(for: .milliseconds(600)); store.logKey = k }
        }
        .sheet(isPresented: $settings) {
            SettingsView(store: store).presentationSizing(.page).presentationDragIndicator(.visible).sheetExtras(store, errorsInline: true)
        }
        // Beside the detail on a wide iPad, a sheet elsewhere (IDEEN-74 ui 1514).
        .inspector(isPresented: $recent) {
            RecentDeploysView(store: store).inspectorColumnWidth(min: 320, ideal: 380, max: 480).sheetExtras(store)
        }
        .sheet(isPresented: $insightsPage) { NavigationStack { InsightsView(store: store).doneButton($insightsPage) }.sheetExtras(store) }
        .sheet(isPresented: $historyPage, onDismiss: { unread = NoteInbox.load().unread }) { NavigationStack { NoteInboxView(store: store).doneButton($historyPage) }.sheetExtras(store) }
        .sheet(isPresented: $approvalsPage) { NavigationStack { ApprovalInboxView(store: store) }.sheetExtras(store) }
        .sheet(isPresented: $sessionsPage) {
            NavigationStack { RemoteSessionsView().doneButton($sessionsPage).task { RemoteOutbox.shared.refresh(); RemoteOutbox.shared.watch() } }.sheetExtras(store)
        }
        .sheet(isPresented: $shortcutsPage) {
            NavigationStack { ShortcutsView().doneButton($shortcutsPage) }.presentationSizing(.form).sheetExtras(store)
        }
        // VoiceOver goes back to the button that opened the sheet, not to the top of the page (IDEEN-74 ui 1562).
        .onChange(of: settings) { _, on in if !on { barFocus = .settings } }
        .onChange(of: recent) { _, on in if !on { barFocus = .recent } }
        .onChange(of: insightsPage) { _, on in if !on { barFocus = .more } }
        .onChange(of: historyPage) { _, on in if !on { barFocus = .more } }
        .onChange(of: approvalsPage) { _, on in if !on { barFocus = .more } }
        // Our own sentence first, then the system's question (IDEEN-12 C12).
        .alert(L("Get notified when a deploy is done?", "Benachrichtigen, wenn ein Deploy fertig ist?"), isPresented: $store.askNotes) {
            Button(L("Continue", "Weiter")) { Task { await Notes.askOnce() } }
            // "Not now" is remembered: the question is not asked at every deploy.
            Button(L("Not now", "Nicht jetzt"), role: .cancel) { UserDefaults.standard.set(true, forKey: "notesAskDeclined") }
        } message: {
            Text(L("Deploy Center can tell you when a deploy you started is live or has failed, even when the app is in the background. Next, iOS asks for permission. You can change this later in Settings.",
                   "Deploy Center kann dir sagen, wann ein gestarteter Deploy live ist oder fehlgeschlagen ist, auch wenn die App im Hintergrund ist. Danach fragt iOS um Erlaubnis. Das lässt sich später in den Einstellungen ändern."))
        }
        .sheet(isPresented: $connect) { ConnectMacView(store: store).sheetExtras(store, errorsInline: true) }
    }

    private var withEvents: some View {
        withSheets
        // One handler for coming back: first the lock, then the network, so nothing is read behind the cover before Face ID (IDEEN-74 ui 1519).
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            unread = NoteInbox.load().unread
            store.lockIfAway(); asks.dropRefused(store)
            Task {
                if store.locked { await store.unlock(); return }   // unlocking reads again (below)
                await refreshOnReturn()
            }
        }
        // Sheets and questions lie above the cover: close them when locking (the settings sheet takes its own QR sheet along).
        .onChange(of: store.locked) { _, on in
            if on { closeForLock() } else {
                unlockedAt = Date(); takeIncoming(); Task { await refreshOnReturn() }
                if let link = heldLink { heldLink = nil; openURL(link) }
            }
        }
        .onChange(of: store.wipeSerial) { _, _ in selection = nil; selectionName = ""; groupRaw = "" }
        .onChange(of: selection, initial: true) { _, k in asks.shownKey = k }
        .onChange(of: selected?.shownName) { _, n in if let n { selectionName = n } }
        .onContinueUserActivity(CSSearchableItemActionType) { a in if let k = Spotlight.key(a) { show(key: k) } }
        .onContinueUserActivity(Spotlight.activity) { a in if let k = Spotlight.key(a) { show(key: k) } }
        .onChange(of: store.openKey, initial: true) { _, _ in takeIncoming() }
        // "Roll back …" on a failure note: kept until the app is unlocked and the project listed (takeIncoming).
        .onChange(of: store.rollbackKey, initial: true) { _, _ in takeIncoming() }
        // The key stays until its project is listed: a link that started the app must not get lost before the first load.
        .onChange(of: store.confirmDeployKey, initial: true) { _, _ in takeIncoming() }
        .onChange(of: keyWindow) { _, _ in takeIncoming() }
        .onChange(of: store.openPage, initial: true) { _, _ in takeIncoming() }
        .onChange(of: store.projects) { _, _ in resolvePending(final: false) }
    }

    private var withLinks: some View {
        withEvents
        .modifier(WallModeKeeper(locked: store.locked))
        // A link to a project the first full list does not hold is dropped: a later list must not open it by surprise.
        .onChange(of: store.loadedAt) { _, t in
            guard t != nil else { return }
            resolvePending(final: true)
            // Hidden, renamed or its account removed: say so instead of a silent "No project selected" (IDEEN-74 ui 1501).
            if let s = selection, !store.projects.isEmpty, !store.projects.contains(where: { $0.key == s }) {
                selection = nil
                if !selectionName.isEmpty {
                    store.say(L("\(selectionName) is no longer in the list.", "\(selectionName) ist nicht mehr in der Liste."))
                    selectionName = ""
                }
            }
        }
        // deploycenter://select?project=<name>&platform=<Vercel|Render>, from the widget. It only shows the project.
        .onOpenURL { url in
            // deploycenter://setup?…: shows what it sets and asks; never a key, never without a tap (IDEEN-74 E395).
            if url.scheme == "deploycenter", url.host?.lowercased() == "setup" {
                // Opened again after unlocking, not dropped.
                guard !store.locked else { heldLink = url; return }
                switch SetupLink.parse(url.absoluteString) {
                case .success(let f):
                    let no = SetupLink.refusals(f, managed: .current)
                    if no.isEmpty { setupOffer = f } else { store.say(no.joined(separator: " "), error: true) }
                case .failure: store.say(L("This setup link is not valid. Ask for a new one.", "Dieser Einrichtungs-Link ist ungültig. Bitte um einen neuen."), error: true)
                }
                return
            }
            guard let link = AppLink.parse(url) else { return }
            // Pages do not open over the lock (IDEEN-74 ui 1530): their link waits for the unlock.
            if store.locked {
                switch link {
                case .settings, .insights, .history, .recent: heldLink = url; return
                default: break
                }
            }
            // deploycenter://settings and deploycenter://reload: harmless. deploycenter://deploy?key=…: only opens the question; a tap and Face ID still start it (IDEEN-12 C34).
            switch link {
            case .settings(let part):
                // Not over the lock (IDEEN-74 ui 1530); a part scrolls there (IDEEN-74 ui 1531).
                if !store.locked { store.settingsSection = part; settings = true }
            case .insights: if !store.locked { insightsPage = true }
            case .history: if !store.locked { historyPage = true }
            case .recent: if !store.locked && hasData { recent = true }
            // Kept until the app is unlocked (takeIncoming).
            case .approvals: store.openPage = AppPage.approvals
            case .reload:
                if phase == .active { store.say(L("Reloading …", "Wird neu geladen …")) }
                Task { await store.reload() }
            // Showing them again is in Settings, behind Face ID.
            case .hideNames:
                UserDefaults.standard.set(true, forKey: NameMaskSwitch.key)
                NameMaskSwitch.changed(true, store: store)
            case .deploy(let key):
                // Selected only once it is found: an unknown key would open an empty page.
                if let key { store.confirmDeployKey = key }
                else { store.say(L("The link names no project.", "Im Link fehlt das Projekt."), error: true) }
            case .search(let q): store.searchRequest = q
            // The key is exact; name and platform are the fallback for links from an older widget or the Mac.
            case .show(let key): show(key: key)
            case .log(let key): linkedLog = key; takeIncoming()
            case .showName(let name, let platform): open(name: name, platform: platform)
            case .home: break
            // A broken shortcut or automation shows up (IDEEN-74 ui 1529).
            case .unsupported: store.say(L("This link is not supported.", "Dieser Link wird nicht unterstützt."), error: true)
            }
        }
        .alert(L("Set up from a link?", "Über einen Link einrichten?"), isPresented: Binding(get: { setupOffer != nil }, set: { if !$0 { setupOffer = nil } })) {
            let current = store.ownToken(.vercelTeam)
            let replaces = current != nil && setupOffer?.vercelTeam != nil && setupOffer?.vercelTeam != current
            Button(replaces ? L("Replace", "Ersetzen") : L("Use", "Übernehmen")) {
                if let t = setupOffer?.vercelTeam { _ = store.setOwnToken(.vercelTeam, t) }
                setupOffer = nil
                store.settingsSection = nil; settings = true    // the keys are still each person's own
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) { setupOffer = nil }
        } message: {
            Text((setupOffer.map { SetupLink.summary($0, current: store.ownToken(.vercelTeam)) } ?? []).joined(separator: "\n") + "\n\n"
                 + L("The link holds no key: add your own keys next.", "Der Link enthält keinen Schlüssel: Trag als Nächstes deine eigenen ein."))
        }
        // A deploycenter:// link or a domain dragged in from Safari or Notes selects its project (IDEEN-74 ui 1490).
        .onDrop(of: [.url, .plainText], isTargeted: nil) { providers in
            for p in providers {
                if p.canLoadObject(ofClass: URL.self) {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in dropped(url.absoluteString) } } }
                    return true
                }
                if p.canLoadObject(ofClass: String.self) {
                    _ = p.loadObject(ofClass: String.self) { text, _ in if let text { Task { @MainActor in dropped(text) } } }
                    return true
                }
            }
            return false
        }
        .task {
            // "Show tips again" in Settings: TipKit forgets what was shown only before it starts (IDEEN-74 ui 1171).
            if UserDefaults.standard.bool(forKey: SettingsView.resetTipsKey) {
                UserDefaults.standard.removeObject(forKey: SettingsView.resetTipsKey)
                try? Tips.resetDatastore()
            }
            // TipKit's tips one a day, not all at the first start (IDEEN-74 ui 1559).
            try? Tips.configure([.displayFrequency(.daily)])
            // The swipe tip waits for the second launch (GuideCards).
            await SwipeTip.opened.donate()
            Background.schedule()
            // The kept list is there at once: the wide detail is filled now, not after the network (IDEEN-74 ui 1536).
            pickFirst()
            await store.reload()
            Task { await store.resumeFollowed() }
            #if DEBUG
            // For screenshots: -open <name> selects a project, -settings shows the settings.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-open"), i + 1 < args.count {
                selection = store.projects.first { $0.name == args[i + 1] }?.key
            }
            #endif
            // After the read the list makes the first pick itself (ProjectList, ui 131).
            #if DEBUG
            if args.contains("-settings") { try? await Task.sleep(for: .seconds(1)); settings = true }
            if args.contains("-insights") { try? await Task.sleep(for: .seconds(1)); insightsPage = true }
            if args.contains("-approvals") { try? await Task.sleep(for: .seconds(1)); approvalsPage = true }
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
        // Split View pulled from narrow to wide: fill the detail then too (IDEEN-74 ui 1567).
        .onChange(of: sizeClass) { _, _ in pickFirst() }
    }

    private func sidebar(_ group: Binding<SidebarGroup>) -> some View {
        Group {
            if loadingFirst { FirstLoad(store: store) }
            else if welcome {
                if wide {
                    ContentUnavailableView(L("No account yet", "Noch kein Konto"), systemImage: "person.crop.circle.badge.plus",
                                           description: Text(L("Connect one on the right.", "Verbinde eins rechts.")))
                } else { Welcome(store: store, settings: $settings, connect: $connect) }
            }
            else {
                Steady($selection) { selection in
                    Steady(group) { group in ProjectList(store: store, asks: asks, selection: selection, settings: $settings, group: group) }
                }
            }
        }
        // Beside the groups on an iPad there is no room for more, and the menu bar names the app.
        .navigationTitle(wide ? L("Projects", "Projekte") : "Deploy Center")
        // At the largest text sizes the large title is cut ("Deploy Cent…"): the small one fits in the bar.
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
        .overlay(alignment: .top) {
            if updating {
                Label(L("Updating …", "Wird aktualisiert …"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 4)
                    .transition(.opacity)
            }
        }
        // Three buttons here and one in the list, no more: with eight, an iPhone folded all of them into one menu without names
        // and left out the plain buttons, Settings among them.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { recent.toggle() } label: { Label(L("Recent deploys", "Letzte Deploys"), systemImage: "clock.arrow.circlepath") }
                    .accessibilityInputLabels([L("Recent deploys", "Letzte Deploys"), L("Timeline", "Zeitleiste")])
                    // A pointer on an iPad shows what it is (IDEEN-74 ui 1496); nothing to show before an account (IDEEN-74 ui 1497).
                    .help(L("Recent deploys", "Letzte Deploys"))
                    .disabled(!hasData)
                    .accessibilityFocused($barFocus, equals: .recent)
            }
            if hasData && !store.locked {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { historyPage = true } label: {
                            Label(unread > 0 ? L("Notification history (\(unread) unread)", "Mitteilungsverlauf (\(unread) ungelesen)")
                                             : L("Notification history", "Mitteilungsverlauf"), systemImage: unread > 0 ? "bell.badge" : "bell")
                        }
                        Button { insightsPage = true } label: { Label(L("Insights", "Einblicke"), systemImage: "chart.bar") }
                        Button { approvalsPage = true } label: { Label(L("Approvals waiting for you", "Freigaben, die auf dich warten"), systemImage: "checkmark.seal") }
                    } label: {
                        Label(L("More", "Mehr"), systemImage: "ellipsis").overlay(alignment: .topTrailing) { if unread > 0 { dot(.accentColor) } }
                    }
                    .accessibilityLabel(unread > 0 ? L("More, \(unread) unread notifications", "Mehr, \(unread) ungelesene Mitteilungen") : L("More", "Mehr"))
                    .accessibilityFocused($barFocus, equals: .more)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { settings = true } label: {
                    Label(L("Settings", "Einstellungen"), systemImage: "gearshape").overlay(alignment: .topTrailing) { if keysNeedLook { dot(.red) } }
                }
                .accessibilityLabel(keysNeedLook ? L("Settings, a key needs a look", "Einstellungen, ein Schlüssel braucht einen Blick") : L("Settings", "Einstellungen"))
                .accessibilityInputLabels([L("Settings", "Einstellungen"), L("Preferences", "Optionen")])
                .help(L("Settings", "Einstellungen"))
                .accessibilityFocused($barFocus, equals: .settings)
                // Hand the phone over for a moment without closing the app (IDEEN-74 ui 1566).
                .contextMenu {
                    if PhoneStore.lockOnOpen && !store.demo { Button(L("Lock now", "Jetzt sperren"), systemImage: "lock") { lockNow() } }
                }
            }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 8, height: 8).offset(x: 3, y: -3).accessibilityHidden(true)
    }

    // MARK: Actions of the window

    private func deployAction() -> (() -> Void)? {
        // No second question over an open one.
        guard !store.locked, !asks.busy, let p = selected else { return nil }
        // ⌘D on a project that cannot start says why instead of doing nothing (IDEEN-74 ui 1509).
        return { if asks.canDeploy(p, store) { asks.deploy = p } else { store.say(blockedText(p), error: true, project: p.key) } }
    }
    private func rollbackAction() -> (() -> Void)? {
        guard !store.locked, !asks.busy, let p = selected, asks.canRollBack(p, store) else { return nil }
        return { asks.askRollback(p, store) }
    }
    private func logAction() -> (() -> Void)? {
        guard !store.locked, let p = selected, p.latestId != nil || p.liveId != nil else { return nil }
        return { store.logKey = p.key }
    }
    private func copySHAAction() -> (() -> Void)? {
        guard !store.locked, let sha = selected?.liveSha else { return nil }
        return { Clip.copy(sha) }
    }
    private func domainAction() -> (() -> Void)? {
        guard !store.locked, let d = selected?.shownDomain, let url = DetailStatus.domainURL(d) else { return nil }
        return { openURL(url) }
    }
    /// ⌘, while another sheet is open: that one goes first (IDEEN-74 ui 1565).
    private func openSettingsByKey() {
        guard !store.locked else { return }
        guard anySheet && !settings else { settings = true; return }
        closeSheets()
        Task { try? await Task.sleep(for: .milliseconds(500)); settings = true }
    }
    /// "Lock now": the cover waits for a tap, it does not ask Face ID at once (the phone is being handed over).
    private func lockNow() { store.askOnLock = false; store.locked = true }

    /// A page a note or a quick action asked for (IDEEN-74 ui 1583, 1584, 1593).
    private func openPage(_ page: String) {
        let had = anySheet
        closeSheets()
        Task {
            if had { try? await Task.sleep(for: .milliseconds(500)) }
            switch page {
            case AppPage.keys: store.settingsSection = SettingsPart.keys; settings = true
            case AppPage.insights: insightsPage = true
            case AppPage.recent: if hasData { recent = true }
            case AppPage.approvals: if hasData { approvalsPage = true }
            case AppPage.sessions: sessionsPage = true
            default: historyPage = true
            }
        }
    }

    private func closeSheets() {
        settings = false; connect = false; recent = false; guide = false; insightsPage = false; historyPage = false; approvalsPage = false; sessionsPage = false; shortcutsPage = false
    }
    /// The lock takes everything with names away: sheets, questions and the log (IDEEN-74 ui 1555).
    private func closeForLock() {
        closeSheets()
        asks.deploy = nil; asks.deployAll = nil; asks.rollback = nil
        store.logKey = nil
        // The detail's own stack (a pushed log or history) stays on purpose: after Face ID the person is where they were.
        // The cover hides it meanwhile, and VoiceOver does not reach it (IDEEN-74 ui 1556).
    }

    /// Back in front: read the Mac's keys again, and the list when it is old, after a dead spot, or when a host failed.
    private func refreshOnReturn() async {
        // A profile that arrived while the demo runs ends it.
        if store.demo, ManagedConfig.current.refusal(.demoMode) != nil { store.demo = false }
        guard !store.demo, !store.loading else { return }
        store.forgetKeptTokens()    // the keychain may have changed while the app was away
        let had = store.linked
        await store.refreshLink()
        // Never more often than the company allows (MDM minRefreshMinutes: the team's API limit, IDEEN-74 I701).
        let every = NetGuard.refreshInterval(own: 5 * 60, managedMinimumMinutes: ManagedConfig.current.minRefreshMinutes)
        let old = store.loadedAt.map { Date().timeIntervalSince($0) > every } ?? true
        // After a dead spot: at once, however young the list (IDEEN-74 ui 1560).
        guard store.linked != had || old || store.offline || !store.stale.isEmpty else { return }
        // The numbers are about to jump: say so (IDEEN-74 ui 1518).
        updating = old
        await store.reload()
        updating = false
    }

    /// Wide iPad windows show a project at once: something that failed or waits, else a pinned one, else the first
    /// (IDEEN-74 ui 1536–1538). Not on an iPhone in landscape: turning it back would leave the person in the detail.
    private func pickFirst() {
        guard UIDevice.current.userInterfaceIdiom == .pad, wide, selected == nil, pendingOpen == nil,
              store.openKey == nil, store.confirmDeployKey == nil, store.rollbackKey == nil else { return }
        if let p = FirstShown.pick(store.projects, pins: Pins.all()) { selection = p.key }
    }

    /// What a note, a quick action, a toast or another window asked for: only the window in front takes it,
    /// and a deploy question only once the app is unlocked (IDEEN-74 ui 1521, 1523, 1569, 1570).
    private func takeIncoming() {
        guard keyWindow else { return }
        if let k = store.openKey { store.openKey = nil; show(key: k) }
        if !store.locked, let page = store.openPage { store.openPage = nil; openPage(page) }
        guard !store.locked else { return }
        if let k = linkedLog { linkedLog = nil; store.logKey = k }
        openQuestion(\.rollbackKey, open: openRollback)
        openQuestion(\.confirmDeployKey, open: openDeploy)
    }

    /// A deploy or rollback question from a link, widget, shortcut, note or another device. The list can be hours old (a cold start), and a
    /// deploy pins the commit it shows: a list older than half a minute is read first. The key stays until it is answered.
    private func openQuestion(_ path: ReferenceWritableKeyPath<PhoneStore, String?>, open: @escaping @MainActor (String) -> Bool) {
        guard let k = store[keyPath: path], lookingFor != k else { return }
        if let t = store.loadedAt, Date().timeIntervalSince(t) < 30, open(k) { return }
        lookingFor = k
        // Not a seemingly ignored tap while the list is read (IDEEN-74 ui 1524).
        store.say(L("Reading the newest state …", "Lese den neuesten Stand …"))
        Task {
            defer { lookingFor = nil }
            await store.reload()
            // Locked meanwhile: the key stays for after Face ID.
            guard !store.locked, store[keyPath: path] == k, !open(k) else { return }
            store[keyPath: path] = nil
            store.say(L("Project not found. Nothing was started. It may be hidden or belong to another account.", "Projekt nicht gefunden. Es wurde nichts gestartet. Es ist vielleicht ausgeblendet oder gehört zu einem anderen Konto."), error: true)
        }
    }

    /// A project from a link, Spotlight, a note or a toast: selected once the list holds it (IDEEN-74 ui 1520, 1521).
    private func show(key: String) {
        if store.projects.contains(where: { $0.key == key }) { select(key) } else { pendingOpen = ["key:" + key]; pendingAt = Date() }
    }
    /// Selects a project in front of everything: an open sheet would hide the jump (IDEEN-74 ui 1522, 1601).
    private func select(_ key: String) {
        closeSheets()
        selection = key; pendingOpen = nil
        // Selected, but hidden in the list until later: say so (IDEEN-74 ui 1563).
        if Snooze.active()[key] != nil, let p = store.projects.first(where: { $0.key == key }) {
            store.say(L("\(p.shownName) is hidden in the list until later.", "\(p.shownName) ist in der Liste bis später ausgeblendet."))
        }
    }

    /// A link that waited for the list: opened once the list holds it; dropped with a note after DeepLink.patience,
    /// or with `final` when a full list does not hold it (IDEEN-74 ui 1526–1528).
    private func resolvePending(final: Bool) {
        guard let w = pendingOpen, let first = w.first else { return }
        // A link from an hour ago must not open a project that appears now.
        if Date().timeIntervalSince(pendingAt) > DeepLink.patience { pendingOpen = nil; linkNotFound(); return }
        if first.hasPrefix("key:") {
            let k = String(first.dropFirst(4))
            if store.projects.contains(where: { $0.key == k }) { select(k) }
        } else { open(name: first, platform: w.count > 1 ? w[1] : nil) }
        if final && pendingOpen != nil { pendingOpen = nil; linkNotFound() }
    }
    private func linkNotFound() {
        store.say(L("The project from the link was not found.", "Das Projekt aus dem Link wurde nicht gefunden."), error: true)
    }

    private func open(name: String, platform: String?) {
        // "vercel:web" (the Mac, Alfred and Raycast write it so) or a name with a platform parameter; any case.
        let t = DeepLink.target(project: name, platform: platform)
        let fits = store.projects.filter { DeepLink.sameName($0.name, t.name) && DeepLink.samePlatform($0.provider.rawValue, t.platform) }
        if fits.count > 1 {
            // Two teams, one name: no guess; the search shows both (IDEEN-74 ui 1558).
            pendingOpen = nil
            store.searchRequest = t.name
            store.say(L("Several projects are named \(t.name).", "Mehrere Projekte heißen \(t.name)."))
        } else if let p = fits.first {
            select(p.key)
        } else if pendingOpen == nil || pendingOpen?.first != t.name {
            pendingOpen = [t.name] + (t.platform.map { [$0] } ?? []); pendingAt = Date()
        }
    }

    /// Something dropped on the window: a deploycenter:// link shows its project; a domain or a name finds one. Nothing starts.
    private func dropped(_ text: String) {
        if let url = URL(string: text), url.scheme == "deploycenter", let link = AppLink.parse(url) {
            switch link {
            case .show(let key): show(key: key)
            case .showName(let name, let platform): open(name: name, platform: platform)
            default: break
            }
            return
        }
        if let p = AppLink.dropped(text, in: store.projects) { select(p.key) }
        else { store.say(L("No project fits what was dropped.", "Kein Projekt passt zu dem, was abgelegt wurde.")) }
    }
}
