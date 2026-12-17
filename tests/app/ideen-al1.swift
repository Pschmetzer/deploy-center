// Fixes from the list "Mac app A-L" (17.12.2026), batch 1.
import Foundation

func suite_ideen_al1() {
    expect("al1: Tuesday in German is tue", DeployWindowConfig.dayCode("Dienstag"), "tue")
    expect("al1: Wednesday in German is wed", DeployWindowConfig.dayCode("Mittwoch"), "wed")
    expect("al1: Sunday in German is sun", DeployWindowConfig.dayCode(" Sonntag "), "sun")
    expect("al1: English names work", DeployWindowConfig.dayCode("Thursday"), "thu")
    expect("al1: short codes stay", DeployWindowConfig.dayCode("FRI"), "fri")
    let c = DeployWindowConfig.parse(Data(#"{"deny":[{"days":["Dienstag","Freitag"]}]}"#.utf8))
    expect("al1: parsed German days are valid", c.deny.first?.days ?? [], ["tue", "fri"])
    expect("al1: and nothing blocks saving", c.problem == nil, true)
    expect("al1: deep link host in capitals", DeepLink.action(URL(string: "deploycenter://Select?project=demo")!)?.project ?? "", "demo")
    expect("al1: panel link in capitals", DeepLink.panel(URL(string: "deploycenter://Disk")!) == .disk, true)
    expect("al1: Node version header is no cause", ErrorPatterns.match("Using Node version 20.11.0\nbuilding...") == nil, true)
    expect("al1: a real Node mismatch is", ErrorPatterns.match("error: incompatible node version 14")?.id ?? "", "node")
}
