// Deploy Center — Known-good pins (`deploys pin`, lib/x-pin.sh): a commit per project that is known to work, named in
// the rollback question so you know where "back" would be safe. The app only reads ~/.config/deploys/pins.json and
// runs `deploys pin <project> <sha>` for the menu item; going back to a pin is `deploys pin restore … --yes` (a click
// in the terminal, never from here by itself).

import Foundation

struct KnownGoodPin: Equatable {
    let sha: String
    let note: String?
    let at: Date?
    let deployId: String?
    var short: String { String(sha.prefix(7)) }
}

enum Pins {
    static var url: URL { QuitAppsConfig.configDir.appendingPathComponent("pins.json") }

    /// Every pin by the name it was set with ("web", "vercel:web"); empty without a file or with a damaged one. Pure.
    static func parse(_ data: Data?) -> [String: KnownGoodPin] {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: KnownGoodPin] = [:]
        for (k, v) in obj {
            guard let d = v as? [String: Any], let sha = d["sha"] as? String, sha.count >= 7 else { continue }
            let at = (d["at"] as? Double).map { Date(timeIntervalSince1970: $0) }
            out[k] = KnownGoodPin(sha: sha, note: d["note"] as? String, at: at, deployId: d["deployId"] as? String)
        }
        return out
    }

    /// The pin of a project: set with its platform ("vercel:web") or with its name alone. Pure.
    static func pin(name: String, platform: String, in all: [String: KnownGoodPin]) -> KnownGoodPin? {
        all["\(platform.lowercased()):\(name)"] ?? all[name]
    }

    static func pin(for item: Item) -> KnownGoodPin? {
        pin(name: item.name, platform: item.platform.cli, in: parse(try? Data(contentsOf: url)))
    }

    /// The line under the rollback question; nil without a pin. Pure.
    static func line(_ p: KnownGoodPin?) -> String? {
        guard let p else { return nil }
        let note = p.note.map { " (\($0))" } ?? ""
        return L("Known good: commit \(p.short)\(note). To go back to it: deploys pin restore in the terminal.",
                 "Bekannt gut: Commit \(p.short)\(note). Zurück dorthin: deploys pin restore im Terminal.")
    }

    /// The rollback question's text with the pin line, if there is one.
    static func rollbackMessage(_ base: String, item: Item?) -> String {
        guard let item, let l = line(pin(for: item)) else { return base }
        return base + "\n\n" + l
    }

    /// The menu item: the live commit becomes the pin (the script writes the file, with its lock).
    static func pinLive(_ item: Item) async -> String? {
        guard let sha = item.lastSha, sha.count >= 7, sha.allSatisfy(\.isHexDigit) else {
            let n = Demo.mask(item.name)
            return L("The live commit of \(n) is not known.", "Der Live-Commit von \(n) ist nicht bekannt.")
        }
        do { _ = try await Tool.run(["pin", "\(item.platform.cli):\(item.name)", sha], timeout: 20); return nil }
        catch { return Tool.shorten(error.localizedDescription) }
    }

    /// The toast after the menu item worked.
    static func pinnedText(_ item: Item) -> String {
        let short = String((item.lastSha ?? "").prefix(7)), n = Demo.mask(item.name)
        return L("Pinned \(short) as known good for \(n)", "\(short) als bekannt gut für \(n) gemerkt")
    }
}
