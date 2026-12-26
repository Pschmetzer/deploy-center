// Deploy Center — video exports started from the iPhone (docs/REMOTE.md, `video.export`). The phone sees the recent cuts by
// name and an id, never a path; the saved cut is written like a scheduled export and laid into iCloud Drive, where the
// phone's Files app has it. The file appears there only when it is whole.

import Foundation
import CryptoKit

@MainActor final class VideoPhone {
    static let shared = VideoPhone()
    enum State: String { case running, done, failed }
    /// What became of the exports asked for since the start of the app, by the cut's id.
    private(set) var states: [String: (state: State, note: String)] = [:]
    var changed: () -> Void = { RemoteModel.shared.writeState() }
    var recent: () -> [String] = { VideoProject.recent() }
    /// iCloud Drive; it is there only while it is switched on for this Mac.
    var drive = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

    nonisolated static func id(_ path: String) -> String {
        String(SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }
    nonisolated static func name(_ path: String) -> String { URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent }

    /// For the `remote.state` item.
    var cuts: [[String: String]] {
        recent().map { path in
            let id = Self.id(path)
            var o = ["id": id, "name": Self.name(path)]
            if let s = states[id] { o["state"] = s.state.rawValue; o["note"] = s.note }
            return o
        }
    }

    private func set(_ id: String, _ state: State, _ note: String = "") { states[id] = (state, note); changed() }

    @discardableResult func export(_ id: String, now: Date = Date()) -> Task<Void, Never>? {
        guard states[id]?.state != .running else { return nil }
        guard let path = recent().first(where: { Self.id($0) == id }) else {
            set(id, .failed, L("This cut is no longer among the recent ones.", "Dieser Schnitt ist nicht mehr unter den letzten.")); return nil
        }
        guard FileManager.default.fileExists(atPath: drive.path) else {
            set(id, .failed, L("iCloud Drive is off on the Mac.", "iCloud Drive ist am Mac aus.")); return nil
        }
        let p = VideoProject(path: path)
        guard p.readable else { set(id, .failed, L("The cut cannot be read.", "Der Schnitt ist nicht lesbar.")); return nil }
        set(id, .running)
        return Task {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("video-phone-" + UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let time = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian)))
            let part = dir.appendingPathComponent(Self.name(path) + " " + time + ".mp4")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                await p.rebuild()
                p.start(.video, [(part, nil)], at: 0)
                await p.exportTask?.value
                guard FileManager.default.fileExists(atPath: part.path) else { return set(id, .failed, p.note) }
                let folder = drive.appendingPathComponent("Deploy Center", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: part, to: folder.appendingPathComponent(part.lastPathComponent))
                let lost = p.missing.isEmpty ? "" : " – " + L("not found (black or silent): ", "nicht gefunden (schwarz oder ohne Ton): ") + p.missing.joined(separator: ", ")
                set(id, .done, part.lastPathComponent + lost)
            } catch { set(id, .failed, error.localizedDescription) }
        }
    }
}
