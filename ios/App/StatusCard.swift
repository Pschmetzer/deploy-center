// Deploy Center for iPhone — The status of one project as a picture to share (IDEEN-72 B51).
// Name, state, time and the count of waiting commits only: no commit text, no link, no key, no variable.

import SwiftUI

struct StatusCard: View {
    let project: PhoneProject
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(project.shownName).font(.title2.bold())
            Label(project.stateText, systemImage: project.icon).font(.headline).foregroundStyle(project.tint)
            if let n = project.pendingCommits, n > 0 { Text(plural(n, ("commit waiting", "Commit wartet"), ("commits waiting", "Commits warten"))).font(.subheadline) }
            if let t = project.liveAt { Text(L("Went live ", "Live gegangen ") + relative(t)).font(.subheadline).foregroundStyle(.secondary) }
            Text(project.provider.rawValue + " · Deploy Center").font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(width: 320, alignment: .leading).background(Color.white).environment(\.colorScheme, .light)
    }

    /// The card as an image; nil when the renderer gives none.
    @MainActor static func image(_ p: PhoneProject) -> Image? {
        let r = ImageRenderer(content: StatusCard(project: p))
        r.scale = 3
        return r.uiImage.map { Image(uiImage: $0) }
    }
}
