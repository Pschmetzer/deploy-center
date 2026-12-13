// Deploy Center — Ready-made prompt blocks for the Daily Tasks (`deploys tasks templates`, lib/tasktemplates.sh): picked
// from a menu under Settings > Tasks > Prompt blocks, a template becomes a block of your own in tasks.json, to edit as
// you like. Adding one sends nothing.

import Foundation

enum TaskTemplates {
    /// The templates from the script, in the app's language; empty when it cannot answer.
    static func load() async -> [TaskBlock] {
        guard let data = try? await Tool.run(["tasks", "templates", "--lang", isGerman ? "de" : "en", "--json"], timeout: 20) else { return [] }
        return (try? JSONDecoder().decode([TaskBlock].self, from: data)) ?? []
    }

    /// Whether the blocks hold that template already (same name and text). Pure.
    static func has(_ t: TaskBlock, in blocks: [TaskBlock]) -> Bool {
        blocks.contains { $0.name == t.name && $0.text == t.text }
    }

    /// The blocks with the template added under its own id, or "<id>-2" … when another block has it; nil when it is
    /// there already. Pure.
    static func adding(_ t: TaskBlock, to blocks: [TaskBlock]) -> [TaskBlock]? {
        guard !has(t, in: blocks) else { return nil }
        var b = t, k = 2
        while blocks.contains(where: { $0.id == b.id }) { b.id = "\(t.id)-\(k)"; k += 1 }
        return blocks + [b]
    }

    /// A ready-made preset (`deploys tasks presets --json`): templates with a model and a time. The Daily Tasks window
    /// runs presets every day, so it uses `title` (no weekday) and `at`.
    struct Ready: Decodable, Identifiable, Equatable {
        let id: String
        let title: String
        let name: String
        let blocks: [String]
        let model: String
        let at: String
        let templates: [TaskBlock]
    }

    static func loadPresets() async -> [Ready] {
        guard let data = try? await Tool.run(["tasks", "presets", "--lang", isGerman ? "de" : "en", "--json"], timeout: 20) else { return [] }
        return (try? JSONDecoder().decode([Ready].self, from: data)) ?? []
    }

    /// The blocks with the preset's templates added (where they are not yet), and the ids of the blocks that hold them,
    /// in the preset's order. Pure.
    static func install(_ r: Ready, into blocks: [TaskBlock]) -> (blocks: [TaskBlock], ids: [String]) {
        var out = blocks
        for t in r.templates { out = adding(t, to: out) ?? out }
        let ids = r.templates.compactMap { t in out.first { $0.name == t.name && $0.text == t.text }?.id }
        return (out, ids)
    }

    /// The preset of the Daily Tasks window for a ready-made one. Pure.
    static func preset(_ r: Ready, ids: [String], uuid: String = UUID().uuidString) -> TaskPreset {
        TaskPreset(id: "ready-\(r.id)-\(uuid)", name: r.title, blocks: ids, model: r.model, at: r.at)
    }
}
