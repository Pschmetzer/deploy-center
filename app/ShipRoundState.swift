// Deploy Center — the order and the marks of a ship round (ShipRound.swift): one waiting project at a time, riskiest first.
// Pure logic (Foundation only). Nothing here deploys: it only remembers where the person is and what they pressed.

import Foundation

struct ShipRoundState: Equatable {
    /// What was pressed on a card: asked to go live, asked for a preview, put off ("later"), or passed on.
    enum Mark: String { case deploy, preview, later, next }

    let order: [String]
    private(set) var index = 0
    private(set) var marks: [String: Mark] = [:]

    init(order: [String]) { self.order = order }

    /// Riskiest first; equal scores keep the order they came in.
    static func ordered(_ rows: [(key: String, score: Int)]) -> [String] {
        rows.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element.key)
    }

    /// Nil once every card was seen: the summary shows then.
    var current: String? { index < order.count ? order[index] : nil }

    mutating func pass(_ mark: Mark) {
        guard let key = current else { return }
        marks[key] = mark
        index += 1
    }

    /// The projects with this mark, in the order of the round.
    func keys(_ mark: Mark) -> [String] { order.filter { marks[$0] == mark } }
}
