// Deploy Center — who is waiting: a small pair of initials for the authors of the waiting commits, so the row
// shows whose work is not live yet. Initials only, no picture is fetched; demo mode shows stand-in names.

import SwiftUI

struct AuthorAvatars: View {
    let names: [String]
    static let shown = 2

    /// "ann-meyer" and "Ann Meyer" give "AM", "ann" gives "AN". Pure.
    nonisolated static func initials(_ name: String) -> String {
        let words = name.split { " -_.".contains($0) }.filter { $0.contains(where: \.isLetter) }
        if words.count >= 2 { return String(words.prefix(2).compactMap { $0.first(where: \.isLetter) }).uppercased() }
        return String((words.first.map(String.init) ?? name).prefix(2)).uppercased()
    }

    /// One of the tints, the same for a name on every run. Pure.
    nonisolated static func tint(_ name: String, of count: Int) -> Int {
        name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 9973 } % count
    }

    /// "Waiting work of Ann, Ben and 2 more", for the tooltip and VoiceOver; nil without a name. Pure.
    nonisolated static func sentence(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let first = names.prefix(3).joined(separator: ", "), more = names.count - 3
        return L("Waiting work by ", "Wartende Arbeit von ") + first + (more > 0 ? L(" and \(more) more", " und \(more) weiteren") : "")
    }

    @MainActor static func spoken(_ names: [String]) -> String? { sentence(names.compactMap(Demo.person)) }

    private static let tints: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo]

    var body: some View {
        let shownNames = names.compactMap(Demo.person)
        if let text = Self.sentence(shownNames) {
            HStack(spacing: -5) {
                ForEach(Array(shownNames.prefix(Self.shown).enumerated()), id: \.offset) { _, n in
                    circle(Self.initials(n), Self.tints[Self.tint(n, of: Self.tints.count)])
                }
                if shownNames.count > Self.shown { circle("+\(shownNames.count - Self.shown)", .gray) }
            }
            .help(text)
            .accessibilityElement()
            .accessibilityLabel(text)
        }
    }

    private func circle(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 18, height: 18)
            .background(Circle().fill(color))
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
    }
}
