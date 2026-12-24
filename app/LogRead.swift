// Deploy Center — Reads several build logs at once, a few at a time (LogSearch.swift). Reads only.

import Foundation

enum LogRead {
    /// The output of each command, in the order asked; nil where it failed. At most `limit` run together.
    static func all(_ commands: [[String]], limit: Int = 4) async -> [String?] {
        await withTaskGroup(of: (Int, String?).self) { group in
            var out = [String?](repeating: nil, count: commands.count)
            for (i, args) in commands.enumerated() {
                if i >= max(1, limit), let (done, text) = await group.next() { out[done] = text }
                group.addTask { (i, (try? await Tool.run(args)).flatMap { String(data: $0, encoding: .utf8) }) }
            }
            for await (done, text) in group { out[done] = text }
            return out
        }
    }
}
