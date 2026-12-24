// A build limit per platform (PlatformLimit.swift).
import Foundation

func suite_platform_limit() {
    let d = UserDefaults(suiteName: "platform-limit-test")!
    d.removePersistentDomain(forName: "platform-limit-test")
    expect("platform limit: none set", PlatformLimit.of(.vercel, defaults: d), Int.max)
    d.set(1, forKey: PlatformLimit.key(.vercel))
    expect("platform limit: its own", PlatformLimit.of(.vercel, defaults: d), 1)
    expect("platform limit: the other stays free", PlatformLimit.of(.render, defaults: d), Int.max)
}
