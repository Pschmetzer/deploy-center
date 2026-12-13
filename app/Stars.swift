// Deploy Center — Starred projects (`deploys star`, lib/x-star.sh): favourites the terminal and the app share. A star
// pins the project to the top of the list here, and pinning a project here stars it for `deploys changed`, `plan` and
// `deploy-changed`, which then put it first. The app reads ~/.config/deploys/stars.json and writes it only through
// `deploys star`. A star starts nothing.

import Foundation

enum Stars {
    static var url: URL { QuitAppsConfig.configDir.appendingPathComponent("stars.json") }

    /// The stars in a stars.json: names ("web") and platform names ("vercel:web"); empty without a file or with a
    /// damaged one. Pure.
    nonisolated static func parse(_ data: Data?) -> Set<String> {
        guard let data, let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return Set(list.compactMap { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } })
    }

    /// Whether a project is starred: by its name alone or with its platform. Pure.
    nonisolated static func starred(name: String, platform: String, in stars: Set<String>) -> Bool {
        stars.contains(name) || stars.contains("\(platform.lowercased()):\(name)")
    }

    /// The names `deploys star --off` takes for a project: both spellings, so neither stays. Pure.
    nonisolated static func offNames(name: String, platform: String, in stars: Set<String>) -> [String] {
        [name, "\(platform.lowercased()):\(name)"].filter { stars.contains($0) }
    }

    /// Whether a name can go to `deploys star` (the CLI takes letters, digits and . _ : / -). Pure.
    nonisolated static func takes(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || "._:/-".unicodeScalars.contains($0) }
    }

    /// The file, read again only when it changed: the list asks on every redraw.
    nonisolated(unsafe) private static var cache: (stamp: Date?, stars: Set<String>)?
    static func current() -> Set<String> {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache, c.stamp == stamp { return c.stars }
        let s = parse(try? Data(contentsOf: url))
        cache = (stamp, s)
        return s
    }

    static func has(_ i: Item) -> Bool { starred(name: i.name, platform: i.platform.cli, in: current()) }

    /// Stars or unstars a project through `deploys star`, in the background. The list shows the change at once.
    static func set(_ i: Item, on: Bool) {
        var s = current()
        let args: [String]
        if on {
            guard takes(i.name) else { return }
            args = ["star", i.name]
            s.insert(i.name)
        } else {
            let names = offNames(name: i.name, platform: i.platform.cli, in: s)
            guard !names.isEmpty else { return }
            args = ["star"] + names + ["--off"]
            names.forEach { s.remove($0) }
        }
        cache = (cache?.stamp, s)
        Task.detached { _ = try? await Tool.run(args, timeout: 20) }
    }
}
