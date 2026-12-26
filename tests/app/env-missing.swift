// The deploy question's line about variables production does not have (DeployConfirmHints.swift, `deploys env-check`).
import Foundation

func suite_env_missing() {
    let json = #"{"project":"shop","platform":"vercel","exposed":true,"checked":3,"missing":[{"name":"STRIPE_KEY","files":["a.ts"]}],"unread":0,"capped":false}"#
    expect("env missing: the names", EnvCheckReply.names(Data(json.utf8)), ["STRIPE_KEY"])
    expect("env missing: an error answer says nothing", EnvCheckReply.names(Data(#"{"error":{"code":"error","message":"x"}}"#.utf8)), [String]())
    expect("env missing: no answer says nothing", EnvCheckReply.names(nil), [String]())
    expect("env missing: one", EnvMissingHint.text(["STRIPE_KEY"]), L("STRIPE_KEY is missing in production", "STRIPE_KEY fehlt in Produktion"))
    expect("env missing: many", EnvMissingHint.text(["A", "B", "C", "D"]), L("A, B, C and 1 more are missing in production", "A, B, C und 1 weitere fehlen in Produktion"))
    expect("env missing: none", EnvMissingHint.text([]) == nil, true)
}
