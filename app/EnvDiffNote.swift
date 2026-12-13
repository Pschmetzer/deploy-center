// Deploy Center — on a project: "production and preview have different variable names", before a deploy. Only with
// the switch on (`deploys env-diff warn on`, Settings → background jobs; off until switched on) and only for Vercel,
// the host that lists names per target. Reads `deploys env-diff <project> --cached --json`: names only, never a value,
// kept 15 minutes by the script. It never stops a deploy; it only says it.

import SwiftUI

struct EnvDiffResult: Decodable, Equatable {
    let warn: Bool?
    let exposed: Bool?
    let same: Bool?
    let onlyProduction: [String]?
    let onlyPreview: [String]?

    /// The note to show, or nil when there is nothing to say.
    var note: String? {
        guard warn == true, exposed == true, same == false else { return nil }
        var parts: [String] = []
        if let p = onlyProduction, !p.isEmpty { parts.append(L("only in production: ", "nur in Production: ") + p.joined(separator: ", ")) }
        if let p = onlyPreview, !p.isEmpty { parts.append(L("only in preview: ", "nur in Preview: ") + p.joined(separator: ", ")) }
        return L("Production and preview have different variable names", "Production und Preview haben unterschiedliche Variablennamen")
            + (parts.isEmpty ? "" : " – " + parts.joined(separator: "; "))
    }
}

/// The switch lives in env-diff.json ({"warn": true}), the file the script reads.
enum EnvDiffSetting {
    static var on: Bool {
        let base = ProcessInfo.processInfo.environment["DEPLOYS_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/deploys")
        guard let d = try? Data(contentsOf: base.appendingPathComponent("env-diff.json")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return (o["warn"] as? Bool) ?? false
    }
}

struct EnvDiffNote: View {
    let item: Item
    @State private var note: String?
    /// The differing names, for "Copy names".
    @State private var names: [String] = []
    @State private var failed: String?

    var body: some View {
        Group {
            if let note {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(Demo.on ? L("Production and preview have different variable names", "Production und Preview haben unterschiedliche Variablennamen") : note)
                        .textSelection(.enabled)
                    Spacer()
                    Button(L("Variables page", "Variablen-Seite")) { openVariables() }.buttonStyle(.link)
                    if !Demo.on && !names.isEmpty { CopyButton(title: L("Copy names", "Namen kopieren")) { names.joined(separator: "\n") }.buttonStyle(.link) }
                    if let failed { Text(failed).foregroundStyle(.secondary) }
                }
                .font(.caption)
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .task(id: item.id) {
            guard item.platform == .vercel, EnvDiffSetting.on else { note = nil; return }
            let r = try? await Tool.json(["env-diff", item.name, "--cached", "--json"], as: EnvDiffResult.self, timeout: 60)
            note = r?.note
            names = (r?.onlyProduction ?? []) + (r?.onlyPreview ?? [])
        }
    }

    /// The project's page at Vercel (`deploys open --dashboard --print`), its environment variables.
    private func openVariables() {
        Task {
            do {
                let out = String(data: try await Tool.run(["open", item.id, "--dashboard", "--print"], timeout: 30), encoding: .utf8) ?? ""
                let base = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if let u = URL(string: base + "/settings/environment-variables") { SafeLink.open(u); failed = nil }
            } catch { failed = Tool.shorten(error.localizedDescription) }
        }
    }
}
