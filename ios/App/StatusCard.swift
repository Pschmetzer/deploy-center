// Deploy Center for iPhone — The status of one project as a picture to share (IDEEN-72 B51, IDEEN-74 B 1036-1051).
// Name, state, time and the count of waiting commits only: no commit text, no link, no key, no variable.
// The likely cause of a failure is one sentence of the app's own words, never a log line, and never with "Hide names".
// The texts are in StatusCardText (CardRules.swift).

import SwiftUI

struct StatusCard: View {
    let project: PhoneProject
    /// The build's usual time, for "about 2 min left" while it builds.
    var typical: TimeInterval? = nil
    var now = Date()
    var dark = false

    var body: some View {
        let p = project
        VStack(alignment: .leading, spacing: 8) {
            Text(p.shownName).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.7)
            if NameMask.on { Text(L("name hidden", "Name verborgen")).font(.caption).foregroundStyle(.secondary) }
            // An SF symbol in one colour: a palette or hierarchical symbol can come out empty in ImageRenderer.
            Label { Text(stateLine(p)) } icon: { Image(systemName: p.icon).symbolRenderingMode(.monochrome) }
                .font(.headline).foregroundStyle(Self.tint(p))
            if let line = StatusCardText.pendingLine(p.pendingCommits, building: p.building, failed: p.failed) { Text(line).font(.subheadline) }
            if let c = StatusCardText.cause(CauseMemo.get(p.key), failed: p.failed, hideNames: NameMask.on) {
                Text(c).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let t = p.liveAt { Text(StatusCardText.liveSince(t, now: now)).font(.subheadline).foregroundStyle(.secondary) }
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "paperplane.circle.fill").symbolRenderingMode(.monochrome).foregroundStyle(Color.accentColor)
                Text(p.provider.rawValue + " · Deploy Center").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(StatusCardText.asOf(now, today: now)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20).frame(width: 320, alignment: .leading)
        .background(dark ? Color.black : Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder((dark ? Color.white : Color.black).opacity(0.12), lineWidth: 1))
        // Always the same picture: light unless the dark one was asked for, and the standard text size whatever the phone is set to.
        .environment(\.colorScheme, dark ? .dark : .light)
        .dynamicTypeSize(.large)
    }

    private func stateLine(_ p: PhoneProject) -> String {
        guard p.building, let start = p.latestAt,
              let left = HistoryInsight.remaining(elapsed: now.timeIntervalSince(start), typical: typical) else { return p.stateText }
        return p.stateText + " · " + left
    }

    /// The state's colour, dark enough for small text on white (the list's tint is under 4.5:1 there).
    static func tint(_ p: PhoneProject) -> Color {
        p.building ? .activeText : p.failed ? .errorText : p.changed ? .accentColor : p.unknown ? .warningText
            : p.foreignRepo || p.noGitSource ? .secondary : .successText
    }

    /// The card as an image at the screen's scale; nil when the renderer gives none.
    @MainActor static func image(_ p: PhoneProject, typical: TimeInterval? = nil, scale: CGFloat = 3, dark: Bool = false) -> Image? {
        let r = ImageRenderer(content: StatusCard(project: p, typical: typical, dark: dark).padding(2))
        r.scale = scale
        r.isOpaque = false
        return r.uiImage.map { Image(uiImage: $0) }
    }
}

/// The share button of the detail: makes the picture only when tapped and shows it before it goes anywhere.
struct StatusCardShare: View {
    let project: PhoneProject
    @Environment(\.displayScale) private var displayScale
    @State private var image: Image?
    @State private var showing = false
    @State private var dark = false

    private func render() {
        image = StatusCard.image(project, typical: BuildTime.typical(HistoryCache.load(project.key) ?? []), scale: displayScale, dark: dark)
    }

    var body: some View {
        Button {
            render()
            showing = image != nil
        } label: {
            Label(L("Share the status as a picture", "Status als Bild teilen"), systemImage: "photo")
        }
        .accessibilityLabel(StatusCardText.shareLabel(name: project.shownName, state: project.stateText))
        .sheet(isPresented: $showing) {
            NavigationStack {
                ScrollView {
                    if let img = image {
                        img.resizable().scaledToFit().frame(maxWidth: 360).padding()
                            .accessibilityLabel(StatusCardText.shareLabel(name: project.shownName, state: project.stateText))
                    }
                    Toggle(L("Dark picture", "Dunkles Bild"), isOn: $dark).padding(.horizontal)
                }
                .onChange(of: dark) { _, _ in render() }
                .navigationTitle(L("Preview", "Vorschau")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("Close", "Schließen")) { showing = false } }
                    ToolbarItem(placement: .primaryAction) {
                        if let img = image {
                            ShareLink(item: img, message: Text(project.shownName + ": " + project.stateText), preview: SharePreview(project.shownName, image: img)) { Label(L("Share", "Teilen"), systemImage: "square.and.arrow.up") }.managedShare()
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
