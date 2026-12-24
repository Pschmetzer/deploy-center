// App tests: the slow-rate warning of the speed mode (SpeedText.slow).

import Foundation

@MainActor func suite_speed_slow() {
    func st(_ json: String) -> SpeedStatus? { try? JSONDecoder().decode(SpeedStatus.self, from: Data(json.utf8)) }
    expect("slow: 2 an hour with 5 waiting", st(#"{"active":true,"backlog":5,"mergedLastHour":2}"#).flatMap(SpeedText.slow) != nil, true)
    expect("slow: 3 an hour is fine", st(#"{"active":true,"backlog":5,"mergedLastHour":3}"#).flatMap(SpeedText.slow) == nil, true)
    expect("slow: none merged is the stall, not this", st(#"{"active":true,"backlog":5,"mergedLastHour":0}"#).flatMap(SpeedText.slow) == nil, true)
    expect("slow: little waiting is fine", st(#"{"active":true,"backlog":1,"mergedLastHour":1}"#).flatMap(SpeedText.slow) == nil, true)
    expect("slow: off says nothing", st(#"{"active":false,"backlog":9,"mergedLastHour":1}"#).flatMap(SpeedText.slow) == nil, true)
    expect("asks: deploy after each round", SpeedText.asks(["set", "deploy", "on"], autoOn: true), true)
    expect("asks: switching on", SpeedText.asks(["on"], autoOn: false), true)
    expect("asks: auto mode on", SpeedText.asks(["auto", "on"], autoOn: false), true)
    expect("asks: auto mode already on", SpeedText.asks(["auto", "on", "--backlog", "5"], autoOn: true), false)
    expect("asks: not for switching off", SpeedText.asks(["set", "deploy", "off"], autoOn: false) || SpeedText.asks(["off"], autoOn: false), false)
    let row = SpeedPriority.shown("acme/shop", among: ["acme/shop"], demo: true)
    expect("priority: demo mode masks without a word list", row, Demo.standIn("acme/shop"))
}
