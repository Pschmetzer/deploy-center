// Deploy Center — Settings → Team: "What if I deploy shop now?" (`deploys policy explain`) and the rules in force,
// merged, with where each comes from (`deploys config`). Both only read; nothing here deploys or changes a rule.

import SwiftUI

struct PolicyWhatIfButton: View {
    let projects: [String]
    let items: [Item]
    @State private var open = false

    var body: some View {
        Button(L("Rules: what if I deploy, and what is in force …", "Regeln: Was wäre beim Deploy, und was gilt …")) { open = true }
            .sheet(isPresented: $open) { PolicyWhatIfSheet(projects: projects, items: items) }
    }
}

struct PolicyWhatIfSheet: View {
    let projects: [String]
    /// For masking in demo mode.
    let items: [Item]
    @Environment(\.dismiss) private var dismiss
    @State private var project = ""
    @State private var action = "deploy"
    @State private var text = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker(L("Project", "Projekt"), selection: $project) {
                    ForEach(projects, id: \.self) { Text(Demo.mask($0)).tag($0) }
                }
                Picker(L("Action", "Aktion"), selection: $action) {
                    Text(L("Deploy", "Deploy")).tag("deploy")
                    Text(L("Preview", "Vorschau")).tag("preview")
                    Text(L("Roll back", "Zurückrollen")).tag("rollback")
                    Text(L("Cancel a build", "Build abbrechen")).tag("cancel")
                }
                .fixedSize()
            }
            HStack {
                Button(L("Would it go ahead?", "Würde es laufen?")) { read(["policy", "explain", project, "--action", action]) }
                    .disabled(project.isEmpty || busy)
                Button(L("Rules in force", "Geltende Regeln")) { read(["config"]) }.disabled(busy)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                Text(text.isEmpty ? L("Nothing is started.", "Es wird nichts gestartet.") : Demo.scrub(text, items: items))
                    .font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .frame(width: 640, height: 440)
        .onAppear { if project.isEmpty { project = projects.first ?? "" } }
    }

    private func read(_ args: [String]) {
        busy = true
        Task {
            var out: String
            do { out = String(decoding: try await Tool.run(args, timeout: 60), as: UTF8.self) }
            catch {
                // "refused" ends with exit 1: the reasons are on stdout.
                let printed = (error as? ToolError)?.output.map { String(decoding: $0, as: UTF8.self) } ?? ""
                out = printed.isEmpty ? error.localizedDescription : printed
            }
            text = LogTools.maskSecrets(out.trimmingCharacters(in: .whitespacesAndNewlines))
            busy = false
        }
    }
}
