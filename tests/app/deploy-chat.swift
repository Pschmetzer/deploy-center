// The chat of Deploy Center (app/DeployChat.swift): which account answers, what it may run, what moves along.
import Foundation

func suite_deploy_chat() {
    typealias C = DeployChat
    func acc(_ n: String, _ week: Double?, ready: Bool = true) -> StarterAccount {
        .init(name: n, email: nil, week: week, resetsAt: nil, ready: ready, allowed: true, coolUntil: nil, out: 0)
    }
    let all = [acc("a", 0.9), acc("b", 0.1), acc("full", 1, ready: false)]
    expect("chat: the account with the most quota first", C.order(all, current: nil), ["b", "a"])
    expect("chat: it stays on its account while there is room", C.order(all, current: "a"), ["a", "b"])
    expect("chat: a full account is left", C.order(all, current: "full"), ["b", "a"])
    let args = C.arguments(text: "--help", session: "s1", rules: "r")
    expect("chat: a message that starts with a dash is no option", Array(args.suffix(2)), ["--", "--help"])
    expect("chat: goes on with its session", args.firstIndex(of: "--resume").map { args[$0 + 1] }, "s1")
    expect("chat: nothing that deploys or merges is allowed", C.allowed.contains { $0.contains("deploy:") || $0.contains("merge") || $0.contains("rollback") || $0 == "Bash" }, false)
    let m = [AgentMessage(role: "user", text: "old", at: Date()), AgentMessage(role: "agent", text: "⚠︎ failed", at: Date()), AgentMessage(role: "agent", text: "started", at: Date())]
    let h = C.handover(m, text: "new one")
    expect("chat: the next account gets the conversation, no errors", h.contains("Person: old") && h.contains("You: started") && !h.contains("failed") && h.hasSuffix("new one"), true)
    expect("chat: the first message goes out as it is", C.handover([], text: "hi"), "hi")
    let full = C.answer(Data(#"{"result":"You've hit your weekly limit · resets Dec 29","is_error":true,"session_id":"x"}"#.utf8))
    expect("chat: a full account hands on", full.next, true)
    let ok = C.answer(Data(#"{"result":"Your weekly limit reached 5 %","is_error":false,"session_id":"x"}"#.utf8))
    expect("chat: an answer about limits is an answer", ok.next || ok.failed, false)
}
