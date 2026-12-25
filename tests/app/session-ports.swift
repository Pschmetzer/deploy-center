// The dev-server ports on a session's row (SessionPorts.swift, `deploys ports --json`).
import Foundation

func suite_session_ports() {
    let json = #"{"listening":[{"port":3000,"pid":1,"process":"node","folder":"/w/shop","session":null},{"port":5173,"pid":2,"process":"node","folder":"/w/shop/wt/b/web","session":null}],"conflicts":[{"port":3000,"wantedBy":["/w/blog"],"heldBy":["/w/shop"],"free":3001}]}"#
    let r = try? JSONDecoder().decode(PortsReport.self, from: Data(json.utf8))
    let all = ["/w/shop", "/w/shop/wt/b", "/w/blog"]
    func chips(_ cwd: String) -> [PortsReport.Chip] { r?.chips(cwd: cwd, all: all) ?? [] }
    expect("ports: the holder opens its own, marked", chips("/w/shop"), [PortsReport.Chip(port: 3000, listens: true, conflict: true, free: 3001)])
    expect("ports: a worktree inside has its own", chips("/w/shop/wt/b"), [PortsReport.Chip(port: 5173, listens: true, conflict: false, free: nil)])
    expect("ports: the one that wants it gets no link", chips("/w/blog"), [PortsReport.Chip(port: 3000, listens: false, conflict: true, free: 3001)])
    expect("ports: the free port is said", chips("/w/blog").first.flatMap(PortsReport.note), L("taken, 3001 is free", "belegt, 3001 ist frei"))
    expect("ports: the address", PortsReport.url(3000)?.absoluteString, "http://localhost:3000")
}
