// Deploy Center — What Claude may start at most: nothing, previews, or production too. Written as
// the `writes` rule of `deploys mcp-policy`, which only narrows what the deploy switch allows.

import SwiftUI

enum McpWriteLevel: String, CaseIterable {
    case off, preview, on

    /// The level of `deploys mcp-policy --json`: no rule means everything the switch allows, and a
    /// damaged file turns writes off. Pure; nil for an answer that is not the policy.
    static func read(_ json: Data) -> McpWriteLevel? {
        guard let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        if o["damaged"] as? Bool == true { return .off }
        guard let w = o["writes"] as? String else { return .on }
        return McpWriteLevel(rawValue: w) ?? .off
    }

    private var rank: Int { self == .off ? 0 : self == .preview ? 1 : 2 }
    /// Allowing more is asked for, allowing less is not. Pure.
    func allowsMore(than old: McpWriteLevel) -> Bool { rank > old.rank }
}

struct McpWriteLevelPicker: View {
    @State private var level: McpWriteLevel?
    @State private var error: String?

    var body: some View {
        Picker(L("At most", "Höchstens"), selection: Binding(get: { level ?? .off }, set: { set($0) })) {
            Text(L("Read only", "Nur lesen")).tag(McpWriteLevel.off)
            Text(L("Preview deploys", "Vorschau-Deploys")).tag(McpWriteLevel.preview)
            Text(L("Production too", "Auch Produktion")).tag(McpWriteLevel.on)
        }
        .disabled(level == nil)
        .task { await reload() }
        if let error { ErrorText(error) }
    }

    private func reload() async {
        let a = await Tool.answer(["mcp-policy", "--json"], timeout: 20)
        level = a.data.flatMap(McpWriteLevel.read)
        if level == nil { error = a.why }
    }

    private func set(_ new: McpWriteLevel) {
        guard let old = level, new != old else { return }
        Task {
            if new.allowsMore(than: old), await !OwnerCheck.confirm(L("let Claude start more", "Claude mehr starten lassen")) { return }
            do { _ = try await Tool.run(["mcp-policy", "set", "writes", new.rawValue], timeout: 20); error = nil }
            catch let failure { error = failure.localizedDescription }
            await reload()
        }
    }
}
