// Deploy Center — A limit of its own per platform: a plan may build one at a time on one host and several on another.
// 0 (the default) leaves the platform to the limit for all.

import SwiftUI

enum PlatformLimit {
    static func key(_ p: Platform) -> String { "maxParallel." + p.cli }

    static func of(_ p: Platform, defaults: UserDefaults = .standard) -> Int {
        let n = defaults.integer(forKey: key(p))
        return n > 0 ? n : .max
    }
}

struct PlatformLimitPickers: View {
    var body: some View {
        ForEach(Platform.allCases) { PlatformLimitPicker(platform: $0) }
    }
}

private struct PlatformLimitPicker: View {
    let platform: Platform
    @AppStorage private var limit: Int

    init(platform: Platform) {
        self.platform = platform
        _limit = AppStorage(wrappedValue: 0, PlatformLimit.key(platform))
    }

    var body: some View {
        Picker(L("… of them on \(platform.rawValue)", "… davon bei \(platform.rawValue)"), selection: $limit) {
            Text(L("no limit of its own", "keine eigene Grenze")).tag(0)
            ForEach(SettingsChoice.maxParallel, id: \.self) { Text("\($0)").tag($0) }
        }
    }
}
