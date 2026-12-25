// Deploy Center — "Is this safe to ship?" inside the deploy question, for projects marked critical.
// Opt-in (Settings > Claude in the app) and never a gate: the verdict is a traffic light and a few
// sentences beside the usual message. Deploy and Cancel work while it is still asking, and a red
// light only says what to check, the person decides. Same script, key, masker and cap as every
// other question (`deploys ai ship`).

import SwiftUI

enum ShipVerdict {
    /// Off by default: every opening of the dialog for a critical project spends tokens.
    static let autoKey = "shipVerdictAuto"
    static var auto: Bool { UserDefaults.standard.bool(forKey: autoKey) }

    enum Light: Equatable { case green, yellow, red, unknown }

    /// The first "Risk: low | medium | high" line of the answer (the script asks for exactly that shape);
    /// anything else is `.unknown`, never green: a verdict that could not be read is not an all-clear.
    nonisolated static func light(from text: String) -> Light {
        for raw in text.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces).lowercased()
            while line.hasPrefix("*") || line.hasPrefix("#") || line.hasPrefix("-") { line.removeFirst(); line = line.trimmingCharacters(in: .whitespaces) }
            let rest: String
            if line.hasPrefix("risk") { rest = String(line.dropFirst(4)) }
            else if line.hasPrefix("risiko") { rest = String(line.dropFirst(6)) }
            else { continue }
            let word = rest.drop(while: { $0 == ":" || $0 == "*" || $0 == " " })
            if word.hasPrefix("low") || word.hasPrefix("niedrig") || word.hasPrefix("gering") { return .green }
            if word.hasPrefix("medium") || word.hasPrefix("mittel") { return .yellow }
            if word.hasPrefix("high") || word.hasPrefix("hoch") { return .red }
            return .unknown
        }
        return .unknown
    }

    static func word(_ l: Light) -> String {
        switch l {
        case .green: return L("Low risk", "Geringes Risiko")
        case .yellow: return L("Medium risk", "Mittleres Risiko")
        case .red: return L("High risk", "Hohes Risiko")
        case .unknown: return L("Verdict unclear", "Urteil unklar")
        }
    }
    static func color(_ l: Light) -> Color {
        switch l { case .green: return Color.good; case .yellow: return .orange; case .red: return .red; case .unknown: return .secondary }
    }
}

/// The traffic light in the deploy question. Shown for one critical project at its newest commit, when the person turned it on.
struct ShipVerdictView: View {
    let item: Item
    @State private var answer: ClaudeAnswer?
    @State private var error: String?
    @State private var hasKey = false
    @State private var attempt = 0

    private var light: ShipVerdict.Light { answer.map { ShipVerdict.light(from: $0.text) } ?? .unknown }

    var body: some View {
        Group {
            if ClaudeAI.enabled && hasKey {
                VStack(alignment: .leading, spacing: 6) {
                    if let answer {
                        HStack(spacing: 6) {
                            Image(systemName: "circle.fill").foregroundStyle(ShipVerdict.color(light)).accessibilityHidden(true)
                            Text(ShipVerdict.word(light)).font(.callout.bold())
                            Text(L("Claude's check, not a stop", "Claudes Prüfung, kein Stopp")).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                        MarkdownText(text: Demo.scrub(answer.text, items: [item])).font(.callout)
                        Text(L("\(ClaudeAI.modelName(answer.model)) · \(uiInt(answer.tokens)) tokens. AI answer from commit titles: check it before you act on it.",
                               "\(ClaudeAI.modelName(answer.model)) · \(uiInt(answer.tokens)) Tokens. KI-Antwort aus Commit-Titeln: bitte prüfen, bevor du handelst."))
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let error {
                        HStack {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
                            Text(L("No verdict: ", "Kein Urteil: ") + Demo.scrub(error, items: [item])).font(.caption).foregroundStyle(.secondary)
                            Button(L("Try again", "Nochmal versuchen")) { attempt += 1 }.buttonStyle(.link).font(.caption)
                        }
                    } else {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L("Asking Claude: can this go live? You can deploy without waiting.",
                                   "Frage Claude: Kann das live gehen? Du kannst auch ohne Warten deployen.")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                .accessibilityElement(children: .contain)
            }
        }
        .alwaysThere()
        // Closing the sheet ends this task and with it the call.
        // A new head or another project while the question is open: the old verdict is not about it.
        .task(id: "\(item.id)|\(item.headSha ?? "")|\(attempt)") {
            hasKey = await ClaudeAI.hasKey()
            guard ClaudeAI.enabled, hasKey else { return }
            answer = nil; error = nil
            do {
                if let version = ClaudeAI.cacheVersion(.ship, item: item) {
                    answer = try await ClaudeAI.ask(.ship, project: item.id, version: version, fresh: attempt > 0)
                } else {
                    answer = try await ClaudeAI.ask(.ship, project: item.id)
                }
            } catch { if !Task.isCancelled { self.error = LogTools.maskSecrets(error.localizedDescription) } }
        }
    }
}
