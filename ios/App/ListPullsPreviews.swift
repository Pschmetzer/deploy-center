// A project's open pull requests and its previews: lists read when opened (IDEEN-74 ui 262–307).

import CoreImage.CIFilterBuiltins
import SafariServices
import SwiftUI

/// The last answer of each list, per project, for this run of the app: shown at once when the list opens again,
/// then read anew in the background.
private var loadedCache: [String: (at: Date, items: Any)] = [:]

/// A list that is read when opened: spinner, rows, "nothing", or why not; offline it waits for the connection.
private struct LoadedList<Item: Identifiable, Row: View>: View {
    let title: String
    let empty: String
    let emptySymbol: String
    let cacheKey: String
    var offline = false
    /// A line above the rows, once there are any.
    var header: String? = nil
    /// Whether an item fits the typed text; nil: no search field.
    var matches: ((Item, String) -> Bool)? = nil
    var arrange: ([Item]) -> [Item] = { $0 }
    /// More than this many: the rest behind "Show all".
    var limit: Int? = nil
    /// The address Return opens on an iPad keyboard.
    var link: (Item) -> URL? = { _ in nil }
    let load: () async throws -> [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var items: [Item]?
    @State private var problem: String?
    @State private var loading = false
    @State private var readAt: Date?
    @State private var query = ""
    @State private var showAll = false
    @State private var selection: Item.ID?
    @Environment(\.openURL) private var openURL

    var body: some View {
        let arranged = items.map(arrange)
        let found = arranged.map { (list: [Item]) -> [Item] in
            guard let matches, !query.isEmpty else { return list }
            return list.filter { matches($0, query) }
        }
        let shown = found.map { (list: [Item]) -> [Item] in showAll || limit == nil ? list : Array(list.prefix(limit ?? list.count)) }
        List(selection: $selection) {
            if offline {
                Label(L("Offline. Loads when you are back online.", "Offline. Lädt, sobald du wieder online bist."), systemImage: "wifi.slash")
                    .foregroundStyle(.secondary)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.errorText)
                if items != nil {
                    Text(L("Showing the last result.", "Zeige das letzte Ergebnis.")).font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    Task { await read() }
                } label: {
                    HStack { Text(L("Try again", "Erneut versuchen")); if loading { Spacer(); ProgressView() } }
                }
                .disabled(loading || offline)
            }
            if let shown {
                Section {
                    ForEach(shown) { row($0) }
                    if let found, found.count > shown.count {
                        Button(L("Show all \(found.count)", "Alle \(found.count) zeigen")) { showAll = true }
                    }
                } header: {
                    if let header, !shown.isEmpty { Text(header) }
                } footer: {
                    if let readAt { Text(L("Updated \(relative(readAt))", "Stand \(relative(readAt))")) }
                }
            } else if problem == nil && !offline {
                HStack { Spacer(); ProgressView(L("Loading …", "Lädt …")); Spacer() }
            }
        }
        .overlay {
            if let found, found.isEmpty, problem == nil {
                if query.isEmpty {
                    ContentUnavailableView { Image(systemName: emptySymbol) } description: { Text(empty) }
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .modifier(SearchWhenLong(on: matches != nil && (items?.count ?? 0) >= 10, query: $query))
        .navigationTitle(items.map { "\(title) (\($0.count))" } ?? title)
        .onKeyPress(.return) {
            guard let id = selection, let item = items?.first(where: { $0.id == id }), let u = link(item) else { return .ignored }
            openURL(u)
            return .handled
        }
        .task {
            if items == nil, let c = loadedCache[cacheKey], let list = c.items as? [Item] { items = list; readAt = c.at }
            await read()
        }
        .refreshable { await read() }
        .onChange(of: offline) { _, now in if !now { Task { await read() } } }
    }

    private func read() async {
        guard !offline, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let list = try await load()
            items = list; problem = nil; readAt = Date()
            loadedCache[cacheKey] = (at: Date(), items: list as Any)
            AccessibilityNotification.Announcement(list.isEmpty ? empty : L("\(list.count) loaded", "\(list.count) geladen")).post()
        } catch {
            // Leaving the list or pulling again cancels the read: no error for that.
            if !isCancellation(error) { problem = explain(error) }
        }
    }
}

/// A search field once a list is long enough to need one.
private struct SearchWhenLong: ViewModifier {
    let on: Bool
    @Binding var query: String
    func body(content: Content) -> some View {
        if on { content.searchable(text: $query) } else { content }
    }
}

/// An address to open inside the app (Safari view): back to the list with one swipe.
struct InAppLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct PullListView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @AppStorage("pullsHideBots") private var hideBots = false
    @AppStorage("pullsOrder") private var order = PullOrder.newest
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var safari: InAppLink?

    var body: some View {
        // iPad: the detail column does not say which project; the title does.
        let name = sizeClass == .regular ? " · " + project.shownName : ""
        LoadedList(title: L("Pull requests", "Pull Requests") + name,
                   empty: L("No open pull requests. Merged changes show in the list under “Waiting”.", "Keine offenen Pull Requests. Gemergte Änderungen stehen in der Liste unter „Wartet“."),
                   emptySymbol: "arrow.triangle.pull", cacheKey: "pulls/" + project.key, offline: store.offline,
                   header: L("Open PRs are not part of the next deploy.", "Offene PRs gehen beim nächsten Deploy nicht mit."),
                   matches: { (pr: OpenPull, q: String) in pr.title.localizedCaseInsensitiveContains(q) || "#\(pr.number)".contains(q) },
                   arrange: { (list: [OpenPull]) in PullOrder.arranged(list, order, hideBots: hideBots) },
                   link: { (pr: OpenPull) in pr.url },
                   load: { try await store.openPulls(project) }) { pr in
            pullRow(pr)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker(L("Sort", "Sortierung"), selection: $order) {
                        ForEach(PullOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle(L("Hide bots", "Bots ausblenden"), isOn: $hideBots)
                } label: { Image(systemName: hideBots || order != .newest ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
                .accessibilityLabel(L("Sort and filter", "Sortieren und filtern"))
            }
        }
        .sheet(item: $safari) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    private func pullRow(_ pr: OpenPull) -> some View {
        // With "Hide names" the title may carry the project's name, and authors are people: both held back.
        let title = NameMask.on ? PullOrder.masked(pr.title, name: project.name, alias: project.shownName) : pr.title
        var meta = "#\(pr.number)"
        if !NameMask.on { meta += " · " + PrivacyMode.shownAuthor(pr.author) }
        if let at = pr.createdAt { meta += " · " + L("opened \(relative(at))", "\(relative(at)) eröffnet") }
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if pr.draft {
                    Text(L("Draft", "Entwurf")).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.2), in: Capsule())
                }
                Text(title).font(.callout).foregroundStyle(pr.draft ? Color.secondary : Color.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
            }
            HStack(spacing: 6) {
                Text(meta)
                checks(pr.checks)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        return Group {
            if let u = pr.url {
                // The whole row opens the pull request on GitHub.
                Link(destination: u) { content }.buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let u = pr.url, !NameMask.on {
                Button { Clip.copy(u) } label: { Label(L("Copy link", "Link kopieren"), systemImage: "link") }
                ShareLink(item: u) { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }.managedShare()
                Button { safari = InAppLink(url: u) } label: { Label(L("Open in the app", "In der App öffnen"), systemImage: "safari") }
            }
            Button { Clip.copy("#\(pr.number)") } label: { Label(L("Copy number", "Nummer kopieren"), systemImage: "number") }
        }
    }

    @ViewBuilder private func checks(_ c: OpenPull.Checks?) -> some View {
        switch c {
        case .passed?: Label(L("checks passed", "Checks bestanden"), systemImage: "checkmark.circle").foregroundStyle(Color.successText)
        case .running?: Label(L("checks running", "Checks laufen"), systemImage: "clock").foregroundStyle(Color.activeText)
        case .failed?: Label(L("checks failed", "Checks fehlgeschlagen"), systemImage: "xmark.octagon").foregroundStyle(Color.errorText)
        case nil: Text(L("no checks", "keine Checks")).foregroundStyle(.tertiary)
        }
    }
}

struct PreviewListView: View {
    @ObservedObject var store: PhoneStore
    let project: PhoneProject
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var qr: PreviewDeploy?
    @State private var safari: InAppLink?
    /// The preview "Promote to production" was chosen for; the question opens, nothing has started.
    @State private var promoting: PreviewDeploy?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let name = sizeClass == .regular ? " · " + project.shownName : ""
        LoadedList(title: L("Previews", "Vorschauen") + name,
                   empty: L("No previews. Pushes to branches other than the production branch create them.", "Keine Vorschauen. Pushes auf andere Branches als den Produktions-Branch erzeugen sie."),
                   emptySymbol: "eye", cacheKey: "previews/" + project.key, offline: store.offline,
                   matches: { (d: PreviewDeploy, q: String) in [d.branch, d.title ?? "", d.environment ?? ""].contains { $0.localizedCaseInsensitiveContains(q) } },
                   // One per branch already (the newest); with many branches the older ones wait behind "Show all".
                   limit: 20,
                   link: { (d: PreviewDeploy) in d.url },
                   load: { try await store.previews(project) }) { d in
            previewRow(d)
        }
        .sheet(item: $qr) { QRSheet(url: $0.url) }
        .sheet(item: $safari) { SafariView(url: $0.url).ignoresSafeArea() }
        .confirmationDialog(L("Promote to production?", "In Produktion bringen?"), isPresented: Binding(get: { promoting != nil }, set: { if !$0 { promoting = nil } }),
                            titleVisibility: .visible, presenting: promoting) { d in
            Button(L("Promote", "Promoten")) {
                Task { await store.promote(project, preview: d.id) }
                dismiss()
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { d in
            let what = [d.branch.isEmpty ? nil : d.branch, d.sha].compactMap { $0 }.joined(separator: " · ")
            Text(L("\(project.shownName): \(what)\nVercel builds this preview again with the production environment. Asks for Face ID.",
                   "\(project.shownName): \(what)\nVercel baut diese Vorschau mit der Produktions-Umgebung neu. Fragt nach Face ID."))
        }
    }

    private func previewRow(_ d: PreviewDeploy) -> some View {
        // Without a title the branch is the title; the line below then has the commit and the time only.
        let sub = [d.title == nil ? nil : d.branch, d.sha, d.at.map { relative($0) }].compactMap { $0 }.joined(separator: " · ")
        let environment = d.environment.map { TeamDaily.environmentLine($0, shown: NameMask.on ? PullOrder.masked($0, name: project.name, alias: project.shownName) : $0) }
        let state = d.broken ? L("failed", "fehlgeschlagen") : d.ready ? L("ready", "bereit") : L("building", "baut")
        // In the app's own browser view (no cookies of the app); the context menu still has the address for Safari.
        return Button {
            if ["http", "https"].contains(d.url.scheme?.lowercased() ?? "") { safari = InAppLink(url: d.url) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: d.broken ? "xmark.octagon" : d.ready ? "checkmark.circle" : "clock")
                    .foregroundStyle(d.broken ? Color.errorText : d.ready ? Color.successText : Color.activeText)
                    .accessibilityLabel(state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title ?? d.branch).font(.callout).lineLimit(d.title == nil ? 1 : 3).truncationMode(d.title == nil ? .middle : .tail)
                    if let environment { Label(environment, systemImage: "square.stack.3d.up").font(.caption.weight(.semibold)).foregroundStyle(Color.activeText) }
                    if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(L("Opens the preview", "Öffnet die Vorschau"))
        .contextMenu {
            // A custom environment (staging) has rules of its own: it is promoted in the dashboard.
            if d.ready && d.environment == nil && project.provider == .vercel {
                Button { promoting = d } label: { Label(L("Promote to production …", "In Produktion bringen …"), systemImage: "arrow.up.circle") }
            }
            // The address carries the project's name: not handed on (and not previewed) while "Hide names" is on.
            if !NameMask.on {
                Button { Clip.copy(d.url) } label: { Label(L("Copy link", "Link kopieren"), systemImage: "link") }
                ShareLink(item: d.url) { Label(L("Share the link", "Link teilen"), systemImage: "square.and.arrow.up") }.managedShare()
                Button { qr = d } label: { Label(L("Show QR code", "QR-Code zeigen"), systemImage: "qrcode") }
                Button { safari = InAppLink(url: d.url) } label: { Label(L("Open in the app", "In der App öffnen"), systemImage: "safari") }
            }
        }
    }
}

/// The preview's address as a QR code, to open it on a tablet or a computer without typing.
private struct QRSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image = Self.code(url.absoluteString) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 280)
                        .accessibilityLabel(L("QR code of the preview", "QR-Code der Vorschau"))
                }
                Text(L("Scan it with another device to open the preview.", "Mit einem anderen Gerät scannen, um die Vorschau zu öffnen."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
            .navigationTitle(L("QR code", "QR-Code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction) } }
        }
        .presentationDetents([.medium, .large])
    }

    private static func code(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let out = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
