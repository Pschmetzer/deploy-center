// The read-only list of a platform without an own loader (OtherPlatformList.swift).
import Foundation

func suite_other_platform() {
    let json = #"[{"name":"shop","domain":"shop.example.com","lastState":"ready","lastAt":1800000000,"auto":true,"platform":"netlify"},{"name":"web","url":"https://web.example.net","platform":"netlify"},{"domain":"x"}]"#
    let rows = (try? decodeLossy(OtherProject.self, from: Data(json.utf8), label: "other")) ?? []
    expect("other platform: a row without a name is left out", rows.map(\.name), ["shop", "web"])
    expect("other platform: the own domain is the link", rows.first?.link?.absoluteString, "https://shop.example.com")
    expect("other platform: else the platform's address", rows.last?.link?.absoluteString, "https://web.example.net")
    expect("other platform: the deploy command", OtherProject.command(platform: "netlify", name: "shop"), "deploys netlify deploy shop")
    expect("other platform: no command for a name a shell would read", OtherProject.command(platform: "netlify", name: "a; rm -rf x") == nil, true)
    expect("other platform: no command for an option as a name", OtherProject.command(platform: "netlify", name: "-x") == nil, true)
}
