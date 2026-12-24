// Deploy Center — A time of a deploy-window rule, picked instead of typed: half hours, plus a time
// the file already holds (9:15, say), which stays as it is.

import SwiftUI

enum TimeChoices {
    /// "00:00" to "23:30", "24:00" for an end. `current` is kept in its place when it is none of them.
    static func list(end: Bool, current: String?) -> [String] {
        var out = (0..<48).map { String(format: "%02d:%02d", $0 / 2, $0 % 2 * 30) }
        if end { out.append("24:00") }
        if let current, !current.isEmpty, !out.contains(current) { out.append(current); out.sort() }
        return out
    }
}

/// nil is the default of the side (00:00 or 24:00), as in the file.
struct TimeChoice: View {
    let title: String
    let end: Bool
    @Binding var time: String?

    var body: some View {
        Picker(title, selection: Binding(get: { time ?? "" }, set: { time = $0.isEmpty ? nil : $0 })) {
            Text(end ? "24:00" : "00:00").tag("")
            // The default is the "" entry above; a file that spells it out keeps its own entry.
            ForEach(TimeChoices.list(end: end, current: time).filter { $0 != (end ? "24:00" : "00:00") || $0 == time }, id: \.self) { t in
                Text(t).tag(t)
            }
        }
        .fixedSize()
        .accessibilityLabel(title)
    }
}
