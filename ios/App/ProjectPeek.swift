import SwiftUI

/// The preview shown above a row's context menu (long press): what waits, in a few lines. Look only, no action.
struct ProjectPeek: View {
    let p: PhoneProject

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(p.shownName).font(.headline).lineLimit(2)
            // The row's own words first: a failed build or a first deploy has no commits to list.
            Text(p.stateText).font(.subheadline).foregroundStyle(p.failed ? Color.errorText : .secondary)
            if let branch = p.branch {
                Label(branch, systemImage: "arrow.triangle.branch").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            if let n = p.pendingCommits, n > 0 {
                Text(plural(n, ("commit waits", "Commit wartet"), ("commits wait", "Commits warten"), atLeast: p.pendingCapped))
                    .font(.subheadline.weight(.semibold))
                ForEach(Array((p.pendingTitles ?? []).prefix(4).enumerated()), id: \.offset) { _, t in
                    Text("• " + TextSafety.clean(t)).font(.footnote).lineLimit(2)
                }
            } else if let msg = p.liveMsg {
                Text(L("Live: ", "Live: ") + TextSafety.clean(msg)).font(.footnote).lineLimit(3)
            } else if p.group == .live {
                Text(L("Nothing waiting.", "Nichts wartet.")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(minWidth: 240, maxWidth: 320, alignment: .leading)
    }
}
