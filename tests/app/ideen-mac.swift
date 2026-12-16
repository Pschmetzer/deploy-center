// Small fixes from the improvement list: each one a check that fails without it.
import Foundation

func suite_ideen_mac() {
    // A Focus rule that ran out takes its demo mode with it.
    let d = UserDefaults(suiteName: "ideen-\(UUID().uuidString)")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    FocusRule.store(FocusRule(maskNames: true, since: now), d)
    FocusRule.applyMask(true, d)
    expect("ideen: an old rule is none", FocusRule.current(d, now: now.addingTimeInterval(FocusRule.maxAge + 1)) == nil, true)
    expect("ideen: and demo mode is off again", d.bool(forKey: "demoMode"), false)

    // Company certificates reach the CLI.
    let env = Tool.childEnvironment(["NODE_EXTRA_CA_CERTS": "/x.pem", "ALL_PROXY": "p", "GITHUB_TOKEN": "t"])
    expect("ideen: certificates and proxy pass", env.keys.sorted(), ["ALL_PROXY", "NODE_EXTRA_CA_CERTS"])

    // Harmless values stay readable, secrets do not.
    expect("ideen: a status code stays", LogTools.maskSecrets("auth: 200"), "auth: 200")
    expect("ideen: a git address stays", LogTools.maskSecrets("clone git@github.com:o/r"), "clone git@github.com:o/r")
    expect("ideen: a person's address goes", LogTools.maskSecrets("by anna@example.com"), "by [EMAIL]")

    // A hand-written number in a freeze is kept, not dropped.
    let c = DeployWindowConfig.parse(Data(#"{"deny":[{"days":["mon"],"dates":[5]}]}"#.utf8))
    expect("ideen: the number is still there", c.deny.first?.dates ?? [], ["5"])
}
