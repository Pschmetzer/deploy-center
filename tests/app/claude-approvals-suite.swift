// What Claude may do without asking (ClaudeApprovals.swift): only the three known keys of settings.json change.
import Foundation

func suite_claude_approvals() {
    typealias A = ClaudeApprovals
    func js(_ s: String) -> Data { Data(s.utf8) }
    func state(_ d: Data?) -> A.State? { try? A.read(d) }
    func same(_ a: Data?, _ b: Data?) -> Bool { a != nil && (try? ClaudeConfig.encode(ClaudeConfig.parse(a))) == (try? ClaudeConfig.encode(ClaudeConfig.parse(b))) }
    let text = #"{"env":{"X":"1"},"permissions":{"allow":["Read"],"deny":["Bash(rm:*)"],"defaultMode":"auto"},"pluginConfigs":{"other@x":{"options":{"a":1}},"deploy-center@deploy-center":{"options":{"deploy_gate":true,"session_control":true}}}}"#
    let file = js(text)
    expect("approvals: no file asks", state(nil) == A.State(), true)
    expect("approvals: read", state(file) == A.State(gate: true, mode: "auto", allow: ["Read"]), true)
    let off = try? A.settingGate(false, in: file)
    expect("approvals: the gate goes off and nothing else changes", same(off, js(text.replacingOccurrences(of: #""deploy_gate":true"#, with: #""deploy_gate":false"#))), true)
    expect("approvals: off and on again is the same file", same(try? A.settingGate(true, in: off), file), true)
    expect("approvals: the gate in an empty file", state(try? A.settingGate(false, in: nil))?.gate ?? true, false)
    expect("approvals: the mode changes and nothing else", same(try? A.settingMode("default", in: file), js(text.replacingOccurrences(of: #""auto""#, with: #""default""#))), true)
    let more = try? A.allowing("Bash(git status:*)", in: file)
    expect("approvals: a rule is added once", state(try? A.allowing("Bash(git status:*)", in: more))?.allow ?? [], ["Read", "Bash(git status:*)"])
    expect("approvals: a rule added and removed leaves the file", same(try? A.removing("Bash(git status:*)", in: more), file), true)
    expect("approvals: which rules are valid", ["Read", "mcp__a-b__c", "Bash(a b)", "", "Bash(", "Bash()", "a b", "Bash(a\nb)"].map(A.valid),
           [true, true, true, false, false, false, false, false])
    expect("approvals: a broken file is refused", (try? A.settingGate(false, in: js("{"))) == nil, true)
    expect("approvals: an unexpected form is refused", (try? A.settingMode("auto", in: js(#"{"permissions":[]}"#))) == nil, true)
    expect("approvals: a list with other things is refused", (try? A.allowing("Read", in: js(#"{"permissions":{"allow":[1]}}"#))) == nil, true)
    expect("approvals: what needs the owner", [A.looser("auto", than: "default"), A.looser("bypassPermissions", than: "auto"), A.looser("default", than: "auto"), A.looser("auto", than: "plan")],
           [true, true, false, true])
}
