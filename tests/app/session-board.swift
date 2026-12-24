// The board view of the sessions window (app/SessionBoard.swift): each session once, in the first column that fits.
import Foundation

func suite_session_board() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    func cli(_ id: String, _ state: String, stuck: Bool = false, lastAt: Double = 1_799_999_900) -> String {
        "{\"session\":\"\(id)\",\"cwd\":\"/w/shop\",\"state\":\"\(state)\",\"lastAt\":\(Int(lastAt)),\"calls\":[],\"pending\":false,\"stuck\":\(stuck)}"
    }
    let json = "[" + [cli("work", "working"), cli("hang", "working", stuck: true), cli("wait", "waiting"), cli("behind", "working"),
                      cli("over", "ended"), cli("old", "ended", lastAt: 1_799_000_000), cli("lost", "gone")].joined(separator: ",") + "]"
    guard let control = try? JSONDecoder().decode([ControlSession].self, from: Data(json.utf8)) else { expect("board: decodes", false, true); return }
    func desk(_ id: String, _ state: String, pr: String? = nil, cli: [String]? = nil, lastActivity: Double = 1_799_999_000) -> DesktopSessionsSnapshot.Session {
        DesktopSessionsSnapshot.Session(id: id, title: id, folder: "shop", state: state, idleHours: 0,
                                        prs: pr.map { [.init(state: $0, number: 7)] } ?? [], stopReason: nil, stopKey: nil, stopNote: nil,
                                        openUrl: "", cli: cli, cwd: nil, branch: "feature", lastActivity: lastActivity)
    }
    let desktop = [desk("d-review", "open", pr: "OPEN"), desk("d-run", "running", pr: "OPEN"), desk("d-ask", "waiting", pr: "OPEN"),
                   desk("d-done", "done", pr: "MERGED"), desk("d-old", "done", lastActivity: 1_799_000_000), desk("d-rest", "idle"),
                   desk("d-merged", "open", pr: "OPEN", cli: ["behind", "gone-id"])]
    let r = SessionBoard.sort(control: control, desktop: desktop, now: now, calendar: cal)
    func ids(_ c: BoardColumn) -> [String] { (r.columns[c] ?? []).map(\.id).sorted() }
    expect("board: needs you", ids(.needsYou), ["d-ask", "hang", "wait"])
    expect("board: working, the CLI session behind a desktop one once", ids(.working), ["d-merged", "d-run", "work"])
    expect("board: ready to review", ids(.review), ["d-review"])
    expect("board: done today", ids(.done), ["d-done", "over"])
    expect("board: the rest is counted", r.other, 3)
    let merged = r.columns[.working]?.first { $0.id == "d-merged" }
    expect("board: a live card leads to its row", merged?.click == .list("behind"), true)
    expect("board: the pull request with its state", merged?.code ?? "", "#7 \(L("open", "offen"))")
    expect("board: a desktop card opens Claude", r.columns[.review]?.first?.click == .claude("d-review"), true)
    expect("board: an ended card does nothing", r.columns[.done]?.first { $0.id == "over" }?.click == .nothing, true)
    expect("board: unreadable is never 0", SessionBoard.count(0, SessionBoard.state(.done, control: .unreadable, desktop: .ok)), "?")
    expect("board: what is known is a minimum", SessionBoard.count(2, .unreadable), "2+")
    expect("board: review needs only the desktop sessions", SessionBoard.count(0, SessionBoard.state(.review, control: .unreadable, desktop: .ok)), "0")
}
