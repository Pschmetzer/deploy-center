// Hand out tasks (app/SessionStarter.swift): "Take back" does not lose the text of a waiting task.
import Foundation

func suite_starter_takeback() {
    let t = StarterTask(id: "t1", repo: "acme/shop", text: "Fix the cart\nand test it", why: nil)
    let empty = Starter.takenBack(t, field: " \n", repo: "acme/docs")
    expect("take back: into the empty field, with its project", [empty?.field ?? "-", empty?.repo ?? "-"], ["Fix the cart and test it", "acme/shop"])
    expect("take back: added under what is there", Starter.takenBack(t, field: "one", repo: "acme/shop")?.field ?? "-", "one\nFix the cart and test it")
    expect("take back: never into another project's tasks", Starter.takenBack(t, field: "one", repo: "acme/docs") == nil, true)
}
