// Decoder fuzz for the four reports the app reads from the script: missing fields, wrong types
// (`"token": "yes"`), extra fields and a wrong top level. The lenient ones (Doctor, AutofixReport) fall back to
// "no" / empty; the strict ones (Costs, ScanReport) refuse a wrong shape as a failed decode, which
// `Store.extra` reports, and ignore what they do not know. None of them may crash.

import Foundation

func suite_decoder_fuzz() {
    func decode<T: Decodable>(_ t: T.Type, _ json: String) -> T? { try? JSONDecoder().decode(t, from: Data(json.utf8)) }

    // Doctor: every flag is "no" unless it is a real boolean.
    let tops = ["[]", "null", "\"yes\"", "7", "{"]
    expect("fuzz doctor: a wrong top level is a failed decode", tops.map { decode(Doctor.self, $0) == nil }, tops.map { _ in true })
    let empty = decode(Doctor.self, "{}")
    expect("fuzz doctor: empty object", "\(empty?.jq ?? true) \(empty?.vercelCli ?? true) \(empty?.renderKey ?? true) \(empty?.readonly ?? true)", "false false false false")
    expect("fuzz doctor: unsent optional fields are unknown", "\(empty?.perl == nil) \(empty?.curl == nil) \(empty?.githubLoggedIn == nil) \(empty?.jobsMissing.count ?? -1)", "true true true 0")
    expect("fuzz doctor: a string is not a boolean", decode(Doctor.self, #"{"jq":"yes","renderKey":"true"}"#).map { "\($0.jq) \($0.renderKey)" } ?? "nil", "false false")
    expect("fuzz doctor: a null is no", decode(Doctor.self, #"{"jq":null,"perl":null}"#).map { "\($0.jq) \($0.perl == nil)" } ?? "nil", "false true")
    expect("fuzz doctor: extra fields are ignored", decode(Doctor.self, #"{"jq":true,"unknown":{"a":[1,2]},"x":null}"#)?.jq ?? false, true)
    expect("fuzz doctor: providers of the wrong type are ignored", decode(Doctor.self, #"{"jq":true,"providers":"none"}"#)?.jq ?? false, true)
    expect("fuzz doctor: a provider flag of the wrong type is ignored", decode(Doctor.self, #"{"providers":{"render":{"renderKey":"yes"}}}"#)?.renderKey ?? true, false)
    expect("fuzz doctor: jobsMissing must be a list of text", "\(decode(Doctor.self, #"{"jobsMissing":"autofix:gh"}"#)?.jobsMissing.count ?? -1) \(decode(Doctor.self, #"{"jobsMissing":["a",1]}"#)?.jobsMissing.count ?? -1)", "0 0")
    expect("fuzz doctor: perl as text is unknown", decode(Doctor.self, #"{"perl":"yes"}"#)?.perl == nil, true)

    // AutofixReport: lenient, a broken fire is skipped.
    for t in ["[]", "null", "\"yes\"", "{"] { expect("fuzz autofix: wrong top level \(t)", decode(AutofixReport.self, t) == nil, true) }
    let af = decode(AutofixReport.self, "{}")
    expect("fuzz autofix: empty object", "\(af?.routine == nil) \(af?.token ?? true) \(af?.fires.count ?? -1) \(af?.scheduled ?? true) \(af?.persist ?? true)", "true false 0 false false")
    expect("fuzz autofix: token as text is no token", decode(AutofixReport.self, #"{"routine":"trig_1","token":"yes"}"#)?.token ?? true, false)
    expect("fuzz autofix: an empty routine is none", decode(AutofixReport.self, #"{"routine":""}"#)?.routine == nil, true)
    expect("fuzz autofix: a routine of the wrong type is none", decode(AutofixReport.self, #"{"routine":5}"#)?.routine == nil, true)
    expect("fuzz autofix: fires of the wrong type are empty", decode(AutofixReport.self, #"{"fires":"none"}"#)?.fires.count ?? -1, 0)
    let mixed = #"{"fires":[{"at":1,"project":"a","status":"fired"},{"at":"x"},5,"s",{"project":"b"}],"extra":[1]}"#
    expect("fuzz autofix: broken fires are skipped, the good one stays", decode(AutofixReport.self, mixed)?.fires.map(\.project) ?? [], ["a"])
    expect("fuzz autofix: numbers of the wrong type are unknown", "\(decode(AutofixReport.self, #"{"everyMinutes":"10"}"#)?.everyMinutes == nil) \(decode(AutofixReport.self, #"{"summary":{"handedOver":1}}"#)?.summary == nil)", "true true")
    expect("fuzz autofix: mainRed of the wrong type is empty", decode(AutofixReport.self, #"{"mainRed":{"a":1}}"#)?.mainRed.count ?? -1, 0)
    let fire = decode(AutofixReport.self, #"{"fires":[{"at":1,"project":"a","status":"fired","prNumber":"7","platform":"","engine":4}]}"#)?.fires.first
    expect("fuzz autofix fire: wrong types are unknown, defaults hold", "\(fire?.prNumber == nil) \(fire?.platform == nil) \(fire?.engine ?? "-") \(fire?.tries ?? -1)", "true true cloud 1")
    expect("fuzz autofix fire: the older `pr` field still counts", decode(AutofixReport.self, #"{"fires":[{"at":1,"project":"a","status":"fired","pr":7}]}"#)?.fires.first?.prNumber ?? -1, 7)

    // Costs: strict. A wrong shape is a failed decode, an unknown field is ignored.
    let costsOK = #"{"days":[{"day":"d1","total":2,"build":1,"future":true}],"projects":[{"name":"a","build":3}],"offDay":null,"surprise":{"x":1}}"#
    let c = decode(Costs.self, costsOK)
    expect("fuzz costs: extra fields and a null offDay", "\(c?.days.count ?? -1) \(c?.projects.count ?? -1) \(c?.offDay == nil) \(c?.buildsComplete == nil)", "1 1 true true")
    let badCosts = ["{}", "[]", "null", #"{"days":[],"projects":"x"}"#, #"{"days":[{"day":"d","total":"x","build":1}],"projects":[]}"#,
                    #"{"days":[],"projects":[],"buildsComplete":"yes"}"#, #"{"days":[],"projects":[],"offDay":5}"#]
    expect("fuzz costs: a wrong shape is a failed decode", badCosts.map { decode(Costs.self, $0) == nil }, badCosts.map { _ in true })
    expect("fuzz costs: no per-build price without a complete week", decode(Costs.self, #"{"days":[],"projects":[{"name":"a","build":4,"builds":2}]}"#)?.perBuild("a") == nil, true)

    // ScanReport: strict too.
    let scanOK = decode(ScanReport.self, #"{"installed":true,"loggedIn":false,"runs":[{"id":"1","repo":"o/r","at":1,"status":"running","note":"x"}],"more":1}"#)
    expect("fuzz scan: extra fields are ignored", "\(scanOK?.runs.count ?? -1) \(scanOK?.anyRunning ?? false) \(scanOK?.checks == nil) \(scanOK?.tools == nil)", "1 true true true")
    let badScan = ["{}", "[]", "null", #"{"installed":"yes","loggedIn":true,"runs":[]}"#, #"{"installed":true,"loggedIn":true,"runs":{}}"#,
                   #"{"installed":true,"loggedIn":true,"runs":[{"id":"1"}]}"#, #"{"installed":true,"loggedIn":true,"runs":[],"checks":"none"}"#]
    expect("fuzz scan: a wrong shape is a failed decode", badScan.map { decode(ScanReport.self, $0) == nil }, badScan.map { _ in true })
}
