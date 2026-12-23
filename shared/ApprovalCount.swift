// Deploy Center — How many pull requests wait for my approval, as the iPhone app leaves it for its widget: a number and
// when it was read, in the App Group. No names, no repositories, no key. Only the iPhone writes it.

import Foundation

struct ApprovalCount: Codable, Equatable {
    var count: Int
    var at: Date
    var demo = false
    /// Teams or a repository could not be read: there may be more.
    var partial = false

    static let fileName = "approvals.json"
    static let widgetKind = "DeployCenterApprovals"
    /// Older than this, the widget says so: the app reads GitHub only when it runs.
    static let staleAfter: TimeInterval = 6 * 3600

    static var url: URL? { DeploySnapshot.groupURL?.deletingLastPathComponent().appendingPathComponent(fileName) }

    func isStale(at date: Date) -> Bool { date.timeIntervalSince(at) > Self.staleAfter }

    static func read(_ url: URL? = url) -> ApprovalCount? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? DeploySnapshot.decoder.decode(ApprovalCount.self, from: data)
    }

    /// Nil removes the file: the widget then asks to open the app.
    static func write(_ value: ApprovalCount?, to url: URL? = url) {
        guard let url else { return }
        guard let value else { try? FileManager.default.removeItem(at: url); return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try? DeploySnapshot.encoder.encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? DeploySnapshot.encoder.encode(value).write(to: url, options: .atomic)
        #endif
    }
}
