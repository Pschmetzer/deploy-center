// Checks of ios/App/ProviderAudit.swift (ideas 74 items 292, 295–299) with a made-up `/v1/events` answer.

import Foundation

func runProviderAuditTests() {
    let json = #"""
    {"events":[
      {"id":"e1","type":"deployment","text":"dev-one deployed shop","createdAt":1800000000000,"user":{"username":"dev-one"}},
      {"id":"e2","type":"env-variable-add","text":"dev-two added API_URL","createdAt":1800000100000,"user":{"username":"dev-two"},
       "payload":{"key":"API_URL","target":["Production","preview"],"value":"made-up-secret-value"}},
      {"id":"e3","type":"domain-delete","text":"dev-two removed shop.example.test","createdAt":1800000200000,"user":{"username":"dev-two"},"payload":{"domain":"shop.example.test"}},
      {"id":"e4","type":"team-member-join","text":"dev-five joined the team","createdAt":1800000300000,"payload":{"username":"dev-five"}},
      {"id":"","type":"deployment","text":"no id"},
      {"id":"e5","type":"env-variable-add","text":"preview only","createdAt":1800000400000,"payload":{"key":"bad name!","target":"preview"}}
    ]}
    """#
    let ev = ProviderAudit.vercel(Data(json.utf8))
    check(ev.map(\.id) == ["e1", "e2", "e3", "e4", "e5"], "provider audit: events with an id are read")
    check(!String(describing: ev).contains("made-up-secret-value"), "provider audit: a variable's value is never read")
    check(ev[1].envName == "API_URL" && ev[1].targets == ["production", "preview"] && ev[4].envName == nil && ev[4].targets == ["preview"],
          "provider audit: the name only when it is a name; targets lower case")
    check(ev.map { ProviderAudit.kind(type: $0.type, text: $0.text) } == [.deployment, .envVar, .domain, .member, .envVar], "provider audit: kinds")
    check(ProviderAudit.kind(type: "team-member-role-update") == .role && ProviderAudit.kind(type: "token-create") == .token
          && ProviderAudit.kind(type: "", text: "dev-one invited dev-six") == .member, "provider audit: roles, tokens, and the text when the type is empty")
    check(ProviderAudit.sorted(ev).map(\.id) == ["e5", "e4", "e3", "e2", "e1"], "provider audit: security first, newest first")
    check(ProviderAudit.line(ev[0]) == "Deploy · dev-one: dev-one deployed shop", "provider audit: a short line")
    check(ProviderAudit.line(.init(id: "x", type: "token-create", text: "made token ghp_abcdefghijklmnopqrstuvwxyz0123456789", at: nil)).contains("ghp_abcdefghij") == false,
          "provider audit: a key in the host's text is masked")
    let mark = Date(timeIntervalSince1970: 1_800_000_150)
    check(ProviderAudit.fresh(ev, seenUntil: mark).map(\.id) == ["e3", "e4", "e5"], "provider audit: new security events since the last look")
    check(ProviderAudit.fresh(ev, seenUntil: nil).isEmpty, "provider audit: the first look says nothing")
    check(ProviderAudit.note(ev[1], optIn: false, admin: true) == nil, "note: only when switched on")
    check(ProviderAudit.note(ev[1], optIn: true, admin: false)?.body == "API_URL was changed (dev-two). Its value is not shown.", "note: a production variable by name")
    check(ProviderAudit.note(ev[4], optIn: true, admin: true) == nil, "note: a preview variable says nothing")
    check(ProviderAudit.note(ev[2], optIn: true, admin: false)?.title == "Domain removed", "note: a domain removed")
    check(ProviderAudit.note(ev[3], optIn: true, admin: false) == nil && ProviderAudit.note(ev[3], optIn: true, admin: true)?.body.hasPrefix("dev-five") == true,
          "note: a new member only to admins")
    check(ProviderAudit.note(ev[0], optIn: true, admin: true) == nil, "note: a deploy is no security event")
}
