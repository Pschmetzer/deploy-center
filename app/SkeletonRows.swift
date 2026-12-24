// Deploy Center — while the first list loads: grey rows where the projects will be, instead of one spinner.

import SwiftUI

struct SkeletonRows: View {
    /// What is loading, said once for VoiceOver and shown above the rows.
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            ForEach(0..<6, id: \.self) { n in
                HStack(spacing: 10) {
                    Circle().frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).frame(width: CGFloat(170 - n % 3 * 30), height: 11)
                        RoundedRectangle(cornerRadius: 3).frame(width: CGFloat(260 - n % 2 * 50), height: 8)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).frame(width: 70, height: 11)
                }
                .foregroundStyle(.quaternary)
                .accessibilityHidden(true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
