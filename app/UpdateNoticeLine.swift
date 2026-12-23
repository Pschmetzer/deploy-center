// Deploy Center — the line in the main window for a found update: Sparkle's dialog is modal and quickly closed,
// this one stays until the app restarts. SoftwareUpdate fills `UpdateNotice`; here it is only read.

import SwiftUI

struct UpdateNoticeLine: View {
    @ObservedObject private var notice = UpdateNotice.shared
    var body: some View {
        if let v = notice.version {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(UpdateNotice.line(version: v)).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Show update", "Update zeigen")) { notice.show?() }.controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.gray.opacity(0.08))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Update", "Update"))
        }
    }
}
