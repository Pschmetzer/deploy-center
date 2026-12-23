// Deploy Center — What a dragged row carries: for the group chips its key, for Notes, Mail and chats
// the summary line (`DeployConfirm.line`, names masked in demo mode) and a `deploycenter://select` link.
// The link only shows the project when opened; nothing is ticked or started by it.

import Foundation
import CoreTransferable
import UniformTypeIdentifiers

struct RowDrag: Codable, Transferable {
    /// `Store.key`: what the group chips take.
    var key: String
    /// What a text field receives: the line, and on a second line the link.
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
        ProxyRepresentation(exporting: \.text)
    }

    /// `deploycenter://select?project=<platform>:<name>`; nil in demo mode (the real name must not leave the window).
    static func link(_ i: Item) -> String? {
        guard !Demo.on else { return nil }
        var c = URLComponents()
        c.scheme = "deploycenter"; c.host = "select"
        c.queryItems = [URLQueryItem(name: "project", value: i.platform.cli + ":" + i.name)]
        return c.string
    }

    static func make(_ i: Item) -> RowDrag {
        let line = DeployConfirm.line(i, platform: true)
        return RowDrag(key: Store.key(i), text: link(i).map { line + "\n" + $0 } ?? line)
    }
}
