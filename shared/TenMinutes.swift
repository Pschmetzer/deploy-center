// Deploy Center — "I have 10 minutes": which one thing comes next. The Mac and the iPhone each make cards from what they
// know; the order is the same for both. Pure.

import Foundation

struct TenCard: Identifiable, Equatable {
    /// The order of the kinds is the ranking: a session that waits for an answer stands still now, a broken build
    /// blocks the next deploy, then what else is on the list, a review, and last what only waits to go live.
    enum Kind: Int { case question, broken, todo, review, deploy }
    let kind: Kind
    /// The session, project or list point behind the card.
    let key: String
    let title: String
    var detail = ""
    var url: String? = nil
    /// How long it has waited, in any unit that is the same within one kind: longer comes first.
    var waited: Double = 0
    var id: String { "\(kind.rawValue):\(key)" }

    /// The cards still to do, the most pressing first.
    static func ranked(_ cards: [TenCard], done: Set<String> = []) -> [TenCard] {
        cards.filter { !done.contains($0.id) }.sorted {
            $0.kind != $1.kind ? $0.kind.rawValue < $1.kind.rawValue : $0.waited != $1.waited ? $0.waited > $1.waited : $0.key < $1.key
        }
    }
}
