// Deploy Center for iPhone — Small parts of the build log screen: the commit row and the "possible cause" card.

import SafariServices
import SwiftUI

/// A commit: the short SHA, a tap copies the whole one; the menu copies, shares or opens it on GitHub.
struct ShaRow: View {
    let label: String
    let sha: String
    /// `owner/name` on GitHub: then "Open on GitHub" is offered.
    var repo: String? = nil
    /// When the commit was made or deployed: "· 2 h ago" after the SHA.
    var at: Date? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    private var short: String { String(sha.prefix(7)) }
    private var commitURL: URL? { DetailCommits.commitURL(repo: repo, sha: sha) }

    private func copy(_ text: String) {
        Clip.copy(text, log: true)
        Haptics.success()
        AccessibilityNotification.Announcement(L("Copied", "Kopiert")).post()
        copied = true
    }

    var body: some View {
        Group {
            // Side by side while it fits; at accessibility sizes the SHA goes under the label.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) { Text(label); value }
            } else {
                LabeledContent(label) { value }
            }
        }
        .contentShape(Rectangle())
        // One way that always gives the same: a tap copies the whole SHA (no text selection of the seven shown).
        .onTapGesture { copy(sha) }
        .help(sha)
        .contextMenu {
            Button { copy(sha) } label: { Label(L("Copy full SHA", "Ganze SHA kopieren"), systemImage: "doc.on.doc") }
            Button { copy(short) } label: { Label(L("Copy short SHA", "Kurze SHA kopieren"), systemImage: "number") }
            ShareLink(item: sha) { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }.managedShare()
            if let u = commitURL {
                Button { openURL(u) } label: { Label(L("Open on GitHub", "Auf GitHub öffnen"), systemImage: "arrow.up.right.square") }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(LogLines.spelled(short) + (at.map { ", " + relative($0) } ?? ""))
        // The tap's own action, said as a button.
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { copy(sha) }
        .accessibilityAction(named: L("Copy", "Kopieren")) { copy(sha) }
        .accessibilityAction(named: L("Open on GitHub", "Auf GitHub öffnen")) { if let u = commitURL { openURL(u) } }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private var value: some View {
        HStack(spacing: 4) {
            Text(short).font(.callout.monospaced())
            if let at { Text("· " + relative(at)).font(.callout).foregroundStyle(.secondary) }
            if copied { Image(systemName: "checkmark").foregroundStyle(Color.successText).accessibilityHidden(true) }
        }
    }
}

/// "Possible cause" above a failed build's log; a documented one opens the troubleshooting guide in the app, a
/// variable error leads to the variable names.
/// The same help under every error message the app shows: the guide's section, when the message has one.
struct ErrorHelpLink: View {
    let message: String
    var body: some View {
        if let h = FailureHint.forMessage(message), let u = FailureHint.url(for: h, german: appIsGerman) {
            Link(L("Open the troubleshooting guide", "Fehlerhilfe öffnen"), destination: u).font(.footnote)
        }
    }
}

struct HintCard: View {
    let hint: FailureHint.Hint
    var store: PhoneStore? = nil
    var project: PhoneProject? = nil
    /// Hides the card for this log.
    var onClose: (() -> Void)? = nil
    @State private var guide: URL?
    @State private var rated = false
    /// Counted on this phone only, nothing is sent: which hints help (IDEEN-74 850).
    @AppStorage("hintFeedback") private var feedback = ""

    private var text: String { hint.text(german: appIsGerman) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(L("Possible cause", "Mögliche Ursache"))
                    } icon: {
                        Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                    }
                    .font(.subheadline.bold())
                    .accessibilityAddTraits(.isHeader)
                    Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(L("Hide the hint", "Hinweis ausblenden"))
                }
            }
            actions
            Text(L("Guessed from the log", "Aus dem Log abgeleitet")).font(.caption).foregroundStyle(.secondary)
            feedbackRow
        }
        .padding()
        .frame(maxWidth: 600, alignment: .leading)
        .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.yellow.opacity(0.5)))
        .frame(maxWidth: .infinity)
        .padding([.horizontal, .top])
        .contextMenu {
            Button { Clip.copy(text, log: true) } label: { Label(L("Copy hint", "Hinweis kopieren"), systemImage: "doc.on.doc") }
        }
        .sheet(item: Binding(get: { guide.map { GuideLink(url: $0) } }, set: { guide = $0?.url })) { HintSafari(url: $0.url).ignoresSafeArea() }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 8) {
            if let u = FailureHint.url(for: hint, german: appIsGerman) {
                Button { guide = u } label: {
                    Label(L("Open the troubleshooting guide", "Fehlerhilfe öffnen"), systemImage: "book").frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
            if hint.action == .envNames, let store, let project {
                NavigationLink { EnvNamesView(store: store, project: project) } label: {
                    Label(L("Show environment variables", "Umgebungsvariablen zeigen"), systemImage: "list.bullet.rectangle").frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
            } else if hint.action == .dashboard, let u = project?.dashboardURL {
                Link(destination: u) {
                    Label(L("Open in dashboard", "Im Dashboard öffnen"), systemImage: "safari").frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
        }
        .font(.callout)
        .controlSize(.large)
    }

    @ViewBuilder private var feedbackRow: some View {
        if rated {
            Text(L("Thanks, noted on this iPhone.", "Danke, auf diesem iPhone vermerkt.")).font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                Text(L("Was this helpful?", "War das hilfreich?")).font(.caption).foregroundStyle(.secondary)
                Button { rate(true) } label: { Image(systemName: "hand.thumbsup").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel(L("Helpful", "Hilfreich"))
                Button { rate(false) } label: { Image(systemName: "hand.thumbsdown").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel(L("Not helpful", "Nicht hilfreich"))
            }
            .buttonStyle(.plain)
        }
    }

    private func rate(_ good: Bool) {
        feedback = HintFeedback.add(feedback, key: hint.anchor ?? hint.en, good: good)
        rated = true
    }
}

private struct GuideLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct HintSafari: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
