// The list keeps its place across a reload (ListHold.swift).
import Foundation

func suite_list_hold() {
    func s(_ keys: String, _ view: String = "v") -> ListHold.State { ListHold.State(keys: keys.map(String.init), view: view) }
    func t(_ old: ListHold.State, _ new: ListHold.State, _ on: String, _ cursor: String? = nil) -> String {
        guard let r = ListHold.target(old: old, new: new, onScreen: Set(on.map(String.init)), cursor: cursor) else { return "-" }
        return r.key + (r.toTop ? " top" : "")
    }
    expect("hold: nothing moved", t(s("abcd"), s("abcd"), "cd"), "-")
    expect("hold: at the top the list stays at the top", t(s("abcd"), s("dabc"), "ab"), "-")
    expect("hold: a row moved above: stay with what is read", t(s("abcde"), s("eabcd"), "cd"), "c top")
    expect("hold: the row that jumped away is not followed", t(s("abcde"), s("cabde"), "cde"), "d")
    expect("hold: the highlighted row is followed", t(s("abcde"), s("cabde"), "cde", "c"), "c")
    expect("hold: the highlighted row did not move", t(s("abcde"), s("abced"), "bc", "b"), "-")
    expect("hold: a new sort or search is the person's own", t(s("abcd", "name"), s("dcba", "cost"), "cd"), "-")
    expect("hold: the rows on screen are gone", t(s("abcd"), s("ab"), "cd"), "-")
}
