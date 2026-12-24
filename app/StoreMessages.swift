// Deploy Center — The list of messages on disk and what of it is unread, and the progress line.

import Foundation

extension Store {
    nonisolated static func unreadFailures(_ messages: [Message], since: Date) -> Int { messages.filter { !$0.ok && $0.date > since }.count }
    var unreadFailures: Int { Self.unreadFailures(messages, since: messagesSeenAt) }
    func markMessagesSeen() {
        messagesSeenAt = Date()
        UserDefaults.standard.set(messagesSeenAt.timeIntervalSince1970, forKey: "messagesSeenAt")
    }
    nonisolated static var messagesURL: URL { AppDirs.support.appendingPathComponent("messages.json") }
    nonisolated static func readMessages() -> [Message] {
        guard let d = try? Data(contentsOf: messagesURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return Array(((try? dec.decode([Message].self, from: d)) ?? []).prefix(Timing.messageLimit))
    }
    /// In order: the newest list is the one that stays on disk.
    nonisolated private static let messageQueue = DispatchQueue(label: "app.deploycenter.messages", qos: .utility)
    /// Waits until every list handed to `writeMessages` is on disk (tests).
    nonisolated static func flushMessages() { messageQueue.sync {} }
    nonisolated static func writeMessages(_ list: [Message]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(list) else { return }
        messageQueue.async {
            try? PrivateFile.write(d, to: messagesURL)
        }
    }

    /// Sets the progress line; the returned call ends this task's share, the line stays while another runs.
    func busy(_ message: String) -> () -> Void {
        busyCount += 1; busyMessage = message
        return { [weak self] in
            guard let self else { return }
            self.busyCount -= 1
            if self.busyCount == 0 { self.busyMessage = nil }
        }
    }
}
